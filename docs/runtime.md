# Switching runtimes: Shifter (iGPU) vs llama.cpp Vulkan (iGPU/eGPU)

The repo installs **two servers** that expose the same OpenAI-compatible API:

| Runtime | Hardware | Port | Provider id | Model id |
|---|---|---:|---|---|
| **Shifter‑780M** | Radeon 780M iGPU only | 8081 | `shifter` | `qwen4-35b-a3b-shifter` |
| **llama.cpp Vulkan** | 780M iGPU **or** eGPU | 8080 | `llamacpp` | `qwen4-35b-a3b` |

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

# Force llama.cpp onto a specific Vulkan device
./scripts/runtime.sh select llamacpp --device Vulkan0

# Start the selected server in the background and wait for /health
./scripts/runtime.sh start

# Run regular Pi against the selected server; starts it if needed, stops it
./scripts/runtime.sh run

# Run the Rust Pi instead
./scripts/runtime.sh run --agent rust-pi

# Leave a server started by `run` running
./scripts/runtime.sh run --keep

# Stop whatever is listening on the selected port
./scripts/runtime.sh stop
```

`run` uses regular `pi` by default. `--agent rust-pi` selects the Rust port;
`omp`, `opencode_rust`, and `opencode` are also supported. Extra arguments
after `--` go to the agent.

## Auto rule and eGPU hot-plug

`select auto` stores `auto` in `runtime` and resolves it whenever `start` or
`run` is used:

1. If `lspci` shows more than the 780M (a Thunderbolt/USB4 eGPU), select
   `llamacpp`.
2. Otherwise, if `start-shifter.sh` exists, select `shifter`.
3. Otherwise select `llamacpp`.

Vulkan device indices are read from `vulkaninfo --summary`. The eGPU is written
as `LLAMA_DEVICE=Vulkan1` (or whichever index it has), so llama.cpp does not
split layers across the iGPU and eGPU.

If you attach or detach the eGPU, just start/run again, or re-run
`./scripts/runtime.sh select auto`. The model files are unchanged and are not
downloaded again.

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

## Manual equivalent

```bash
source ~/.local/share/free-pi-llm/runtime.env
~/.local/share/free-pi-llm/start-active.sh &
curl http://127.0.0.1:$FREE_PI_PORT/health
pi      --provider "$FREE_PI_PROVIDER" --model "$FREE_PI_MODEL_ID"  # reference
rust-pi --provider "$FREE_PI_PROVIDER" --model "$FREE_PI_MODEL_ID"  # Rust port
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
