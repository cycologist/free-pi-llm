# Switching runtimes: Shifter (iGPU) vs llama.cpp Vulkan (iGPU/eGPU)

The repo installs **two servers** that expose the same OpenAI-compatible API:

| Runtime | Hardware | Port | Provider id | Model id |
|---|---|---:|---|---|
| **Shifter‑780M** | Radeon 780M iGPU only | 8081 | `shifter` | `qwen4-35b-a3b-shifter` |
| **llama.cpp Vulkan/CUDA** | 780M iGPU, eGPU, or NVIDIA CUDA GPUs | 8080 | `llamacpp` | `qwen4-35b-a3b` |

`scripts/runtime.sh` chooses one, writes it to
`~/.local/share/free-pi-llm/runtime.env`, and creates
`~/.local/share/free-pi-llm/start-active.sh`. Both providers remain in
`models.json`; switching does not remove the other one.

## Commands

```bash
# What is installed, selected, and healthy?
./scripts/runtime.sh status

# Auto: eGPU -> llama.cpp; integrated only -> Shifter when installed
./scripts/runtime.sh select auto

# Force the 780M Shifter path
./scripts/runtime.sh select shifter

# Force llama.cpp Vulkan (also works on the iGPU)
./scripts/runtime.sh select llamacpp

# NVIDIA CUDA: auto-selects all visible GPUs, e.g. CUDA0,CUDA1
./scripts/runtime.sh select auto

# Force llama.cpp onto specific NVIDIA GPUs
./scripts/runtime.sh select llamacpp --device CUDA0,CUDA1
./scripts/runtime.sh select llamacpp --device CUDA1

# Force llama.cpp onto a specific Vulkan device
./scripts/runtime.sh select llamacpp --device Vulkan0

# Use the iGPU and an 8 GB eGPU together (layer split 6:1)
./scripts/runtime.sh select llamacpp --device Vulkan0,Vulkan1 --tensor-split 6,1

# Change the split: 7,1 gives the eGPU less; 5,1 gives it more
./scripts/runtime.sh select llamacpp --device Vulkan0,Vulkan1 --tensor-split 7,1

# Start the selected server in the background and wait for /health
./scripts/runtime.sh start

# Run regular Pi against the selected server; starts it if needed, stops it
./scripts/runtime.sh run

# Run the Rust port instead
./scripts/runtime.sh run --agent pi-rust

# Leave a server started by `run` running
./scripts/runtime.sh run --keep

# Stop whatever is listening on the selected port
./scripts/runtime.sh stop
```

`run` uses regular `pi` by default. `--agent pi-rust` selects the Rust port;
`omp`, `opencode_rust`, and `opencode` are also supported. Extra arguments
after `--` go to the agent.

## Auto rule and eGPU hot-plug

`select auto` stores `auto` in `runtime` and resolves it whenever `start` or
`run` is used:

1. If the installed `llama-server --list-devices` enumerates NVIDIA `CUDA*`
   devices, select `llamacpp` and pass all of them (for example
   `LLAMA_DEVICE="CUDA0,CUDA1"`). The tensor split is derived from the memory
   reported by `--list-devices`, so a 24 GB + 48 GB pair becomes `1,2`.
2. Else if `lspci` shows more than the 780M (a Thunderbolt/USB4 eGPU), select
   `llamacpp`.
3. Otherwise, if `start-shifter.sh` exists, select `shifter`.
4. Otherwise select `llamacpp`.

An eGPU with enough VRAM can still be selected alone; similarly on NVIDIA:
`./scripts/runtime.sh select llamacpp --device CUDA1`. Auto CUDA selection skips GPUs whose free memory is less than half that of
the freest GPU, and sizes the tensor split from free (not total) VRAM, so
other jobs on a shared workstation do not cause CUDA0 OOM. The nvidia profile
uses `--lazy-mode off` so the Q8 Engram table is resident in host RAM/page
cache while the Q8 backbone is offloaded to the CUDA GPUs (llama.cpp keeps the
input-layer/PLE tensor on the host); set `LLAMA_LAZY_MODE=on` to read Engram
rows from disk on demand. The nvidia profile defaults to 128K context.

Vulkan device indices are read from `vulkaninfo --summary`. When both the 780M
and an eGPU are present, `select auto` writes both devices, for example:

