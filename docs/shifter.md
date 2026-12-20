# shifter-780m: Vulkan engine for the Radeon 780M (SHI4 checkpoints)

**Status: experimental second runtime. Install it alongside llama.cpp, not instead of it.**

`busterwood/shifter-780m` is a standalone C++/Vulkan inference engine tuned for
AMD RDNA3 integrated GPUs (`gfx1103`, Radeon 780M). It is **not** a llama.cpp
fork and **not** a drop-in GGUF runtime: it uses custom Shifter formats
(`SHI4-G8` routed experts, optional `SQ6-G8A1S1` output head, INT8-channel
dense weights) and its own OpenAI-compatible server. The model file is
`chrisjaustin/Qwen4-35B-A3B-SHI4-GGUF`; the Engram is the standard Unsloth Q8
Engram.

This page records what was verified on a Framework 13 AMD 7040 (Ryzen 7 7840U,
Radeon 780M, 86 GB, CachyOS, kernel 7.3.6, Mesa RADV 26.3.1) and what remains
publisher evidence.

---

## 1. Supported Qwen4-35B-A3B SHI4 checkpoints

Both checkpoints are downloaded by default (`install-shifter.sh --variant all`)
and can be selected independently:

| Variant | Source repo | Model file | Engram / projector |
|---|---|---|---|
| **`chris`** | `chrisjaustin/Qwen4-35B-A3B-SHI4-GGUF` | `Qwen4-35B-A3B-SHI4.gguf` (~20.1 GiB, SHI4-G8 experts + SQ6 head) | Unsloth `engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file` + `mmproj-F16.gguf` |
| **`swift`** | `luispabon/Swift-Qwen4-35B-A3B-SHI4-GGUF` | `Swift-Qwen4-35B-A3B-SHI4.gguf` (~20.2 GiB, Swift community checkpoint) | Swift `engram/Swift-Qwen4-35B-A3B-engram-Q8_0.gguf_file` + `mmproj-BF16.gguf` |

Layout under `~/.local/share/free-pi-llm/models/qwen4-shifter/`:

```text
chris/Qwen4-35B-A3B-SHI4.gguf
chris/engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file
chris/mmproj-F16.gguf
swift/Swift-Qwen4-35B-A3B-SHI4.gguf
swift/engram/Swift-Qwen4-35B-A3B-engram-Q8_0.gguf_file
swift/mmproj-BF16.gguf
```

---

## 2. Install

The main installer adds Shifter only when asked. It requires an AMD 7040 /
780M and at least 64 GB RAM:

```bash
# Full stack: llama.cpp profile + Shifter engine + both SHI4 checkpoints
./scripts/install.sh --profile safe64 --with-shifter --with-pi-rust --yes

# Already have llama.cpp/agents? Install/update just Shifter:
./scripts/install-shifter.sh

# Only one checkpoint (still installs the engine + launchers):
./scripts/install-shifter.sh --variant chris
./scripts/install-shifter.sh --variant swift

# Engine only, skip the large downloads:
./scripts/install-shifter.sh --no-model

# Tune GTT in the same run (requires sudo and a reboot):
./scripts/install.sh --profile safe64 --tune-uma --with-shifter --yes
sudo reboot
./scripts/amd-uma.sh --check
```

The installer pins `busterwood/shifter-780m` at
`61a7e160f92b49a4d0792c06c9c5dea26bd2e905` (2026-12-20), builds
`build/engine`, creates a Python venv, and writes:

- `~/.local/share/free-pi-llm/start-shifter.sh [chris|swift]`
- `~/.local/share/free-pi-llm/start-shifter-chris.sh`
- `~/.local/share/free-pi-llm/start-shifter-swift.sh`
- `~/.local/share/free-pi-llm/shifter-env.sh`

The server listens on port `8081` by default (`--port` / `--shifter-port`) and uses **262144 tokens** of virtual context capacity (sparse paged KV), matching the llama.cpp Qwen4 profiles here.

---

## 3. Switch between Shifter variants and llama.cpp

```bash
# Select a checkpoint (provider: shifter, model: qwen4-35b-a3b-shi4-chris|swift)
./scripts/runtime.sh select shifter --shifter-model chris
./scripts/runtime.sh select shifter --shifter-model swift

# Start/stop/status the selected server
./scripts/runtime.sh status
./scripts/runtime.sh start
./scripts/runtime.sh stop

# Switch back to llama.cpp (the installer's start-llm.sh model)
./scripts/runtime.sh select llamacpp

# Run an agent directly against the selected runtime
./scripts/runtime.sh run
./scripts/runtime.sh run --agent pi-rust

# Or use the interactive launcher: lists installed models and starts the
# selected server, then asks which agent to launch.
mypi
```

`mypi` detects both Shifter checkpoints and the llama.cpp server. When the
server is already running it offers to use it, stop and start a fresh model,
or stop and exit.

---

## 4. Vetting and caveats

| Check | Result |
|---|---|
| Source license | Apache-2.0 in `LICENSE` |
| Pinned commit | `61a7e160f92b49a4d0792c06c9c5dea26bd2e905` (2026-12-20) |
| Build on this 780M | **Pass** — C++20, Vulkan headers, `glslc`; `build/engine` 32 MB |
| Vulkan microbenchmarks | **Pass** — exact/reference checks recorded in the previous audit |
| Full SHI4 model | Downloaded here (both `chris` and `swift`); end-to-end agent quality is publisher evidence |
| Independent quality eval | None yet; the model cards give KL/argmax/PPL gates, not a third-party agent benchmark |
| Runtime compatibility | Custom SHI4 only; **not** compatible with mainline llama.cpp |

The engine is real and the kernels execute correctly on the target GPU. The
project is young, single-maintainer, and moving quickly; treat it as a
performance option with llama.cpp as the fallback.

Publisher performance (AMD Ryzen 7 8745HS + Radeon 780M + DDR5-5600, RADV):

| Workload | Qwen4 SHI4 (`chris`) |
|---|---:|
| Prefill 1K / 4K / 8K | 760 / 935–984 / 940–993 tok/s (warm Engram) |
| Decode, 1-token, 1.5K–8K context | 22.1–22.5 tok/s |
| Decode + lossless MTP (K=3) | 31.7–40.4 tok/s |
| Resident | ~22.86 GiB with 65K MTP shortlist |

The Swift checkpoint's publisher smoke tests report ~27.1 tok/s generation
(3.25 tokens/round speculation) on the same GPU class. These are publisher
claims, not independently benchmarked here.
