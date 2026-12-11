# Contributing

Thanks for helping keep this comparison honest.

## What is most useful

1. **A reproducible compatibility run.** A corpus of Pi extensions or OpenCode plugins, the agent commit/version, and a pass/fail table.
2. **A `llama-bench` result** on a Framework 13 AMD 7040, a 32 GB Mac, or a 64 GB Mac. Include the model file, quant, engine commit, context, and `-ngl`.
3. **A correction** to a size, license, download figure, or compatibility claim, with a source URL.
4. **A new encoding** with a named engine, exact file sizes, a quality metric, and a laptop fit assessment.

## What is not enough

- “Works on my machine.”
- A screenshot without a command.
- A README claim with no artifact (it can be listed as a claim, but it will not raise the evidence score).
- A benchmark on a different model/quant without labeling it.

## Data changes

- Curated judgments: `data/agents.json`, `data/models.json`.
- Scrape targets: `config/targets.json`.
- After changing curated data, run:

```bash
make check
python3 scripts/render.py
```

- If you change the scraper or renderer, run `python3 scripts/scrape.py --offline` first to confirm the existing snapshot still renders.

## Compatibility scoring

Use the rubric in [docs/methodology.md](docs/methodology.md). A score change must include a reason and a source. Do not raise a score because a project is popular.

## Pull requests

- Keep changes focused.
- Include the source URL and the date of the claim.
- Do not commit model weights or large binaries.
- If you add a target, add it to `config/targets.json` and, if it is a curated agent/encoding, to the matching JSON file.

## License

By contributing, you agree that your contributions are licensed under the MIT License.
