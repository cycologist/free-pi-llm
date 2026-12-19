# Laptop guide: 32 GB and 64 GB unified memory

**Snapshot: 2026‑12‑11.** This page turns the encoding data into concrete choices for a **Framework 13 AMD 7040** and **Apple Silicon Macs**, with memory budgets, commands, and speed expectations.

---

## 1. The two laptops

### Framework 13 AMD 7040

| Spec | Value |
|---|---|
| CPU | Ryzen 7 7840U / Ryzen 5 7640U, Zen 4, 8 cores / 16 threads |
| GPU | Radeon 780M, RDNA 3, 12 CUs |
| Memory | 2× DDR5 SO-DIMM, 32, 64, or 96 GB, DDR5-5600 |
| Memory bandwidth | 89.6 GB/s theoretical (dual channel) |
| Runtime | llama.cpp **Vulkan**; CPU fallback |
| Sustained power | ~28 W package |
| OS | Linux (best Vulkan support), Windows |

The 780M has no dedicated VRAM. The BIOS reserves a **UMA frame buffer** (often 512 MB–16 GB); Linux `amdgpu` can also map system RAM through GTT. For a model to be “GPU-resident”, it must fit the UMA/GTT window, not just total RAM.

### Apple Silicon

| Chip | CPU/GPU | Unified memory | Bandwidth (approx.) | Notes |
|---|---|---|---:|---|
| M4 | 10-core / 10-core | up to 32 GB | 120 GB/s | MacBook Air is fanless; sustained decode throttles. |
| M4 Pro | 12–14 / 16–20 | up to 64 GB | 273 GB/s | Best 64 GB value. |
| M4 Max | 14–16 / 32–40 | up to 128 GB | 546 GB/s | High bandwidth; 64 GB is plenty for Q8. |
| M5 | 10 / 10 | up to 32 GB | 153 GB/s | Higher bandwidth than M4. |
| M5 Pro | up to 18 / up to 20 | up to 64 GB | 307 GB/s | Good 64 GB balance. |
| M5 Max | up to 18 / up to 40 | up to 128 GB | 614 GB/s | Measured anchor: 91.2 tok/s on UD‑Q4_K_XL, 118.8 with MTP. |

---

## 2. Memory budget

Use this rough budget before choosing a model:

```text
resident weights
+ KV cache
+ runtime buffers (1–3 GB)
+ OS / desktop (4–8 GB macOS/Linux, 6–10 GB Windows)
+ 10–15% headroom
```

### KV cache

Qwen4’s KV cache is about **10,560 bytes/token** (per Strata’s measurement):

| Context | KV cache |
|---:|---:|
| 8K | 0.08 GB |
| 32K | 0.32 GB |
| 128K | 1.30 GB |
| 256K | 2.60 GB |
| 1M | 10.1 GB |

The Engram on SSD does **not** count against the resident budget, but the page cache and mmap working set do use free RAM. Leave headroom.

### Worked examples

**32 GB Framework, GSQ‑RCO IQ3_XXS:**

```text
15.5 GB weights + 0.32 GB KV (32K) + 2 GB buffers + 6 GB OS ≈ 23.8 GB
→ ~8 GB headroom. Good.
```

**32 GB Mac, UD‑Q4_K_XL:**

```text
24.7 GB weights + 0.32 GB KV + 2 GB buffers + 6 GB macOS ≈ 33 GB
→ over budget. Use UD‑IQ4_XS (20.5 GB) or raise the wired limit and close apps.
```

**64 GB Mac, UD‑Q8_K_XL:**

```text
40.5 GB weights + 1.3 GB KV (128K) + 3 GB buffers + 8 GB macOS ≈ 52.8 GB
→ ~11 GB headroom. Good.
```

---

## 3. Recommendations

### 32 GB

