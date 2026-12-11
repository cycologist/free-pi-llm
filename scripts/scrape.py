#!/usr/bin/env python3
"""Monthly evidence scraper for free-pi-llm.

Collects live metadata for the agent and model targets in config/targets.json.
It does NOT invent compatibility or quality scores: those stay in data/agents.json
and data/models.json. The generated file records what the upstream repositories
and Hugging Face model cards actually say at scrape time.

Stdlib only. Python 3.9+.
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_TARGETS = ROOT / "config" / "targets.json"
DEFAULT_AGENTS = ROOT / "data" / "agents.json"
DEFAULT_MODELS = ROOT / "data" / "models.json"
DEFAULT_OUT = ROOT / "data" / "latest.json"
SNAPSHOT_DIR = ROOT / "data" / "snapshots"

USER_AGENT = "free-pi-llm-scraper/1.0 (+https://github.com/)"
HTTP_TIMEOUT = 30
RETRIES = 3


def now_utc() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc).replace(microsecond=0)


def iso(d: dt.datetime | None) -> str | None:
    return d.isoformat().replace("+00:00", "Z") if d else None


def eprint(*args: Any) -> None:
    print(*args, file=sys.stderr)


def load_json(path: Path, default: Any = None) -> Any:
    try:
        with path.open("r", encoding="utf-8") as fh:
            return json.load(fh)
    except FileNotFoundError:
        return default


def write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    with tmp.open("w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=2, sort_keys=False)
        fh.write("\n")
    tmp.replace(path)


def http_get(url: str, token: str | None = None) -> tuple[bytes, dict[str, str]]:
    headers = {
        "User-Agent": USER_AGENT,
        "Accept": "application/vnd.github+json, application/json, text/plain, */*",
        "X-GitHub-Api-Version": "2022-11-28",
    }
    if token and "api.github.com" in url:
        headers["Authorization"] = f"Bearer {token}"

    last_error: Exception | None = None
    for attempt in range(1, RETRIES + 1):
        req = urllib.request.Request(url, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=HTTP_TIMEOUT) as resp:
                return resp.read(), {k.lower(): v for k, v in resp.headers.items()}
        except urllib.error.HTTPError as exc:
            last_error = exc
            # 404 is definitive; do not retry.
            if exc.code == 404:
                raise
            if exc.code in (403, 429):
                reset = exc.headers.get("X-RateLimit-Reset")
                if reset:
                    wait = max(0, int(reset) - int(time.time())) + 2
                    if wait > 120:
                        raise RuntimeError(
                            f"rate limited until {dt.datetime.fromtimestamp(int(reset), dt.timezone.utc).isoformat()}"
                        ) from exc
                    time.sleep(min(wait, 30))
            if attempt < RETRIES:
                time.sleep(2 ** attempt)
        except (urllib.error.URLError, TimeoutError) as exc:
            last_error = exc
            if attempt < RETRIES:
                time.sleep(2 ** attempt)
    assert last_error is not None
    raise last_error


def get_json(url: str, token: str | None = None) -> Any:
    raw, _ = http_get(url, token=token)
    return json.loads(raw.decode("utf-8"))


def get_text(url: str, token: str | None = None) -> str:
    raw, _ = http_get(url, token=token)
    return raw.decode("utf-8", errors="replace")


def sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def claim_snippets(readme: str, keywords: list[str], limit_per_keyword: int = 2) -> dict[str, Any]:
    """Record where the README talks about compatibility. No NLP, just evidence."""
    results: dict[str, Any] = {}
    lines = readme.splitlines()
    for keyword in keywords:
        needle = keyword.lower()
        hits = []
        for idx, line in enumerate(lines):
            if needle in line.lower():
                snippet = line.strip()
                if len(snippet) > 240:
                    snippet = snippet[:237] + "..."
                if snippet and snippet not in [h["text"] for h in hits]:
                    hits.append({"line": idx + 1, "text": snippet})
                if len(hits) >= limit_per_keyword:
                    break
        results[keyword] = hits
    return results


def extract_claims(readme: str, patterns: list[dict[str, str]]) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    for spec in patterns:
        try:
            rx = re.compile(spec["regex"], re.IGNORECASE | re.MULTILINE)
        except re.error as exc:
            eprint(f"warning: bad claim regex {spec.get('name')}: {exc}")
            continue
        for match in list(rx.finditer(readme))[:8]:
            start = max(0, match.start() - 100)
            end = min(len(readme), match.end() + 100)
            out.append(
                {
                    "name": spec.get("name"),
                    "match": match.group(0).strip(),
                    "groups": list(match.groups()),
                    "context": " ".join(readme[start:end].split())[:320],
                }
            )
    return out


def fetch_github(
    target: dict[str, Any],
    token: str | None,
    warnings: list[str],
    keywords: list[str],
    patterns: list[dict[str, str]],
) -> dict[str, Any]:
    repo = target["repo"]
    api = f"https://api.github.com/repos/{repo}"
    live: dict[str, Any] = {"repo": repo, "fetched_at": iso(now_utc())}
    try:
        meta = get_json(api, token=token)
        live.update(
            {
                "full_name": meta.get("full_name"),
                "description": meta.get("description"),
                "language": meta.get("language"),
                "stars": meta.get("stargazers_count"),
                "forks": meta.get("forks_count"),
                "open_issues": meta.get("open_issues_count"),
                "pushed_at": meta.get("pushed_at"),
                "created_at": meta.get("created_at"),
                "archived": meta.get("archived"),
                "default_branch": meta.get("default_branch"),
                "license": (meta.get("license") or {}).get("spdx_id"),
                "topics": meta.get("topics", []),
            }
        )
        branch = meta.get("default_branch") or "main"

        try:
            release = get_json(f"{api}/releases/latest", token=token)
            live["latest_release"] = {
                "tag": release.get("tag_name"),
                "name": release.get("name"),
                "published_at": release.get("published_at"),
                "prerelease": release.get("prerelease"),
                "assets": [
                    {"name": a.get("name"), "size": a.get("size")}
                    for a in release.get("assets", [])[:20]
                ],
            }
        except urllib.error.HTTPError as exc:
            if exc.code != 404:
                raise
            live["latest_release"] = None

        readme = ""
        for name in ("README.md", "README.rst", "readme.md"):
            try:
                readme = get_text(
                    f"https://raw.githubusercontent.com/{repo}/{branch}/{name}",
                    token=token,
                )
                live["readme_path"] = name
                break
            except urllib.error.HTTPError as exc:
                if exc.code != 404:
                    raise
        all_text = readme or ""
        extra_docs: dict[str, Any] = {}
        for doc in target.get("extra_docs", []):
            try:
                text = get_text(
                    f"https://raw.githubusercontent.com/{repo}/{branch}/{doc}",
                    token=token,
                )
                all_text += "\n\n" + text
                extra_docs[doc] = {
                    "sha256": sha256_text(text),
                    "bytes": len(text.encode("utf-8")),
                    "evidence_snippets": claim_snippets(text, keywords),
                    "claims": extract_claims(text, patterns),
                }
            except urllib.error.HTTPError as exc:
                if exc.code != 404:
                    raise
                extra_docs[doc] = {"error": "404"}

        if readme:
            live["readme_sha256"] = sha256_text(readme)
            live["readme_bytes"] = len(readme.encode("utf-8"))
            live["readme_head"] = " ".join(readme[:1200].split())[:1200]
        if all_text:
            live["evidence_snippets"] = claim_snippets(all_text, keywords)
            live["claims"] = extract_claims(all_text, patterns)
        if extra_docs:
            live["extra_docs"] = extra_docs
        if not readme and not extra_docs:
            warnings.append(f"{repo}: no README/docs found on {branch}")
    except Exception as exc:  # noqa: BLE001 - scrape boundary
        live["error"] = f"{type(exc).__name__}: {exc}"
        warnings.append(f"{repo}: {type(exc).__name__}: {exc}")
    return live


def classify_hf_file(name: str) -> str:
    low = name.lower()
    if "engram" in low or "ngram" in low or low.endswith("ple") or "/ple" in low:
        return "engram"
    if "mmproj" in low or "vision" in low:
        return "vision"
    if "mtp" in low:
        return "mtp"
    if "imatrix" in low or low.endswith(".txt"):
        return "metadata"
    if low.endswith((".gguf", ".gguf_file", ".safetensors", ".basalt", ".strata")):
        return "weights"
    return "other"


def fetch_hf(target: dict[str, Any], warnings: list[str]) -> dict[str, Any]:
    repo = target["repo"]
    live: dict[str, Any] = {"repo": repo, "fetched_at": iso(now_utc())}
    try:
        data = get_json(f"https://huggingface.co/api/models/{repo}?blobs=true")
        siblings = data.get("siblings") or []
        files = []
        for sib in siblings:
            name = sib.get("rfilename", "")
            size = sib.get("size")
            files.append(
                {
                    "name": name,
                    "size": size,
                    "size_gb": round(size / 1e9, 3) if isinstance(size, (int, float)) else None,
                    "kind": classify_hf_file(name),
                }
            )
        files.sort(key=lambda x: (x["kind"], -(x["size"] or 0)))
        total = sum((f["size"] or 0) for f in files)
        live.update(
            {
                "downloads": data.get("downloads"),
                "likes": data.get("likes"),
                "last_modified": data.get("lastModified"),
                "created_at": data.get("createdAt"),
                "pipeline_tag": data.get("pipeline_tag"),
                "tags": data.get("tags", []),
                "private": data.get("private"),
                "gated": data.get("gated"),
                "file_count": len(files),
                "total_gb": round(total / 1e9, 3),
                "files": files,
            }
        )
        watch = [w.lower() for w in target.get("watch", [])]
        if watch:
            live["watched"] = [
                f for f in files if any(w in f["name"].lower() for w in watch)
            ]
        # Keep the payload small enough to commit monthly.
        live["files"] = [f for f in files if f["size_gb"] is None or f["size_gb"] >= 0.001]
    except Exception as exc:  # noqa: BLE001 - scrape boundary
        live["error"] = f"{type(exc).__name__}: {exc}"
        warnings.append(f"{repo}: {type(exc).__name__}: {exc}")
    return live


def attach_curated(
    agents_doc: dict[str, Any],
    models_doc: dict[str, Any],
    github_live: dict[str, dict[str, Any]],
    hf_live: dict[str, dict[str, Any]],
) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    agents = []
    for agent in agents_doc.get("agents", []):
        item = dict(agent)
        item["live"] = github_live.get(agent["id"])
        agents.append(item)

    models = dict(models_doc)
    # Attach live data to the matching curated encoding. Multiple HF targets can
    # map to the same curated encoding (e.g. oQ4e/oQ6e/oQ8e all map to "oq").
    by_encoding: dict[str, list[dict[str, Any]]] = {}
    for target in hf_live.values():
        cid = target.get("curated_id")
        if cid:
            by_encoding.setdefault(cid, []).append(target)
    encodings = []
    for enc in models_doc.get("encodings", []):
        item = dict(enc)
        item["live"] = by_encoding.get(enc["id"], [])
        encodings.append(item)
    models["encodings"] = encodings
    models["live_by_target"] = hf_live
    return agents, models


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--targets", type=Path, default=DEFAULT_TARGETS)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    parser.add_argument("--snapshot-dir", type=Path, default=SNAPSHOT_DIR)
    parser.add_argument("--agents", type=Path, default=DEFAULT_AGENTS)
    parser.add_argument("--models", type=Path, default=DEFAULT_MODELS)
    parser.add_argument("--offline", action="store_true", help="Reuse the existing --out file.")
    parser.add_argument("--no-snapshot", action="store_true")
    parser.add_argument("--strict", action="store_true", help="Fail if any target errors.")
    parser.add_argument("--github-token", default=os.environ.get("GITHUB_TOKEN"))
    args = parser.parse_args(argv)

    targets = load_json(args.targets)
    if targets is None:
        eprint(f"missing targets file: {args.targets}")
        return 2

    if args.offline:
        existing = load_json(args.out)
        if existing is None:
            eprint(f"offline requested but {args.out} does not exist")
            return 2
        print(json.dumps(existing, indent=2))
        return 0

    agents_doc = load_json(args.agents, {})
    models_doc = load_json(args.models, {})
    previous = load_json(args.out, {}) or {}
    prev_agents = {
        a.get("id"): a.get("live") for a in previous.get("agents", []) if a.get("id")
    }
    prev_hf = {
        m.get("id"): m for m in (previous.get("models", {}).get("live_by_target") or {}).values()
    }
    warnings: list[str] = []
    started = now_utc()

    github_live: dict[str, dict[str, Any]] = {}
    for target in targets.get("github", []):
        eprint(f"github  {target['repo']}")
        live = fetch_github(
            target,
            args.github_token,
            warnings,
            targets.get("compatibility_keywords", []),
            targets.get("claim_patterns", []),
        )
        live["id"] = target["id"]
        live["family"] = target.get("family")
        live["role"] = target.get("role")
        if live.get("error") and prev_agents.get(target["id"]):
            old = dict(prev_agents[target["id"]])
            old["stale"] = True
            old["stale_reason"] = live["error"]
            old["fetched_at"] = old.get("fetched_at")
            live = old
            warnings.append(f"{target['repo']}: using previous snapshot (stale): {old['stale_reason']}")
        github_live[target["id"]] = live
        time.sleep(0.4)

    hf_live: dict[str, dict[str, Any]] = {}
    for target in targets.get("huggingface", []):
        eprint(f"hf      {target['repo']}")
        live = fetch_hf(target, warnings)
        live["id"] = target["id"]
        live["role"] = target.get("role")
        live["curated_id"] = target.get("curated_id")
        if live.get("error") and prev_hf.get(target["id"]):
            old = dict(prev_hf[target["id"]])
            old["stale"] = True
            old["stale_reason"] = live["error"]
            live = old
            warnings.append(f"{target['repo']}: using previous snapshot (stale): {old['stale_reason']}")
        hf_live[target["id"]] = live
        time.sleep(0.2)

    agents, models = attach_curated(agents_doc, models_doc, github_live, hf_live)

    generated = now_utc()
    result = {
        "schema_version": 1,
        "generated_at": iso(generated),
        "snapshot": generated.strftime("%Y-%m"),
        "started_at": iso(started),
        "sources": {
            "github_api": "https://api.github.com",
            "huggingface_api": "https://huggingface.co/api",
            "targets": str(args.targets.relative_to(ROOT)) if args.targets.is_relative_to(ROOT) else str(args.targets),
        },
        "agents": agents,
        "models": models,
        "warnings": warnings,
    }

    write_json(args.out, result)
    if not args.no_snapshot:
        snap = args.snapshot_dir / f"{generated.strftime('%Y-%m')}.json"
        # Keep the latest run of the month, but never destroy older months.
        write_json(snap, result)

    print(
        f"wrote {args.out} ({len(agents)} agents, {len(hf_live)} HF targets, "
        f"{len(warnings)} warnings) at {result['generated_at']}"
    )
    if warnings:
        for warning in warnings:
            eprint(f"warning: {warning}")
    if args.strict and warnings:
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