```bash
LLAMA_DEVICE="Vulkan0,Vulkan1"
LLAMA_TENSOR_SPLIT="6,1"
LLAMA_SPLIT_MODE="layer"
```

The split is derived from the memory reported by
`llama-server --list-devices`: an 8 GB eGPU gets roughly one seventh of the
layers, while the 780M keeps the rest in GTT. This is useful for a 30 GB Qwen4
model, which does not fit in 8 GB alone.

An eGPU with enough VRAM can still be selected alone:

```bash
./scripts/runtime.sh select llamacpp --device Vulkan1
```

An 8 GB eGPU cannot hold the 30 GB Qwen4 model by itself; use the hybrid split.

If you attach or detach the eGPU, stop the server, re-run
`./scripts/runtime.sh select auto`, then start it again. The model files are
unchanged and are not downloaded again.

## Live device validation (powered-off eGPU)

`runtime.env` records the Vulkan indices from the last selection. A powered-off
or detached dock disappears from the PCI bus and from Vulkan, so those recorded
indices become stale. `runtime.sh` therefore re-checks the live list before
every `start`:

- `llama-server --list-devices` (bounded by an 8 s timeout) defines which
  `VulkanN` indices exist right now;
- indices that are not enumerated are dropped with a warning, and
  `runtime.env` is rewritten;
- a tensor split is dropped when only one device remains, because a split with
  two numbers is invalid for a single device;
- an explicit `--device` choice is kept in `runtime.env`
  (`FREE_PI_LLAMA_DEVICE_EXPLICIT=1`) but is still pruned to devices that
  actually exist.

`runtime.sh status` marks recorded devices that are no longer enumerated:

```text
device:     Vulkan0,Vulkan1 (stale: Vulkan1 not enumerated)
```

The interactive `mypi` launcher goes further and cross-checks `lspci`: a
non-780M display device must be on the PCI bus before a Vulkan index is treated
as an eGPU. With the dock switched off it prints
`note: ignoring Vulkan1 from runtime.env: no eGPU on the PCI bus right now.`
and uses the iGPU only. If the eGPU is on the bus but not exposed to Vulkan
(BAR/driver problem) it says so and also falls back to the iGPU.

Why an eGPU attached at boot can keep KDE dark, and why a `KWIN_DRM_DEVICES`
path with `:` in it produces a black screen on every boot:
[egpu-boot.md](egpu-boot.md).

To ignore eGPU detection on a machine where it is unreliable:

```bash
FREE_PI_IGNORE_EGPU=1 ./scripts/runtime.sh select auto
```

If `vulkaninfo` is unavailable or the index is wrong, override it:

```bash
FREE_PI_LLAMA_DEVICE=Vulkan1 ./scripts/runtime.sh select auto
# or persist the chosen device:
./scripts/runtime.sh select llamacpp --device Vulkan1
```

To deliberately use the iGPU while an eGPU is attached:

```bash
./scripts/runtime.sh select llamacpp --device Vulkan0
```

`runtime.sh status` shows the selected devices and split. The interactive
`mypi` launcher detects an iGPU/eGPU pair and asks whether to use both.

## Manual equivalent

```bash
source ~/.local/share/free-pi-llm/runtime.env
~/.local/share/free-pi-llm/start-active.sh &
curl http://127.0.0.1:$FREE_PI_PORT/health
pi      --provider "$FREE_PI_PROVIDER" --model "$FREE_PI_MODEL_ID"  # reference
pi-rust --provider "$FREE_PI_PROVIDER" --model "$FREE_PI_MODEL_ID"  # Rust port
```

`start-shifter.sh`, `start-llm.sh`, and `start-active.sh` only load files that
are already in `~/.local/share/free-pi-llm/models/`. They never download.

## Failure behaviour

- `select shifter` fails if Shifter is not installed.
- `select llamacpp` fails if `start-llm.sh` is missing.
- If Shifter cannot allocate the 780M or the driver fails, fall back:
  `./scripts/runtime.sh select llamacpp`.
- `stop` refuses to kill an unrecognized process on the port unless `--force`
  is given.
- If `127.0.0.1:8080` refuses connections, the server exited. Check
  `~/.local/share/free-pi-llm/server-active.log`. A common cause is a distro
  `llama-server` that is too old for Qwen4:
  `unknown pre-tokenizer type: 'qwen4'`. The installer now detects this and
  builds current llama.cpp from source; on Arch install `vulkan-headers` first.