| Platform | Model | Engram | Resident | Download | Why |
|---|---|---|---:|---:|---|
| **Framework 13 AMD 7040** | **GSQ‑RCO IQ3_XXS** | Q8_0 SSD | 15.5 GB | 37.3 GB | Fits 16 GB UMA; 100.2% benchmark recovery. |
| Framework 13 AMD, quality-first | Unsloth UD‑IQ4_XS | IQ4_NL | 20.5 GB | 32.0 GB | Better KLD; may split to CPU if the iGPU can’t hold it. |
| **Mac, safe** | **Unsloth UD‑IQ4_XS** | IQ4_NL | 20.5 GB | 32.0 GB | Leaves ~11 GB for macOS/context. |
| Mac, high-accuracy Engram | Unsloth UD‑IQ4_XS | **Q8_0** | 20.5 GB | 42.2 GB | Best table at the same resident RAM; +10.2 GB download. |
| Mac, max 4-bit | Unsloth UD‑Q4_K_XL | IQ4_NL | 24.7 GB | 36.2 GB | Best 4-bit GGUF; tight. |
| **Mac, max 4-bit + Q8** | **Unsloth UD‑Q4_K_XL** | **Q8_0** | 24.7 GB | 46.4 GB | KLD 0.0352; the best 32 GB quality combo if 24.7 GB resident fits. |
| Mac, MLX | oQ4e | 4-bit SSD offload | 22.4 GB | 35.2 GB | Slightly better than UD‑Q4_K_XL; Apple-only. |

**Engram upgrade rule for 32 GB:** going from IQ4_NL to Q8_0 adds **10.24 GB of download and zero resident RAM**. It is worth it at **Q4 or above**; below Q4 the bytes are better spent moving the backbone up. The practical choices are `UD-Q4_K_XL + Q8_0` (24.7 GB resident, 46.4 GB download) if the resident set fits, `UD-IQ4_XS + Q8_0` (20.5 GB / 42.2 GB) if it does not, and **GSQ IQ3_XXS + Q8_0** on the Framework AMD (15.5 GB / 37.3 GB) as the default. BF16 is not worth it: it ties Q8_0 on KLD and adds 19.2 GB.

### 64 GB

| Platform | Model | Engram | Resident | Download | Why |
|---|---|---|---:|---:|---|
| **Any GGUF** | **Unsloth UD‑Q6_K_XL** | Q8_0 bundled | 30.5 GB | 52.2 GB | Best balance; KLD 0.0247. |
| Any GGUF, headroom | Unsloth UD‑Q4_K_XL | Q8_0 | 24.7 GB | 46.4 GB | KLD 0.0352; 5.8 GB less resident/download than Q6. |
| Any GGUF, max | Unsloth UD‑Q8_K_XL | Q8_0 bundled | 40.5 GB | 62.3 GB | Lowest KLD 0.0171. |
| **Mac MLX** | **oQ6e** | 6-bit SSD offload | 30.8 GB | 48.7 GB | Best Apple-only balance. |
| Mac MLX, max | oQ8e | 8-bit SSD offload | 39.0 GB | 62.1 GB | Highest Apple-only quality. |
| **Framework AMD** | **UD‑Q6_K_XL** | Q8_0 bundled | 30.5 GB | 52.2 GB | Use Vulkan/GTT; fall back to GSQ if the driver refuses. |

### NVIDIA multi-GPU workstation (CUDA, ample VRAM)

| VRAM | Profile | Model | Resident | Download | Why |
|---|---|---|---|---:|---:|
| 48–64 GB total | `nvidia` | Unsloth `UD-Q8_K_XL` + Q8 Engram | 40.5 GB GPU + 21.8 GB host RAM | 62.3 GB | Fits with room for 128K context; llama.cpp keeps the Engram/PLE table on the host. |
| 64 GB+ total (e.g. 24 GB + 48 GB) | **`nvidia`** | **Unsloth `UD-Q8_K_XL` + Q8 Engram in host RAM** | **40.5 GB GPU + 21.8 GB host RAM** | **62.3 GB** | Q8 backbone split across CUDA devices (auto memory-proportional split); lowest KLD (0.0171). |
| NVIDIA ≥36 GB VRAM or 64 GB RAM | `hauhau_q6` | HauhauCS **Balanced uncensored Q6_K_P** + full Q8_0 Engram | 30.0 GB GPU/RAM + 21.8 GB host RAM/SSD | 51.8 GB | Uncensored fine-tune; single GGUF with Q8 Engram + MTP. |

```bash
# Detects CUDA devices, installs CUDA llama.cpp if needed, Q8_K_XL, pi + pi-rust
./scripts/install.sh --profile nvidia --with-pi-rust --yes
./scripts/runtime.sh status     # CUDA0, CUDA1, auto split (e.g. 1,2)

# Optional uncensored alternative, installed separately:
./scripts/install.sh --profile hauhau_q6 --with-pi-rust --yes
./scripts/runtime.sh start
./scripts/runtime.sh run              # pi
./scripts/runtime.sh run --agent pi-rust
```

