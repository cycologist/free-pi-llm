#!/usr/bin/env bash
# Dedicated agent directory for `pi-rust` (yannelli/pi-rust).
#
# Why: reference `pi` and `rust-pi` share ~/.pi/agent, whose `packages` entry is
# pinned to @rochecompaan/pi-context-paging 0.3.12 (the last release rust-pi can
# run). pi-rust fires context_with_system, so it can use 0.4.0. Two different pins
# cannot live in one settings.json, so pi-rust runs on a mirrored agent directory:
#
#   ~/.local/share/free-pi-llm/pi-rust-agent/
#     settings.json   generated from ~/.pi/agent/settings.json, packages -> 0.4.0
#     npm/            its own package store (0.3.12 stays untouched elsewhere)
#     models.json, auth.json, sessions/, cache/, ...  -> symlinks into ~/.pi/agent
#
# Usage:
#   pi-rust-agent.sh install [--paging VERSION]   create the dir and install 0.4.0
#   pi-rust-agent.sh sync                        refresh settings.json from the shared one
#   pi-rust-agent.sh status                      show paths, pins and installed version
#
# The `pi-rust` wrapper calls `sync` before every launch, so edits to
# ~/.pi/agent/settings.json (budgets, modelOverrides, extra packages) carry over.
set -euo pipefail

DATA_DIR="${FREE_PI_DATA:-$HOME/.local/share/free-pi-llm}"
SHARED="${PI_CODING_AGENT_SHARED:-$HOME/.pi/agent}"
AGENT_DIR="${PI_RUST_AGENT_DIR:-$DATA_DIR/pi-rust-agent}"
PI_RUST_BIN="$DATA_DIR/pi-rust/bin/pi"
PAGING_PKG="@rochecompaan/pi-context-paging"
PAGING_VERSION="${PI_RUST_PAGING_VERSION:-0.4.0}"

SHARED_FILES="models.json auth.json models-store.json keybindings.json mcp.json settings.json"
SHARED_DIRS="sessions cache logs docs tool-output-artifacts"

say() { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

link_shared() {
  mkdir -p "$AGENT_DIR"
  for f in $SHARED_FILES; do
    # settings.json is generated, never linked.
    [ "$f" = "settings.json" ] && continue
    if [ -e "$SHARED/$f" ] && [ ! -e "$AGENT_DIR/$f" ]; then
      ln -s "$SHARED/$f" "$AGENT_DIR/$f"
    fi
  done
  for d in $SHARED_DIRS; do
    if [ -d "$SHARED/$d" ] && [ ! -e "$AGENT_DIR/$d" ]; then
      ln -s "$SHARED/$d" "$AGENT_DIR/$d"
    fi
  done
  # Extensions/skills/prompts/themes the user keeps in the shared agent dir.
  for d in extensions skills prompts themes; do
    if [ -d "$SHARED/$d" ] && [ ! -e "$AGENT_DIR/$d" ]; then
      ln -s "$SHARED/$d" "$AGENT_DIR/$d"
    fi
  done
  mkdir -p "$AGENT_DIR/npm"
}

# Writes $AGENT_DIR/settings.json from the shared settings:
#   packages = shared packages (minus the paging package)
#              + paging at $PAGING_VERSION
#              + packages that only exist in the pi-rust agent dir
# Prints "changed" or "unchanged".
sync_settings() {
  local shared_settings="$SHARED/settings.json" out="$AGENT_DIR/settings.json"
  [ -f "$shared_settings" ] || { warn "no shared settings at $shared_settings"; return 0; }
  have python3 || { warn "python3 missing; leaving $out as is"; return 0; }
  python3 - "$shared_settings" "$out" "$PAGING_PKG" "$PAGING_VERSION" <<'PY'
import json, os, sys

shared_path, out_path, pkg, version = sys.argv[1:5]
want = f"npm:{pkg}@{version}"

def load(path):
    try:
        with open(path) as fh:
            data = json.load(fh)
        return data if isinstance(data, dict) else {}
    except FileNotFoundError:
        return {}
    except json.JSONDecodeError:
        return None

shared = load(shared_path)
if shared is None:
    sys.exit(0)
current = load(out_path) or {}

def spec_pkg(spec):
    # "npm:@scope/name@1.2.3" -> "@scope/name"; "git+..." -> unchanged
    if not isinstance(spec, str):
        return None
    body = spec[4:] if spec.startswith("npm:") else spec
    if body.startswith("@"):
        at = body.find("@", 1)
    else:
        at = body.find("@")
    return body[:at] if at > 0 else body

shared_pkgs = [p for p in shared.get("packages", []) if spec_pkg(p) != pkg]
local_only = [p for p in current.get("packages", [])
              if spec_pkg(p) != pkg and spec_pkg(p) not in {spec_pkg(s) for s in shared_pkgs}]
merged = shared_pkgs + [want] + local_only

out = dict(shared)
for key, value in current.items():
    # Keys pi-rust adds itself (changelog bookkeeping, local package installs).
    if key not in out and key not in {"packages"}:
        out[key] = value
out["packages"] = merged

if current == out:
    print("unchanged")
    sys.exit(0)
tmp = out_path + ".tmp"
with open(tmp, "w") as fh:
    json.dump(out, fh, indent=2)
    fh.write("\n")
os.replace(tmp, out_path)
print("changed")
PY
}

installed_version() {
  local pkg_json="$AGENT_DIR/npm/node_modules/$PAGING_PKG/package.json"
  [ -f "$pkg_json" ] || return 0
  have python3 || return 0
  python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["version"])' "$pkg_json" 2>/dev/null || true
}

