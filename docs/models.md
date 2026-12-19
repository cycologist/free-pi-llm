# Model files: where they live and why they are not re-downloaded

The installer downloads Qwen4‑35B‑A3B **once** into a persistent local
directory. Starting llama.cpp, Shifter, Pi, OMP, or OpenCode never downloads a
model. Restarting the machine, the agent, or the server only opens the existing
files.

## Default locations

Everything is under `FREE_PI_DATA`, which defaults to:

```text
~/.local/share/free-pi-llm
```

The model store is:

```text
~/.local/share/free-pi-llm/models
```

### llama.cpp / GGUF

```text
~/.local/share/free-pi-llm/models/Qwen4-35B-A3B-GGUF/
├── UD-Q6_K_XL/                         # profile safe64 (default on 64 GB+)
│   ├── Qwen4-35B-A3B-UD-Q6_K_XL-00001-of-00002.gguf
│   ├── Qwen4-35B-A3B-UD-Q6_K_XL-00002-of-00002.gguf   # Q8 Engram shard
│   └── mmproj-BF16.gguf
├── UD-IQ4_XS/                          # profile safe32 (32 GB)
├── UD-Q4_K_XL/                         # profile balanced32
├── UD-Q8_K_XL/                         # profiles max64 and nvidia
├── engram/                             # external Engram (only with --engram)
│   └── Qwen4-35B-A3B-engram-Q8_0.gguf_file
├── Qwen4-35B-A3B-GSQ-RCO-GGUF/         # profile amd32/gsq (32 GB 780M)
└── Qwen4-35B-A3B-Uncensored-HauhauCS-Balanced/   # profile hauhau_q6
    ├── Qwen4-35B-A3B-Uncensored-HauhauCS-Balanced-Q6_K_P.gguf  # 51.77 GB, includes Q8_0 Engram + MTP
    └── mmproj-Qwen4-35B-A3B-Uncensored-HauhauCS-Balanced-f16.gguf
```

## Shared model store (multi-user hosts)

The installer can place the model in a neutral directory readable by every
user, so a 51.8–62.3 GB download is only done once per machine.

```bash
# Recommended shared location; created with sudo (mode 2775) if missing
./scripts/install.sh --profile hauhau_q6 --shared-models --with-pi-rust --yes

# Or choose another store
FREE_PI_SHARED_MODEL_DIR=/srv/free-pi-llm/models \
  ./scripts/install.sh --profile hauhau_q6 --shared-models --with-pi-rust --yes
```

`--shared-models` defaults to `/opt/free-pi-llm/models`. The directory is
created as `2775` owned by the invoking user, and downloaded files are made
world-readable (`a+rX`), so other users can run the model without write
access. For multiple users who each need to download new models, use a shared
group:

```bash
sudo groupadd -f free-pi-llm
sudo usermod -aG free-pi-llm "$USER"          # log out/in or use newgrp
sudo install -d -m 2775 -o "$USER" -g free-pi-llm /opt/free-pi-llm/models
sudo chgrp -R free-pi-llm /opt/free-pi-llm/models
sudo chmod -R g+w /opt/free-pi-llm/models
```

Other users only need to run the installer normally:

```bash
cd ~/free-pi-llm
./scripts/install.sh --profile hauhau_q6 --with-pi-rust --yes
```

The installer scans existing model stores **before downloading** and, if it
finds a complete matching model, skips the Hugging Face download entirely. It
still writes that user's own `env.sh`, start script, runtime config, and Pi
`models.json`, all pointing at the shared GGUF. Expected output:

```text
Found existing model: /opt/free-pi-llm/models/Qwen4-35B-A3B-Uncensored-HauhauCS-Balanced/...
Using model directory: ...
Model already present; skipping download: ...
```

Discovery order:

1. `--model-dir DIR` (default `~/.local/share/free-pi-llm/models`)
2. `--search-dir DIR` roots (repeatable or colon-separated)
3. `FREE_PI_MODEL_SEARCH_DIRS` (colon-separated roots)
4. `~/.local/share/free-pi-llm/models`
5. `/opt/free-pi-llm/models`, `/usr/local/share/free-pi-llm/models`,
   `/var/cache/free-pi-llm/models`, `/srv/free-pi-llm/models`