`--profile auto` selects `nvidia` when `nvidia-smi` reports at least 48 GB total
VRAM. The Q8 backbone is split across all CUDA GPUs with a memory-proportional
tensor split (for a 24 GB + 48 GB pair: `CUDA0,CUDA1` with split `1,2`). The
Q8 Engram/PLE table stays on the host (llama.cpp's input layer is always CPU),
with `--lazy-mode off` keeping it resident in host RAM/page cache for speed.
Both `pi` and `pi-rust` read the same `~/.pi/agent/models.json` provider
(`llamacpp`) and the shared context-paging 0.4.0 extension. To override the
automatic split: `./scripts/runtime.sh select llamacpp --device CUDA0,CUDA1
--tensor-split 1,2`.

### 96 GB Framework 13 AMD

| Stack | Model | Resident | Download | Why |
|---|---|---:|---:|---|
| **llama.cpp Vulkan, default** | **Unsloth UD‑Q6_K_XL** | 30.5 GB | 52.2 GB | **Recommended:** KLD 0.0247 with headroom for 128K context, page cache and desktop apps. |
| llama.cpp Vulkan, max quality | Unsloth UD‑Q8_K_XL | 40.5 GB | 62.3 GB | Lowest published KLD (0.0171); slower and leaves less headroom. |
| **Shifter-780M, specialized** | **SHI4 + Q8 Engram** | ~22.9 GB | ~44 GB | 780M-specific Vulkan kernels; fast prefill/decode with MTP. Custom format, single-maintainer project; keep llama.cpp as fallback. |

Recommendation for a 96 GB Framework: install **both**. Use llama.cpp/UD‑Q6_K_XL as the default quality/speed path (Q8 if you specifically want minimum KLD), and Shifter/SHI4 when prefill or MTP decode speed matters. Set GTT to 64 GiB, not 96 GiB: the OS and page cache still need RAM.

### 32 GB with a hard disk budget

If you cannot spare 32–37 GB of download, the smaller Unsloth quants are viable:

| Quant | Resident | Download | Quality |
|---|---:|---:|---|
| UD‑IQ2_M | 15.1 GB | 26.6 GB | 94.3% accuracy, KLD 0.1084 |
| UD‑Q2_K_XL | 16.2 GB | 27.7 GB | 94.8%, KLD 0.0928 |
| UD‑IQ3_XXS | 17.2 GB | 28.7 GB | 94.8%, KLD 0.0760 |

Below IQ3, expect looping on agentic tasks; use `min_p=0.01`, `presence_penalty=1.5`.

---

## 4. Framework 13 AMD setup

### 4.1 BIOS / firmware

1. Update to the latest Framework BIOS.
2. **8 GB UMA is enough.** The BIOS carve-out is not the model budget; the dynamic **GTT** window is. A 16 GB carve-out removes RAM from Linux and is not required for a 20–30 GB model. Keep the carve-out at 8 GB unless you have a specific display/game reason.
3. Keep dual-channel memory installed (2×16, 2×32, or 2×48 GB). Single-channel halves bandwidth.
4. On a 96 GB machine, target **64 GiB GTT**; on 64 GB, **40 GiB**; on 32 GB, **16 GiB**. See [amd-uma.md](amd-uma.md).
5. The installer counts the 780M UMA carve-out back into installed RAM, so a 64 GB Framework with an 8 GB carve-out is treated as 64 GB, not 60 GB. `--profile safe64` therefore works on a 64 GB Framework without lowering the profile threshold.

### 4.2 Linux prerequisites (Ubuntu/Fedora/Arch)

Ubuntu/Debian:

```bash
sudo apt update
sudo apt install -y build-essential cmake git libvulkan-dev glslc \
  vulkan-tools python3 python3-pip curl minisign
```

Fedora:

```bash
sudo dnf install -y gcc-c++ cmake git vulkan-loader-devel vulkan-headers \
  glslc vulkan-tools python3 python3-pip curl minisign
```

Arch/CachyOS:

```bash
sudo pacman -Syu --needed base-devel cmake git curl minisign \
  vulkan-icd-loader vulkan-headers spirv-headers vulkan-tools vulkan-radeon \
  shaderc python python-huggingface-hub
```

Verify Vulkan:

```bash
vulkaninfo --summary
```

You should see the Radeon 780M (RADV or AMDVLK). If not, install the Mesa RADV driver (`mesa-vulkan-drivers`).

### 4.3 Build llama.cpp with Vulkan

```bash
git clone --depth 1 https://github.com/ggml-org/llama.cpp
cd llama.cpp
cmake -B build -DCMAKE_BUILD_TYPE=Release -DGGML_VULKAN=ON -DGGML_NATIVE=ON
cmake --build build -j"$(nproc)"
sudo install -m755 build/bin/llama-server /usr/local/bin/
llama-server --version
```

If you prefer a package, `llama.cpp` is also in some distros, but ensure it is built with Vulkan.

### 4.4 Run

```bash
llama-server \
  -m ~/.local/share/free-pi-llm/models/Qwen4-35B-A3B-GSQ-RCO-GGUF/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf \
  --alias qwen4-35b-a3b \
  --host 127.0.0.1 --port 8080 \
  -c 32768 -ngl 99 -fa on --jinja \
  -ot per_layer_token_embd=CPU --defer-ple \
  --spec-type mtp:n_max=2
```

Flag names depend on the llama.cpp build:

- **Current upstream** (the installer builds this): `--defer-ple` keeps the Engram on disk; MTP is `--spec-type mtp:n_max=2`; separate shards are `--ple`/`--shard` on builds that expose it.
- **Unsloth-style builds**: `--load-mode mmap --lazy-mode on` and `--spec-type draft-mtp --spec-draft-n-max 2`. The installer detects which set your binary supports and writes the matching script.

For the GSQ build, link the Q8 Engram as the second shard or pass `--ple`/`--shard` if your build supports it. The installer does this automatically; on a build without a shard flag it creates the `-00002-of-00002.gguf` symlink.

If Vulkan allocation fails:

```bash
# Reduce GPU layers until it fits
-ngl 28   # or 24, 20, 16
```

For a 20.5 GB Unsloth model on a 16 GB UMA buffer, expect a partial offload. You can also run CPU-only:

```bash
-ngl 0
```

CPU-only decode on an 8-core 7840U is roughly **8–14 tok/s** for a 3B-active MoE at 4-bit, depending on memory pressure.

### 4.5 Linux GTT (the important part)

Check the GTT window:

```bash
cat /sys/class/drm/card*/device/mem_info_gtt_total
cat /sys/module/ttm/parameters/pages_limit
cat /sys/module/ttm/parameters/page_pool_size
journalctl -k -b | grep 'GTT memory ready'
```

`pages_limit` and `page_pool_size` are in **4 KiB pages**; 1 GiB = 262144 pages. The current kernel knob is `ttm.pages_limit`, not `amdttm.pages_limit`, and `amdgpu.gttsize` is deprecated. Do not force a huge GTT on a 32 GB machine; leave RAM for the OS.

Use the helper instead of editing boot files by hand:

```bash
./scripts/amd-uma.sh --check              # read-only; shows GTT, UMA, bootloader
sudo ./scripts/amd-uma.sh --apply --gtt-gib 64   # 96 GB Framework; reboot after
```

The script supports rEFInd, GRUB, and systemd-boot, writes a timestamped backup, removes stale `amdttm.*`/`amdgpu.gttsize`, and sets `ttm.pages_limit` + `ttm.page_pool_size`. Full details and the 32/64/96 GB tables are in [amd-uma.md](amd-uma.md).

### 4.6 Shifter-780M (optional second runtime)

`shifter-780m` is a specialized Vulkan engine for `gfx1103`. It is **not** a llama.cpp drop-in: it uses a custom SHI4 GGUF and has its own server. It uses the same Mesa RADV Vulkan driver and can be installed alongside llama.cpp:

```bash
./scripts/install.sh --profile safe64 --with-shifter
# or, if llama.cpp is already installed:
./scripts/install-shifter.sh
```

Shifter listens on port 8081 by default and exposes an OpenAI-compatible endpoint
at `http://127.0.0.1:8081/v1` with model `qwen4-35b-a3b-shifter`. llama.cpp stays
on 8080. Switch with:

```bash
./scripts/runtime.sh status
./scripts/runtime.sh select auto     # eGPU -> llama.cpp, iGPU -> Shifter
./scripts/runtime.sh select shifter  # force 780M Shifter
./scripts/runtime.sh select llamacpp # force Vulkan (iGPU or eGPU)
./scripts/runtime.sh run
```

With an eGPU attached, auto selects llama.cpp and pins the Vulkan device; with
only the 780M it selects Shifter. Model files are never re-downloaded. Vetting
notes, measured microbenchmarks, and the pinned commit are in
[shifter.md](shifter.md); switching details are in [runtime.md](runtime.md) and
paths are in [models.md](models.md).

---

## 5. Mac setup

### 5.1 llama.cpp (GGUF)

```bash
brew install llama.cpp
llama-server --version
```

Run the same command as above, but **omit `--defer-ple` if your macOS build does not list it** (`--defer-ple` is Linux/Windows-only on current upstream). On Apple Silicon, `-ngl 99` uses Metal; `-ot per_layer_token_embd=CPU` keeps the PLE tensor off the GPU and lets the Engram be read from SSD/CPU. The installer detects the supported flag set automatically.

For a 32 GB Mac running UD‑Q4_K_XL (24.7 GB), macOS may refuse the allocation under the default GPU wired limit. Check:

```bash
sysctl iogpu.wired_limit_mb
```

You can raise it temporarily:

```bash
sudo sysctl iogpu.wired_limit_mb=26624   # 26 GiB, 32 GB machine
```

This is a system-wide trade-off: it leaves less memory for macOS and other apps. Prefer UD‑IQ4_XS unless you need the extra quality and can close everything else.

### 5.2 MLX / oQ

The installer's `--runtime mlx` path installs `mlx-lm` and the Unsloth MLX 4-bit checkpoint. That is a convenient baseline, but it does **not** include oQ's SSD N-gram offload or oMLX's MTP handling. For oQ, install **oMLX** from its release page, then:

1. Add the oQ model directory.
2. Enable **SSD N-gram Offload**.
3. Set context to 32K for 32 GB machines, 128K for 64 GB.
4. Enable MTP if the build exposes it.

If you only have `mlx_lm`, use Unsloth’s **dynamic** MLX 4-bit, not a naive `mlx_lm.convert -q` 4-bit. The naive conversion has mean KLD 0.3356 and top‑1 79.44%, versus 0.0432 / 92.80% for Unsloth’s dynamic MLX 4-bit.

### 5.3 Thermal behavior

- **MacBook Air (M4/M5, fanless):** sustained decode drops after a few minutes. Use IQ4_XS and shorter contexts.
- **MacBook Pro (M4/M5 Pro/Max):** active cooling; sustained performance is close to peak.
- **Framework 13:** 28 W sustained; expect fan noise under long prefill. A laptop stand helps.

---

## 6. Speed expectations

### Measured anchors

| Device | Model | Decode | With MTP/drafter | Source |
|---|---|---:|---:|---|
| **M5 Max 128 GB** | Unsloth UD‑Q4_K_XL | **91.2 tok/s** | **118.8 tok/s** | Unsloth |
| M5 Max 128 GB | Unsloth MLX 4-bit | 75 tok/s | — | Unsloth |
| M5 Max 128 GB | LookAtMyQuant 14.7 GB | 64.7 tok/s | 78.4 tok/s | LookAtMyQuant |
| M5 Max 128 GB | Strata Compact | 79.4 tok/s | — | Strata |
| M5 Max 128 GB | GSQ‑RCO IQ3_XXS | ≈78 tok/s | — | GSQ/Unsloth chart |
| RTX 5090 32 GB | Unsloth UD‑Q4_K_XL | 174.9 tok/s | 224.0 tok/s | Unsloth |
| RTX Spark 128 GB | Unsloth UD‑Q4_K_XL | 62.8 tok/s | 84.9 tok/s | Unsloth |
| RTX 5070 12 GB | UD‑Q4_K_XL | 63 tok/s (story) | — | Strata |
| RTX 5070 12 GB | GSQ‑RCO IQ3_XXS | 115 tok/s | — | Strata |
| RTX 5070 12 GB | UD‑IQ4_XS | 94 tok/s | — | Strata |
| Radeon AI PRO R9700 32 GB | UD‑Q4_K_XL | 63 tok/s (story), 87 (code) | — | Strata |

### Laptop estimates

These scale the M5 Max measured decode by memory bandwidth and model size. They are **estimates**, not measurements. Run `llama-bench` on your own machine.

| Device | Model | Estimate | Confidence |
|---|---|---:|---|
| Framework 13 7840U 32 GB | GSQ‑RCO IQ3_XXS / UD‑IQ4_XS | **10–18 tok/s** | low |
| Framework 13 7840U 64 GB | UD‑Q6_K_XL | **8–14 tok/s** | low |
| MacBook Air M4 32 GB | UD‑IQ4_XS | **16–22 tok/s** | medium |
| MacBook Pro M4 Pro 64 GB | UD‑Q6_K_XL | **35–45 tok/s** | medium |
| MacBook Pro M4 Max 64 GB | UD‑Q8_K_XL | **70–85 tok/s** | medium |
| MacBook Pro M5 32 GB | UD‑IQ4_XS | **20–27 tok/s** | medium |
| MacBook Pro M5 Pro 64 GB | UD‑Q6_K_XL | **40–50 tok/s** | medium |
| MacBook Pro M5 Max 64 GB | UD‑Q8_K_XL | **85–95 tok/s** | high |

Why the Framework is lower: dual-channel DDR5-5600 is ~89.6 GB/s theoretical, and llama.cpp’s MoE path achieves roughly 25% of peak on this class of CPU/iGPU. A 3B-active model at ~4.5 bpw reads ~1.7 GB per token; 89.6 × 0.25 / 1.7 ≈ 13 tok/s. Prefill is much faster.

---

## 7. Pi / OpenCode connection

Once `llama-server` is running:

```bash
curl http://127.0.0.1:8080/health
curl http://127.0.0.1:8080/v1/models
```

The model id is the `--alias` value (`qwen4-35b-a3b`).

### Pi (`pi` / `pi-rust`)

`llamacpp` is a built-in local provider; use a dummy API key if your config requires one:

```bash
pi --provider llamacpp --model qwen4-35b-a3b
```

If you use a non-default port, add a `models.json` entry:

```json
{
  "providers": {
    "llamacpp": {
      "api": "openai-completions",
      "apiKey": "local",
      "baseUrl": "http://127.0.0.1:8081/v1",
      "models": [{ "id": "qwen4-35b-a3b" }]
    }
  }
}
```

### oh-my-pi (`omp`)

Use the same OpenAI-compatible endpoint in its provider config. The exact config path is `~/.omp/agent/`; see the project docs. The installer writes a compatible `models.json` when possible.

### OpenCode

Add an OpenAI-compatible provider pointing at `http://127.0.0.1:8080/v1`, with model `qwen4-35b-a3b` and a dummy API key. For `Eternal130/OpenCode-Rust`, the upstream `opencode.json` provider shape is supported.

---

## 8. Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `unknown model architecture` | llama.cpp too old for Qwen4/GSQ | Update to the latest build; GSQ needs recent tensor support. |
| `failed to allocate Vulkan buffer` | Model + context exceed UMA/GTT | Lower `-ngl`, lower `-c`, or use GSQ‑RCO IQ3_XXS. |
| `failed to load model` after downloading split GGUF | Missing second shard / Engram | Download all shards; link the Engram as `-00002-of-00002.gguf` or pass `--ple`. |
| Very slow decode | Model on CPU or swapping | Check `-ngl`, memory pressure, and SSD; close other apps. |
| Pi says model not found | Alias mismatch | Use the exact `--alias`; check `/v1/models`. |
| Metal OOM on 32 GB Mac | Wired limit | Use UD‑IQ4_XS or raise `iogpu.wired_limit_mb` temporarily. |
| Output loops | Too-small quant | Use IQ3_XXS or larger; set `min_p=0.01`, `presence_penalty=1.5`. |
| Fan noise / throttling | Sustained 28 W / fanless Mac | Shorten context, lower quant, improve cooling. |

---

## 9. Sources

- Framework 13 AMD 7040 specifications: <https://frame.work/laptop13>
- AMD Ryzen 7040 series / Radeon 780M: <https://www.amd.com/en/products/processors/laptop/ryzen/7000-series.html>
- llama.cpp Vulkan build: <https://github.com/ggml-org/llama.cpp/blob/master/docs/build.md>
- Unsloth Qwen4 guide: <https://unsloth.ai/docs/models/qwen4>
- Strata hardware/speed docs: <https://github.com/Niko1221/Strata/blob/main/docs/MODELS.md>
- Apple Silicon memory bandwidth: Apple product specifications (approximate; generation-dependent).
