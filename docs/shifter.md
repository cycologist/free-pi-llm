# shifter-780m: specialized Vulkan engine for the Radeon 780M

**Status: valid and buildable, but experimental. Install it alongside llama.cpp, not instead of it.**

`busterwood/shifter-780m` is a standalone C++/Vulkan inference engine tuned for
AMD RDNA3 integrated GPUs (`gfx1103`, Radeon 780M). It is **not** a llama.cpp
fork and **not** a drop-in GGUF runtime: it uses custom Shifter formats
(`SHI4-G8` routed experts, `SQ6-G8A1S1` output head, INT8-channel dense
weights) and its own OpenAI-compatible server. The model file is
`chrisjaustin/Qwen4-35B-A3B-SHI4-GGUF`; the Engram is the standard Unsloth Q8
Engram.

This page records what was actually verified on a Framework 13 AMD 7040
(Ryzen 7 7840U, Radeon 780M, 96 GB, CachyOS, kernel 7.3.6, Mesa RADV 26.3.1)
and what remains publisher evidence.

---

## 1. Vetting result

| Check | Result |
|---|---|
| Source license | Apache‑2.0 in `LICENSE` (GitHub API labels it “Other” because of the appended copyright notice) |
| Pinned commit | `27a9eda65c526dfab5222e14254ed4ebde21f56c` (2026‑12‑09) |
| Repository age | Created 2026‑12‑02; 68 commits in the first week |
| Maintainers | 1 contributor (`busterwood`) |
| Stars / forks / open issues | 48 / 6 / 26 at audit time |
| Releases | 0 (build from source) |
| Build on this 780M | **Pass** — C++20, Vulkan headers, `glslc`; `build/engine` 31 MB |
| Vulkan microbenchmarks | **Pass** — exact/reference checks below |
| Full 21.5 GB SHI4 model | **Not run in this audit** (44 GB download); publisher numbers below |
| Independent quality eval | None yet; the model card gives KL/argmax/PPL gates, but not a third-party agent benchmark |
| Runtime compatibility | Custom SHI4 only; **not** compatible with mainline llama.cpp |

The engine is real and the kernels execute correctly on the target GPU. The
project is young, single-maintainer, and moving quickly; treat it as a
performance option with llama.cpp as the fallback.

### Build and kernel evidence (this machine)

Built from the pinned commit with:

```bash
make -j16 CXXFLAGS="-O2 -g -std=c++20 -Wall -Wextra -Wshadow \
  -Wno-missing-field-initializers -I/path/to/Vulkan-Headers/include"
```

The system lacked `vulkan/vulkan.h`, so the audit used the Khronos
Vulkan-Headers checkout. The project’s install script handles this case.

Measured microbenchmarks (the engine’s own `build/bench_*` tools):

```text
bench_attn  n=8192   402.7 us   41.7 GB/s   rel err 7.39e-07
bench_fa    8K prefill, one layer: 60.4 ms (9.10 TFLOPS useful), rel err 3.98e-04
bench_gemm  gdn.in  12288x2048 T=1024  7.606 ms  6.78 TOPS  exact
bench_gemm  attn.in  9216x2048 T=1024  6.626 ms  5.83 TOPS  exact
bench_moe   gate/up 1024x2048          8.727 ms  3.94 TOPS  exact
bench_moe   down    2048x512           6.749 ms  2.55 TOPS  exact
```

These are kernel-level checks, not an end-to-end agent benchmark. They show the
Vulkan pipelines compile and produce reference-matching results on `gfx1103`.

### Publisher performance (not reproduced)

From the model card / `PERFORMANCE.md`, on a Ryzen 7 8745HS + 780M + DDR5‑5600:

| Workload | Publisher result |
|---|---:|
| Prefill 1K / 4K / 8K | 760 / 935–984 / 940–993 tok/s (warm Engram) |
| Decode, 1-token, 1.5K–8K context | 22.1–22.5 tok/s |
| Decode + lossless MTP (K=3) | 31.7–40.4 tok/s |
| Resident | ~22.86 GiB with 65K MTP shortlist |

Those are plausible for a 780M but are **publisher claims** until reproduced.
The engine’s own `PERFORMANCE.md` also reports llama.cpp Q4_K_M baseline
numbers around 20–25 tok/s decode on the same class of machine.

---

## 2. Install alongside llama.cpp

The main installer adds Shifter only when asked. It requires an AMD 7040 /
780M and at least 64 GB RAM:

```bash
# Full stack: llama.cpp UD-Q6_K_XL + Shifter SHI4 + Q8 Engram
./scripts/install.sh --profile safe64 --with-shifter

# 96 GB: Q6 default llama.cpp path + Shifter (Q8 optional with --profile max64)
./scripts/install.sh --profile safe64 --with-shifter

# Already have llama.cpp? Install just Shifter:
./scripts/install-shifter.sh
```

To tune GTT in the same run (requires sudo and a reboot):

```bash
./scripts/install.sh --profile safe64 --with-shifter --tune-uma --yes
sudo reboot
./scripts/amd-uma.sh --check
```

The Shifter installer:

1. Installs Vulkan headers, `glslc`, C++/CMake, and Python venv packages
   (`numpy`, `tokenizers`, `jinja2`, `pillow`, `huggingface_hub`).
2. Clones `busterwood/shifter-780m` and checks out the pinned commit.
3. Builds `build/engine`; falls back to a local Vulkan-Headers checkout if the
   distro headers are missing.