Use `--no-discover` to only look in `--model-dir`. Each root uses the same
layout as the default store (`<root>/<model-subdir>/...gguf`).

To move an already downloaded personal model into the shared store without
downloading it again:

```bash
sudo mkdir -p /opt/free-pi-llm/models
sudo cp -a ~/.local/share/free-pi-llm/models/. /opt/free-pi-llm/models/
sudo chmod -R a+rX /opt/free-pi-llm/models
./scripts/install.sh --profile hauhau_q6 --shared-models --no-discover \
  --with-pi-rust --yes
```

This shares the model files. If you also want to avoid each user rebuilding
llama.cpp, install a CUDA/Qwen4-capable `llama-server` on PATH
(`/usr/local/bin/llama-server`) once; the installer reuses it automatically.

When you use `--engram q8` (or `q5`, `iq4`, `bf16`), the Engram is a separate
file under `engram/`, and the bundled `*-00002-of-00002.gguf` shard is not
downloaded. `FREE_PI_MODEL` points at the main shard; `FREE_PI_PLE` points at
the external Engram. The installer recognises that combination as complete on
later runs, so it does not re-download.

The exact main file is exported as `FREE_PI_MODEL` in
`~/.local/share/free-pi-llm/env.sh`.

### Shifter‑780M / SHI4

```text
~/.local/share/free-pi-llm/models/qwen4-shifter/
├── Qwen4-35B-A3B-SHI4.gguf
├── engram/
│   └── Qwen4-35B-A3B-engram-Q8_0.gguf_file
└── mmproj-F16.gguf
```

Shifter uses a custom SHI4 file. `llama-server` cannot load it, and the Shifter
engine cannot load the Unsloth GGUF. Keeping both paths therefore means keeping
two model sets on disk. The llama.cpp set is the fallback and works on iGPU or
eGPU; Shifter is the 780M‑specific fast path.

## Recommended download size

`--profile auto` chooses `nvidia` when an NVIDIA GPU with at least 48 GB total
VRAM is detected; otherwise:

| RAM | Profile | File set | Resident | Download |
|---|---|---|---:|---:|
| 32 GB AMD 7040 | `amd32` | GSQ‑RCO IQ3_XXS + Q8 Engram | ≈15.5 GB | 37.3 GB |
| 32 GB other / Mac | `safe32` | Unsloth UD‑IQ4_XS | 20.5 GB | 32.0 GB |
| 64 GB+ | `safe64` | Unsloth **UD‑Q6_K_XL** + Q8 Engram | 30.5 GB | 52.2 GB |
| 64 GB+, optional max | `max64` | Unsloth UD‑Q8_K_XL | 40.5 GB | 62.3 GB |
| NVIDIA CUDA, ≥48 GB total VRAM | `nvidia` | Unsloth **UD‑Q8_K_XL** (backbone on GPU, Q8 Engram in host RAM) | 62.3 GB total | 62.3 GB |
| NVIDIA ≥36 GB VRAM / 64 GB RAM, uncensored | `hauhau_q6` | HauhauCS **Balanced Q6_K_P** (single GGUF, full Q8_0 Engram) | 30.0 GB backbone + 21.8 GB Engram | 51.8 GB |
| 96 GB Framework, Shifter | `--with-shifter` | SHI4 + Q8 Engram + mmproj | ≈22.9 GB | ≈44 GB |

**Why Q6 and not Q8 by default on 96 GB?** Q6_K_XL is the quality/speed balance:
KLD 0.0247 versus 0.0171 for Q8, but roughly 10 GB less resident weight and much
more headroom for 128K context, page cache, and desktop apps. On a 780M the
decode rate is memory-bandwidth-bound, so Q6 is the practical default. Use
`--profile max64` if you want the lowest published KLD and accept the extra
memory and download.

Shifter is selected for the integrated 780M. Attach an eGPU and the auto rule
switches to llama.cpp Vulkan, which uses the same GGUF files listed above.
Nothing needs to be downloaded again.

### Higher-accuracy Engram combinations

The installer can replace the bundled IQ4_NL/Q5_1 Engram without changing the
resident RAM, because the table stays on SSD:

