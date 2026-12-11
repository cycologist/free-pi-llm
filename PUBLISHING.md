# Publishing this repository

The repo is ready to push. Nothing here needs a server.

## 1. Create the GitHub repository

```bash
git remote add origin git@github.com:cycologist/free-pi-llm.git
git branch -M main
git push -u origin main
```

The live repository is <https://github.com/cycologist/free-pi-llm>. The results page is <https://cycologist.github.io/free-pi-llm/>. If you rename the repository, update the clone URL in `README.md` and the workflow references.

## 2. Enable the monthly refresh

1. Repository → **Settings → Actions → General** → allow actions.
2. Add a repository secret **`GITHUB_TOKEN`**? It is already provided by
   Actions. You do **not** need to create it. The workflow uses
   `${{ secrets.GITHUB_TOKEN }}` for the REST calls and for the commit.
3. Repository → **Settings → Actions → General → Workflow permissions**:
   select **Read and write permissions** so the workflow can commit
   `data/latest.json`, `data/snapshots/`, and `docs/current.md`.
4. Run **Actions → monthly-refresh → Run workflow** once to verify.

Without a token the unauthenticated GitHub API allows 60 requests/hour. The
workflow passes the automatic token, so the 14 repository targets are fine.
For local runs:

```bash
export GITHUB_TOKEN="$(gh auth token)"   # optional but recommended
python3 scripts/scrape.py
python3 scripts/render.py
```

## 3. Publish the results page (optional)

`docs/current.md` is plain Markdown and is the canonical published snapshot.
If you want a web page:

1. Pages is already enabled: **Settings → Pages** → branch `main`, folder `/docs`.
   The site is <https://cycologist.github.io/free-pi-llm/>.
2. `docs/index.md` is already a landing page; it links to `docs/current.md`.
3. Keep `docs/current.md` as the machine-readable-in-git source of truth.

GitHub renders `README.md` and every file in `docs/` without any build step,
so Pages is optional.

## 4. Monthly behavior

The workflow runs on the 1st at 06:00 UTC and on manual dispatch. It:

1. installs Python (stdlib only),
2. scrapes the GitHub/Hugging Face targets in `config/targets.json`,
3. writes `data/latest.json` and `data/snapshots/YYYY-MM.json`,
4. re-renders `docs/current.md`,
5. commits only those files with `github-actions[bot]`.

If a target is rate-limited and a previous snapshot exists, the scraper keeps
the previous value and marks it stale instead of dropping the row.

## 5. What to check before the first push

```bash
make check
python3 scripts/scrape.py --offline >/dev/null
./scripts/install.sh --dry-run --profile auto
```

No model weights, tokens, or local paths are committed. See `.gitignore`.