4. Downloads the SHI4 GGUF, Unsloth Q8 Engram, and `mmproj-F16.gguf`.
5. Writes `~/.local/share/free-pi-llm/start-shifter.sh` and `shifter-env.sh`.
6. Writes a `shifter` provider into Pi’s `models.json` when using
   `install.sh --with-shifter`.

Default layout:

```text
~/.local/share/free-pi-llm/
├── src/shifter-780m/              # pinned source + build/engine + .venv
├── models/qwen4-shifter/
│   ├── Qwen4-35B-A3B-SHI4.gguf
│   ├── engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file
│   └── mmproj-F16.gguf
├── start-shifter.sh               # port 8081
└── shifter-env.sh
```

The SHI4/Engram/mmproj files under `models/qwen4-shifter/` are persistent and
are **not** downloaded again when the server or machine restarts. The installer
skips a complete Shifter set and only fetches missing files. The llama.cpp set
lives separately under `models/Qwen4-35B-A3B-GGUF/`; see
[models.md](models.md) for exact paths and verification.

If you already have the Unsloth Engram and mmproj under the llama.cpp model
directory, you can save 22 GB by pointing `SHIFTER_ENGRAM` / `SHIFTER_MMPROJ`
at those files instead of downloading duplicates.

---

## 3. Run

```bash
source ~/.local/share/free-pi-llm/shifter-env.sh
~/.local/share/free-pi-llm/start-shifter.sh
curl http://127.0.0.1:8081/health
curl http://127.0.0.1:8081/v1/models
```

The server is OpenAI-compatible. In Pi:

```bash
pi --provider shifter --model qwen4-35b-a3b-shifter
```

The provider is written automatically by `install.sh --with-shifter`:

```json
{
  "providers": {
    "shifter": {
      "api": "openai-completions",
      "apiKey": "local",
      "baseUrl": "http://127.0.0.1:8081/v1",
      "models": [
        {
          "id": "qwen4-35b-a3b-shifter",
          "name": "Qwen4-35B-A3B SHI4 (shifter-780m)",
          "contextWindow": 131072,
          "maxTokens": 8192
        }
      ]
    }
  }
}
```

For OpenCode / OpenCode-Rust, add the same OpenAI-compatible base URL and model
id. Keep llama.cpp on port 8080; switch providers per task or per agent.

### Switch without editing configs

```bash
./scripts/runtime.sh status
./scripts/runtime.sh select auto      # eGPU -> llama.cpp; 780M -> Shifter
./scripts/runtime.sh select shifter   # force Shifter on the 780M
./scripts/runtime.sh select llamacpp  # force Vulkan, iGPU or eGPU
./scripts/runtime.sh run -- pi
```

Both providers stay in `models.json`; only `runtime.env` and
`start-active.sh` change. With an eGPU attached, auto selects llama.cpp and
sets `LLAMA_DEVICE=VulkanN` so the model is not split across the iGPU and eGPU.
Full details: [runtime.md](runtime.md).

Capacity defaults to 131072 tokens on 64 GB and 204800 on 96 GB. Override with
`SHIFTER_CAPACITY=...` if you have the GTT headroom.

---

## 4. Risks and limits

- **Not a llama.cpp replacement.** The SHI4 file cannot be loaded by
  `llama-server`; the Shifter engine cannot load standard Unsloth GGUFs.
- **One maintainer, no release.** Pin the commit; review the diff before
  bumping. The repository had 26 open issues and rapid daily changes at audit
  time.
- **GPU-specific.** Tuned for `gfx1103` / 780M. Other RDNA3 parts may build but
  are not the target.
- **Custom format.** Quality is gated by the model card’s KL/argmax/PPL
  checks, not by an independent agentic benchmark.
- **Memory.** ~22.9 GiB resident plus the Engram page cache; use 64 GiB GTT on
  96 GB and 40 GiB on 64 GB. See [amd-uma.md](amd-uma.md).
- **Driver sensitivity.** Use Mesa RADV; ROCm is not required. Long prompts
  may need `amdgpu.lockup_timeout=600000`.
- **Supply chain.** The install script builds from source at a pinned commit;
  it does not download a prebuilt binary. The model is Apache‑2.0.

---

## 5. Update policy

To update after reviewing upstream:

```bash
SHIFTER_COMMIT=<full-sha> ./scripts/install-shifter.sh --force
```

Then re-run the microbenchmarks and a short health check before switching any
agent to it:

```bash
~/.local/share/free-pi-llm/src/shifter-780m/build/bench_attn
~/.local/share/free-pi-llm/src/shifter-780m/build/bench_fa
~/.local/share/free-pi-llm/src/shifter-780m/build/bench_gemm_vk
~/.local/share/free-pi-llm/src/shifter-780m/build/bench_moe_vk
```

Rollback is simple: stop the Shifter server and keep using llama.cpp on 8080.
The Shifter files live under `~/.local/share/free-pi-llm/` and do not modify
the llama.cpp install.

---

## 6. Sources

- <https://github.com/busterwood/shifter-780m>
- <https://github.com/busterwood/shifter-780m/blob/master/PERFORMANCE.md>
- <https://github.com/busterwood/shifter-780m/issues>
- <https://huggingface.co/chrisjaustin/Qwen4-35B-A3B-SHI4-GGUF>
- <https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF>
- Shifter quantization paper: <https://arxiv.org/abs/2611.33080>
