# free-pi-llm

**A one-command installer for a fully local Qwen4‑35B‑A3B coding setup:** it downloads the model, installs llama.cpp (Vulkan/CUDA) or MLX, and packages the `pi` / `pi-rust` agents with context paging — with configurations for 32–96 GB unified-memory laptops, Framework 13 AMD, Apple Silicon, and multi-GPU NVIDIA workstations. Monthly-refreshed compatibility and quantization data backs the defaults.

What the installer does:

1. **Installs model + runtime** — downloads Qwen4‑35B‑A3B once into a persistent, shareable store and configures `llama-server` (Vulkan iGPU/eGPU, CUDA multi-GPU) or the Apple MLX runtime for the detected hardware.
2. **Packages the agents** — installs `pi` (reference) and/or `pi-rust` (yannelli's Rust port) sharing one `~/.pi/agent` setup with the context-paging extension, plus the interactive `mypi` launcher in `~/.local/bin`.
3. **Runs different configurations** — per-hardware profiles (32/64/96 GB AMD, Mac MLX, NVIDIA CUDA, uncensored HauhauCS Q6), explicit device/tensor-split selection, a shared multi-user model store, and instant switching via `runtime.sh select`.

The monthly scraper keeps the evidence behind those defaults current: which agent clones run original Pi extensions or OpenCode plugins, and which Qwen4‑35B‑A3B encoding gives the best quality at each memory class.

> **Live results:** <https://cycologist.github.io/free-pi-llm/>  
> Snapshot date: **2026‑12‑12**. Published results are refreshed by `.github/workflows/monthly.yml`.  
> Framework addendum: [AMD unified memory](docs/amd-uma.md).  
> **Daily-use commands:** [cheatsheet.md](cheatsheet.md) · interactive launcher: `mypi` (installed into `~/.local/bin` by `install.sh`)
> Compatibility is evidence-based, not a guarantee. Test your own extension/plugin set.

---

## TL;DR

### Agents

| Goal | Best choice | Why |
|---|---|---|
| **Pi extensions, native binary** | **`pi-rust`** (`yannelli/pi-rust`) | 1:1 Rust port of upstream Pi: original extensions run on embedded QuickJS with the Node built-ins, same config paths, daily parity harness. Measured here: context-paging 0.4.0 runs unpatched. |
| **Pi extensions, mature ecosystem** | **`oh-my-pi` (`omp`)** | Active Pi fork (≈41k stars) with legacy `@earendil-works/*` import rewriting and `pi.extensions` manifests. Some Pi TUI imports break. |
| **Pi extensions, reference** | **`pi`** (`earendil-works/pi`) | The source of truth: 100% by definition. |
| **OpenCode plugins, Rust** | **`Eternal130/OpenCode-Rust`** | Bun plugin host; claims unmodified community plugins, V1/V2 formats, verified flagship plugin. Young project, so keep upstream as fallback. |
| **OpenCode plugins, reference** | **`anomalyco/opencode`** | The source of truth for `@opencode/plugin` V2. |

`pi` and `pi-rust` share one `~/.pi/agent` setup (settings, models, sessions, extensions), with context-paging 0.4.0.

**Recommended default for this repo:** regular `pi` (the reference harness) for the Pi track, with `pi-rust` as the Rust agent; `Eternal130/OpenCode-Rust` for the OpenCode track, with `oh-my-pi` / upstream `opencode` as mature fallbacks.

### Model encodings

Qwen4‑35B‑A3B is **35B total / 3B active**, plus a **20.48B‑parameter n‑gram embedding (“Engram”)** and a **0.5–1.7 GB MTP head** (precision follows the quant). The Engram is a lookup table, not a matrix multiply: it can live on SSD and be read per token. **Quantize the Engram separately from the transformer layers.**

| Memory | Best default | Resident weights | Download | Notes |
|---|---|---:|---:|---|
| **32 GB, Framework 13 AMD** | **GSQ‑RCO `IQ3_XXS`** + Q8 Engram on SSD | ≈15.5 GB | 37.3 GB total | 100.2% of BF16 benchmark average; fits a 16 GB iGPU UMA buffer. |
| **32 GB, Mac** | **Unsloth `UD-IQ4_XS`** | 20.5 GB | 32.0 GB | Safe with macOS wired-memory limits; KLD 0.0532. |
| **32 GB, max quality** | **Unsloth `UD-Q4_K_XL`** | 24.7 GB | 36.2 GB | KLD 0.0375 with IQ4_NL; tight on 32 GB, raise the macOS wired limit or close apps. |
| **32 GB, high-accuracy Engram** | **Unsloth `UD-Q4_K_XL` + Q8** | 24.7 GB | 46.4 GB | KLD 0.0352; +10.2 GB download, same resident RAM. Below Q4, spend the bytes on the backbone instead. |
| **64 GB, balanced** | **Unsloth `UD-Q6_K_XL`** | 30.5 GB | 52.2 GB | KLD 0.0247; Q8 Engram already bundled. |
| **64 GB, headroom** | **Unsloth `UD-Q4_K_XL` + Q8** | 24.7 GB | 46.4 GB | KLD 0.0352; 5.8 GB less resident/download than Q6 if context/headroom matters. |
| **64 GB, max quality** | **Unsloth `UD-Q8_K_XL`** | 40.5 GB | 62.3 GB | KLD 0.0171; best GGUF quality in the published table. |
| **64 GB, Apple MLX** | **oQ6e** or **oQ8e** | 30.8 / 39.0 GB with SSD Engram offload | 48.7 / 62.1 GB | oQ is Apple-only; mixed precision with a separate Engram policy. |
| **96 GB, Framework AMD** | **Unsloth `UD-Q6_K_XL`** + 64 GiB GTT | 30.5 GB | 52.2 GB | **Recommended default:** KLD 0.0247 with speed/headroom for 256K context. |
| **96 GB, max quality** | **Unsloth `UD-Q8_K_XL`** | 40.5 GB | 62.3 GB | Lowest KLD 0.0171; use if you accept lower decode speed and less headroom. |
| **NVIDIA CUDA, ample VRAM (≥48 GB total)** | **`--profile nvidia` Unsloth `UD-Q8_K_XL`** | 40.5 GB GPU + 21.8 GB host RAM | 62.3 GB | Q8 backbone split across all CUDA GPUs, Q8 Engram resident in host RAM/page cache; lowest KLD 0.0171. Auto-selected when ≥48 GB total NVIDIA VRAM is detected. |
| **NVIDIA CUDA, uncensored Q6** | **`--profile hauhau_q6` HauhauCS `Q6_K_P` Balanced** | 30.0 GB GPU + 21.8 GB host RAM | 51.8 GB | HauhauCS Balanced uncensored fine-tune; single GGUF with full Q8_0 Engram + MTP, lowest-size uncensored Q6 option. Needs ≥36 GB NVIDIA VRAM or 64 GB RAM. |

**Engram rule of thumb:** **Q8_0 (21.76 GB) is the highest useful precision.** BF16 (40.96 GB) showed no measurable KLD gain over Q8_0 in Unsloth’s tests. IQ4_NL (11.52 GB) costs about +6% mean KLD on a Q4 model. Upgrade the Engram only at Q4 or above; below Q4 the same bytes are better spent moving the backbone up a tier. GSQ‑RCO + Q8 is the validated sub‑4‑bit exception. Keep the Engram on SSD unless you have RAM to spare.

**Speed rule of thumb:** use **MTP speculative decoding**. On current upstream llama.cpp that is `--spec-type mtp:n_max=2`; older builds use `--spec-type draft-mtp --spec-draft-n-max 2`. Unsloth measured 1.2–1.4× decode speedups; Qwen’s updated MTP weights are in current GGUF/MLX builds.

---

## Install (user-facing)

```bash
git clone https://github.com/cycologist/free-pi-llm.git
cd free-pi-llm

# Ubuntu/Debian prerequisites (Framework 13 AMD)
sudo apt update
sudo apt install -y build-essential cmake git libvulkan-dev glslc \
  vulkan-tools python3 python3-pip curl minisign

# Arch/CachyOS prerequisites
# sudo pacman -Syu --needed base-devel cmake git curl minisign \
#   vulkan-icd-loader vulkan-headers spirv-headers vulkan-tools vulkan-radeon \
#   shaderc python python-huggingface-hub

# Show the plan without changing anything
./scripts/install.sh --dry-run

# Install regular pi + llama.cpp + a 32/64 GB profile.
# Add --with-pi-rust to also install the Rust port as `pi-rust`.
# Models are downloaded once into ~/.local/share/free-pi-llm/models/.
./scripts/install.sh --profile auto --with-pi-rust

# NVIDIA multi-GPU workstation (CUDA, ample VRAM): UD-Q8_K_XL, Q8 backbone
# across all GPUs, Q8 Engram in host RAM, 256K context, pi + pi-rust shared config.
./scripts/install.sh --profile nvidia --with-pi-rust --yes
./scripts/runtime.sh status

# Optional uncensored alternative: HauhauCS Balanced Q6_K_P (single GGUF with
# full Q8_0 Engram + MTP, 51.8 GB total / 30 GB backbone). Files are kept
# separately, so switching back with --profile nvidia --no-model is instant.
./scripts/install.sh --profile hauhau_q6 --with-pi-rust --yes
./scripts/runtime.sh run              # reference pi
./scripts/runtime.sh run --agent pi-rust

# `pi` stays the reference harness. `pi-rust` is the Rust port.

# Check which runtime is active
./scripts/runtime.sh status

# Start the selected server and run regular Pi (starts/stops it for you)
./scripts/runtime.sh run

# Run the Rust port instead
./scripts/runtime.sh run --agent pi-rust

# Optional second runtime: shifter-780m (AMD 7040 / Radeon 780M, 64 GB+).
# The installer refuses --with-shifter unless a Radeon 780M is detected, so it
# will not be tried on an NVIDIA workstation. --with-shifter downloads BOTH
# Qwen4 SHI4 checkpoints (chrisjaustin SHI4+SQ6 and Swift SHI4, ~86 GB) into
# models/qwen4-shifter/{chris,swift}/; pass --no-model to install only the engine.
./scripts/install.sh --profile safe64 --with-shifter --with-pi-rust --yes
./scripts/install-shifter.sh --variant chris    # engine + one checkpoint only
./scripts/runtime.sh select shifter --shifter-model chris   # or: swift
./scripts/runtime.sh start
./scripts/runtime.sh run --agent pi-rust        # agent against the SHI4 server
./scripts/runtime.sh select llamacpp            # switch back

# Interactive launcher: reports server status, lists installed models, then which agent
./scripts/mypi.sh   # or just `mypi` once install.sh has linked it into ~/.local/bin
```

Or start the server yourself:

```bash
source ~/.local/share/free-pi-llm/env.sh
~/.local/share/free-pi-llm/start-active.sh
pi      --provider "$FREE_PI_PROVIDER" --model "$FREE_PI_MODEL_ID"   # reference
pi-rust --provider "$FREE_PI_PROVIDER" --model "$FREE_PI_MODEL_ID"   # Rust port
```

Useful variants:

```bash
# Framework 13 AMD 7040, 96 GB: Q6 default + 64 GiB GTT
./scripts/install.sh --profile safe64 --tune-uma --yes
sudo reboot
./scripts/amd-uma.sh --check
./scripts/runtime.sh select auto
./scripts/runtime.sh run

# NVIDIA CUDA: all visible GPUs are auto-selected (e.g. CUDA0,CUDA1 with an
# automatic memory-proportional split), or choose explicitly:
./scripts/runtime.sh select llamacpp --device CUDA0,CUDA1
./scripts/runtime.sh select llamacpp --device CUDA1            # largest GPU only

# eGPU attached: use the 780M and the eGPU together with a layer split
./scripts/runtime.sh select llamacpp --device Vulkan0,Vulkan1 --tensor-split 6,1

# Mature Pi fork instead of regular pi
./scripts/install.sh --agent omp

# Install only the Rust port as pi-rust, without changing regular pi
./scripts/install.sh --agent pi-rust --profile safe64

# OpenCode track
./scripts/install.sh --agent opencode-rust

# Force a profile / model
./scripts/install.sh --profile amd32
./scripts/install.sh --profile safe64 --yes

# No 30–60 GB download; install tooling only
./scripts/install.sh --no-model

# Apple MLX runtime (experimental; mlx-lm + Unsloth MLX 4-bit)
./scripts/install.sh --runtime mlx --profile mac64

# For oMLX/oQ with SSD N-gram offload, see docs/laptops.md#52-mlx--oq (manual)
```

The installer writes:

- `~/.local/share/free-pi-llm/start-llm.sh` — starts `llama-server` with the right flags (CUDA for the nvidia profile, Vulkan otherwise; for nvidia the Q8 backbone is on GPU and the Engram is resident in host RAM, for laptop profiles the Engram stays on SSD).
- `~/.local/share/free-pi-llm/env.sh` — `LLAMA_BASE_URL`, model id, context size.
- `~/.local/share/free-pi-llm/runtime.env` + `start-active.sh` — the runtime selection.
- `~/.pi/agent/models.json` (Pi track) or the matching agent config, without overwriting unrelated settings.
- **Model files** under `~/.local/share/free-pi-llm/models/` by default:
  - llama.cpp: `models/Qwen4-35B-A3B-GGUF/<variant>/` (`UD-Q8_K_XL/` for `nvidia`/`max64`); HauhauCS Balanced lives in `models/Qwen4-35B-A3B-Uncensored-HauhauCS-Balanced/`

The model store is persistent. Re-running the installer or restarting the
server does **not** download it again; see [docs/models.md](docs/models.md).

### Shared model store (multi-user hosts)

Download the 51.8–62.3 GB model **once** into a neutral world-readable store,
then let each user's installer discover it without downloading again:

```bash
# First user / admin: create /opt/free-pi-llm/models (sudo if needed, mode 2775)
./scripts/install.sh --profile hauhau_q6 --shared-models --with-pi-rust --yes

# Any other user on the same machine: no model download
./scripts/install.sh --profile hauhau_q6 --with-pi-rust --yes
# -> "Found existing model: /opt/free-pi-llm/models/..."
```

`--shared-models` defaults to `/opt/free-pi-llm/models`; override it with
`FREE_PI_SHARED_MODEL_DIR=/srv/free-pi-llm/models` or `--model-dir DIR`.
Auto-discovery also scans `/usr/local/share/free-pi-llm/models`,
`/var/cache/free-pi-llm/models`, `/srv/free-pi-llm/models`, the user store,
`FREE_PI_MODEL_SEARCH_DIRS`, and any `--search-dir DIR` roots. Use
`--no-discover` to disable scanning. Each user still gets their own
`~/.pi/agent/models.json`, `env.sh`, and start scripts pointing at the shared
GGUF. See [docs/models.md](docs/models.md#shared-model-store-multi-user-hosts).

Runtime switching and eGPU routing: [docs/runtime.md](docs/runtime.md).
If the KDE desktop stays dark when the eGPU is powered on during boot:
[docs/egpu-boot.md](docs/egpu-boot.md) (includes the `KWIN_DRM_DEVICES`
colon trap that blacks out *every* boot, dock or no dock).
Model locations and no-redownload behaviour: [docs/models.md](docs/models.md).
Shifter SHI4 engine and both Qwen4 checkpoints: [docs/shifter.md](docs/shifter.md).

Framework-specific setup:

```bash
./scripts/amd-uma.sh --check             # what GTT does the kernel really apply?
sudo ./scripts/amd-uma.sh --apply --gtt-gib 64
sudo reboot
```

`amd-uma.sh` supports rEFInd, GRUB, and systemd-boot. It removes silently ignored `amdttm.*` options and sets the current `ttm.pages_limit` / `ttm.page_pool_size` knobs. See [docs/amd-uma.md](docs/amd-uma.md).

---

## Monthly scraper

```bash
# stdlib-only Python 3.9+
python3 scripts/scrape.py            # GitHub + Hugging Face -> data/latest.json
python3 scripts/render.py            # -> docs/current.md
```

The GitHub Action runs on the 1st of each month (and on demand), commits the snapshot to `data/snapshots/YYYY-MM.json`, and regenerates `docs/current.md`.

What is collected:

- Agent repo stars, forks, last push, license, release, README digest, and compatibility-claim snippets.
- Hugging Face downloads/likes, last modified, file list, exact file sizes, and Engram/quant file classification.
- A diff against the previous snapshot, so regressions and abandoned projects are visible.

Curated judgments live in `data/agents.json` and `data/models.json`; the scraper never invents a compatibility score.

---

## Results at a glance

### Pi-family compatibility

| Agent | Language | Extensions run unmodified? | Discovery | Evidence | Score |
|---|---|---|---|---|---:|
| `pi` (reference) | TypeScript/Bun | Yes, by definition | `.pi/extensions`, `pi.extensions` | Reference implementation | 100 |
| `pi-rust` (`yannelli`) | Rust + QuickJS | **Yes**, 1:1 port; same paths, Node built-ins | Same as `pi` | Daily parity harness + hook-level test | **88** |
| `oh-my-pi` (`omp`) | TypeScript/Bun | **Mostly** — legacy import shims | `.omp/extensions`, `pi.extensions` | Code/docs, no corpus | 78 |
| `PI-Desktop` | Electron + Rust host | Yes (embeds Pi harness) | Pi plugin surface | By construction | 91* |
| `pi-rs` | Rust | No — extensions on roadmap | — | 7 tools only | 5 |
| `rupi` | Rust | No extension system | — | Minimal headless agent | 3 |

\* `PI-Desktop` is a desktop host, not a CLI clone; it is excluded from the CLI ranking.

### OpenCode-family compatibility

| Agent | Language | Plugins run unmodified? | Discovery | Evidence | Score |
|---|---|---|---|---|---:|
| `anomalyco/opencode` (reference) | TypeScript/Bun | Yes, by definition | `.opencode/plugin`, config | `@opencode/plugin` V2 | 100 |
| `Eternal130/OpenCode-Rust` | Rust | **Yes, claimed** | Bun subprocess host | V1/V2, flagship self-check | **84** |
| `CompactAIOfficial/OpencodeSwarms` | TypeScript | Yes (fork) | Inherits upstream | Experimental, stale | 81* |
| `vakandi/opencode-rust` | Rust | Partial — custom TS bridge | `~/.omo/omo.jsonc` | No ABI parity evidence | 54 |
| `ChrisFeldmeier/OpenCodeRust` | Rust | Partial — TS bridge | OpenCode-like | No parity evidence | 50 |
| `anomalyco/opencode-rune` | Rust | No — own Psychoscript plugins | Rune plugins | Desktop client/crates | 41 |
| `Hona/dotnet-opencode` | C#/.NET | Unknown — in development | — | 1:1 port WIP | 26 |
| `opencode-ai/opencode` | Go | No — archived, pre-V2 | — | Original Go project | 5 |

\* Experimental fork; plugin compatibility is inherited, not independently verified.

Full reasoning, sources, and the scoring rubric: **[docs/agents.md](docs/agents.md)**.

### Encoding comparison

| Encoding | Engine / platform | Backbone | Engram | Resident / download | Published quality | Laptop fit |
|---|---|---|---|---|---:|---|
| **Unsloth UD 3.1 GGUF** | llama.cpp, Metal, Vulkan, CUDA | 4.5–8.5 bpw dynamic | IQ4_NL / Q5_1 / Q8_0 / BF16, separate | 20.5–40.5 GB / 32–62 GB | KLD 0.0532 → 0.0171 | **Best overall** |
| **GSQ‑RCO** | llama.cpp (recent), Metal, Vulkan | 2.75–3.50 bpw per-tensor search | Q8_0 or BF16, separate | 15.5 GB / 37.3 GB total | 95.3–100.2% of BF16 | **Best 32 GB AMD** |
| **Strata packs** | Strata engine (Mac/NVIDIA/AMD dGPU) | QAT, 2.13–6.21 bpw experts | PLE Q4/Q8, separate | 23.0–49.8 GB resident incl. Engram | 89.3–97.6% top-1 | Mac/dGPU; not 780M iGPU |
| **oQ (oMLX)** | MLX / Apple Silicon | 4.958–8.736 bpw mixed | 4/6/8-bit, SSD offload | 22.4–39.0 GB | oQ4e ≈ 4.96 bpw | **Best Mac max quality** |
| **Unsloth MLX 4-bit** | MLX / Apple Silicon | ~4-bit dynamic | 4-bit | 34.0 GB | KLD 0.0432 | 64 GB Macs |
| **LookAtMyQuant** | custom MLX/CUDA runtime | trellis/Lloyd–Max | 2.66-bit streamed | 14.7 GB | 88.59% suite | 32 GB Macs; custom runtime |
| **Basalt NVFP4** | Basalt / Blackwell | NVFP4 experts, int8 dense | IQ4_NL, SSD | 34.4 GB | 93.67% top-1 | NVIDIA only |
| **BF16 / Q8_0** | any | 16 / 8.5 bpw | BF16 / Q8_0 | 39–113 GB | baseline | 64 GB+ only |

Full tables, KLD data, Engram sizes, and MTP numbers: **[docs/quantizations.md](docs/quantizations.md)**.

Laptop-specific recommendations and estimated speeds: **[docs/laptops.md](docs/laptops.md)**.

---

## Why this combination?

- **Pi/OpenCode are harnesses, not models.** The harness decides tool-call quality, extension compatibility, and how well a local OpenAI endpoint is used.
- **Qwen4‑35B‑A3B is unusually friendly to unified memory.** Only ~3B parameters are active per token, so decode is memory-bandwidth-bound but not 35B-dense slow. The 20.48B Engram is a sparse lookup table that can be memory-mapped from SSD.
- **The quantization win is in the mixed allocation, not just the average bit width.** The best 3.25 bpw build (GSQ‑RCO) matches BF16 on the publisher’s five-benchmark average; the best 4-bit Unsloth build keeps KLD lower than a naive 4-bit MLX conversion by 87%.
- **32 GB is enough** if the Engram stays on SSD and you choose a ≤21 GB backbone. **64 GB** lets you move to Q6/Q8 backbones without swapping.

---

## Repository layout

```text
.
├── README.md
├── LICENSE
├── config/
│   └── targets.json              # repos and HF models the scraper follows
├── data/
│   ├── agents.json               # curated compatibility judgments
│   ├── models.json               # curated encodings, Engram, profiles
│   ├── latest.json               # generated by scripts/scrape.py
│   └── snapshots/YYYY-MM.json    # monthly history
├── docs/
│   ├── agents.md                 # full compatibility comparison
│   ├── quantizations.md          # full encoding comparison
│   ├── laptops.md                # 32/64/96 GB hardware guide
│   ├── amd-uma.md                # TTM/GTT unified-memory guide for the 780M
│   ├── runtime.md                # llama.cpp device selection, eGPU routing
│   ├── egpu-boot.md              # eGPU at boot: black screen, link/BAR analysis
│   ├── models.md                 # exact model paths and no-redownload rules
│   ├── methodology.md            # scoring, sources, limitations
│   ├── current.md                # generated status page
│   └── index.md                  # optional GitHub Pages landing page
├── scripts/
│   ├── scrape.py                 # stdlib-only monthly scraper
│   ├── render.py                 # Markdown renderer
│   ├── install.sh                # user installer
│   ├── runtime.sh                # llama.cpp device selection, start/stop/run
│   ├── models.sh                 # show/verify persistent model files
│   ├── amd-uma.sh                # GTT diagnostic and boot tuner
│   └── verify.sh                 # post-install health check
└── .github/workflows/monthly.yml
```

---

## Caveats

- **“Runs original extensions” is a spectrum.** ABI-compatible modules can still fail on UI primitives, native npm dependencies, or private internals. The scores reflect published evidence and code inspection, not a run of your private extension set.
- **Quantization quality numbers come from different publishers and different suites.** They are useful for ranking within a family, not as a universal benchmark. GSQ‑RCO reports five agentic/reasoning benchmarks; Unsloth reports KLD and its own accuracy suite; Strata reports next-token agreement; Basalt reports top-1/KLD on a 417-conversation suite.
- **Laptop speeds are estimates unless marked measured.** The measured anchors are an M5 Max 128 GB, an RTX 5090, and an RTX Spark. Framework 13 AMD numbers are bandwidth-based estimates; run `llama-bench` on your own machine.
- **Model licenses:** Qwen4‑35B‑A3B is Apache‑2.0. Quantized derivatives inherit Apache‑2.0. The harnesses are MIT (check each repo).
- **Not affiliated** with Qwen, Alibaba, earendil-works, anomalyco, Unsloth, or any listed project.

---

## License

MIT for this repository’s code and prose. Model weights and third-party tools retain their own licenses.