cmd_install() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --paging) PAGING_VERSION="${2:-}"; shift 2 ;;
      *) die "unknown option: $1" ;;
    esac
  done
  [ -x "$PI_RUST_BIN" ] || die "pi-rust is not installed at $PI_RUST_BIN (run ./scripts/install.sh --agent pi-rust)"
  link_shared
  sync_settings >/dev/null
  say "pi-rust agent dir: $AGENT_DIR"
  say "context paging:    npm:$PAGING_PKG@$PAGING_VERSION (pi-rust store only)"
  PI_CODING_AGENT_DIR="$AGENT_DIR" "$PI_RUST_BIN" install "npm:$PAGING_PKG@$PAGING_VERSION"
  local got
  got="$(installed_version)"
  [ -n "$got" ] && say "installed:         $PAGING_PKG@$got"
  say "shared dir untouched: $SHARED (rust-pi keeps its pin)"
}

cmd_sync() {
  link_shared
  sync_settings
}

cmd_status() {
  say "pi-rust binary:  $PI_RUST_BIN"
  say "pi-rust agent:   $AGENT_DIR (PI_CODING_AGENT_DIR)"
  say "shared agent:    $SHARED"
  local got
  got="$(installed_version)"
  say "paging pinned:   $PAGING_PKG@$PAGING_VERSION"
  say "paging installed:$([ -n "$got" ] && echo " $got" || echo " not installed (run: pi-rust-agent.sh install)")"
  if have python3; then
    python3 - "$SHARED/settings.json" "$AGENT_DIR/settings.json" <<'PY' 2>/dev/null || true
import json, sys
for label, path in (("shared packages", sys.argv[1]), ("pi-rust packages", sys.argv[2])):
    try:
        print(f"{label}: " + ", ".join(json.load(open(path)).get("packages", [])))
    except Exception:
        print(f"{label}: -")
PY
  fi
}

case "${1:-}" in
  install) shift; cmd_install "$@" ;;
  sync) shift; cmd_sync ;;
  status) shift; cmd_status ;;
  -h|--help|help) sed -n '1,25p' "$0" | sed 's/^# \{0,1\}//' ;;
  *) die "usage: pi-rust-agent.sh install [--paging VERSION] | sync | status" ;;
esac