```bash
# 32 GB, safe resident set: UD-IQ4_XS + Q8_0
./scripts/install.sh --profile safe32 --engram q8
#   20.5 GB resident, 42.2 GB download, estimated KLD ~0.050

# 32 GB, quality-first if 24.7 GB resident fits: UD-Q4_K_XL + Q8_0
./scripts/install.sh --profile balanced32 --engram q8
#   24.7 GB resident, 46.4 GB download, KLD 0.0352

# 64 GB Q5 comparison: UD-Q5_K_XL + Q8_0
./scripts/install.sh --profile q5_64 --engram q8
#   27.8 GB resident, 49.6 GB download, estimated KLD ~0.026-0.027
#   Q6+Q8 is only +2.7 GB and has lower measured KLD; use this only to compare.

# 64 GB default already ships Q8_0 (no flag needed)
./scripts/install.sh --profile safe64
#   30.5 GB resident, 52.2 GB download, KLD 0.0247

# AMD 7040 default already ships Q8_0 (no flag needed)
./scripts/install.sh --profile amd32
#   15.5 GB resident, 37.3 GB download
```

Use `q8` as the highest useful precision. `--engram bf16` adds 19.2 GB over
Q8_0 with no measured KLD gain and is not recommended. `--engram q5` is
available for a middle ground. On a 32 GB machine, upgrading the Engram only
pays at Q4 or above; below Q4, spend the bytes on the backbone. See
[quantizations.md](quantizations.md#41-lower-bit-layers--a-higher-accuracy-engram-does-it-pay)
for the full combination table.

## HauhauCS Balanced uncensored (Q6_K_P)

`--profile hauhau_q6` selects
[HauhauCS/Qwen4-35B-A3B-Uncensored-HauhauCS-Balanced](https://huggingface.co/HauhauCS/Qwen4-35B-A3B-Uncensored-HauhauCS-Balanced),
the Balanced uncensored fine-tune with HauhauCS's `K_P` ("Perfect")
quantization. Upstream publishes `Q6_K_P` (6.69 BPW, 51.77 GB), not a plain
`Q6_K`. The single GGUF contains the native MTP head and the **full Q8_0
n-gram/Engram table (21.76 GB)**; the vision projector is a separate 899 MB F16
file. Aliases: `hauhau`, `hauhau_balanced`, `hauhau_q6_k_p`, `uncensored`.

```bash
./scripts/install.sh --profile hauhau_q6 --with-pi-rust --yes
```

On NVIDIA with >=36 GB total VRAM, the ~30 GB backbone is offloaded to CUDA
GPUs and the Q8 Engram stays resident in host RAM (`--lazy-mode off`). On a
64 GB machine without NVIDIA, the backbone loads resident and the Engram is
mapped on demand from SSD. Unsloth and HauhauCS files live in separate model
directories, so switching between them never re-downloads the GGUF:

```bash
./scripts/install.sh --profile hauhau_q6 --with-pi-rust --yes   # switch to HauhauCS
./scripts/install.sh --profile nvidia --with-pi-rust --no-model --yes  # back to Unsloth
```

## Verify what is on disk

```bash
./scripts/models.sh status
./scripts/models.sh verify
./scripts/models.sh path
```

`status` prints every expected file with its size. `verify` exits non-zero if a
required file is missing. Neither command downloads anything.

## Re-running the installer

Both installers check for a complete model first:

```bash
./scripts/install.sh --profile safe64
./scripts/install-shifter.sh
```

If the main file (and split shard, where applicable) already exists, the
installer prints `Model already present; skipping download` and continues with
tooling/configuration. If a download was interrupted, re-run the same command;
Hugging Face resumes/repairs the missing files instead of starting over.

To use a different disk:

```bash
./scripts/install.sh --model-dir /mnt/models/free-pi --profile safe64
```

Then the generated `env.sh` points at that directory and `models.sh` follows it.

## What not to delete

- Do not delete `~/.local/share/free-pi-llm/models` unless you intend to
  re-download.
- Do not point `FREE_PI_MODEL` at a temporary directory.
- The Hugging Face cache (`~/.cache/huggingface`) is only an intermediate copy;
  the runnable files are the ones in the model store above.
