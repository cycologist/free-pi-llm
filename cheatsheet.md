# free-pi-llm cheat sheet

## Paths

```text
Repo:              ~/python/free_pi_llm
Runtime data:      ~/.local/share/free-pi-llm
Model files:       ~/.local/share/free-pi-llm/models/Qwen4-35B-A3B-GGUF
Server log:        ~/.local/share/free-pi-llm/server-active.log
Pi model config:   ~/.pi/agent/models.json
Pi settings:       ~/.pi/agent/settings.json (contextPaging lives here)
Pi sessions:       ~/.pi/agent/sessions (shared by pi and pi-rust)
Context paging:    ~/.pi/agent/npm/node_modules/@rochecompaan/pi-context-paging (0.4.0)
Rust agent:        ~/.local/share/free-pi-llm/pi-rust/bin/pi (yannelli/pi-rust release)
Rust agent cmd:    ~/.local/bin/pi-rust -> ~/.local/share/free-pi-llm/pi-rust/bin/pi
```

## NVIDIA CUDA multi-GPU setup

```bash
cd ~/python/free-pi-llm

# Install/refresh for NVIDIA (UD-Q8_K_XL backbone on GPU, Q8 Engram in host RAM, pi + pi-rust)
./scripts/install.sh --profile nvidia --with-pi-rust --yes

# Uncensored alternative: HauhauCS Balanced Q6_K_P (full Q8_0 Engram + MTP, 51.8 GB)
./scripts/install.sh --profile hauhau_q6 --with-pi-rust --yes

# Inspect CUDA devices, selected split, and active provider
./scripts/runtime.sh status
llama-server --list-devices
```

The `nvidia` profile defaults to 128K context and auto-selects all CUDA GPUs
(for example `LLAMA_DEVICE="CUDA0,CUDA1"` with tensor split `1,2`). Override
explicitly with `./scripts/runtime.sh select llamacpp --device CUDA0,CUDA1
--tensor-split 1,2`, or use one GPU: `--device CUDA1`. Both `pi` and `pi-rust`
share `~/.pi/agent/models.json` (`llamacpp` provider) and context-paging 0.4.0.

## Start and stop the local Qwen4 server

```bash
cd ~/python/free_pi_llm

./scripts/runtime.sh start
./scripts/runtime.sh status
curl http://127.0.0.1:8080/health
```

Stop it:

```bash
./scripts/runtime.sh stop
```

Watch the log:

```bash
tail -f ~/.local/share/free-pi-llm/server-active.log
```

`runtime.sh start` starts the currently selected runtime. `runtime.sh stop` stops the process listening on port 8080.

## Use the 8 GB eGPU as well

With the RX 7600M eGPU attached, list the Vulkan devices:

```bash
llama-server --list-devices
```

On this Framework setup:

```text
Vulkan0: AMD Radeon 780M Graphics (iGPU)
Vulkan1: AMD Radeon RX 7600M (eGPU)
```

Use both with a layer split:

```bash
cd ~/python/free_pi_llm
./scripts/runtime.sh stop
./scripts/runtime.sh select llamacpp \
  --device Vulkan0,Vulkan1 \
  --tensor-split 6,1
./scripts/runtime.sh start
```

`6,1` gives the eGPU about one seventh of the model layers, roughly 4–5 GB,
and leaves the rest on the 780M/GTT. This is the safe split for a 30 GB Qwen4
model on an 8 GB eGPU.

Adjust the split if needed:

```bash
# Less eGPU memory: 7/8 of layers on the iGPU
./scripts/runtime.sh select llamacpp --device Vulkan0,Vulkan1 --tensor-split 7,1

# More eGPU memory: 5/6 of layers on the iGPU
./scripts/runtime.sh select llamacpp --device Vulkan0,Vulkan1 --tensor-split 5,1
```

Use the iGPU only:

```bash
./scripts/runtime.sh select llamacpp --device Vulkan0
```

Do not select the 8 GB eGPU alone for this model:

```bash
# This will not fit a 30 GB Qwen4 Q6 model.
# ./scripts/runtime.sh select llamacpp --device Vulkan1
```

Check the active devices and split:

```bash
./scripts/runtime.sh status
grep -E 'LLAMA_DEVICE|LLAMA_TENSOR_SPLIT|LLAMA_SPLIT_MODE' \
  ~/.local/share/free-pi-llm/runtime.env
```

Verify both GPUs received layers:

```bash
grep 'assigned to device Vulkan' \
  ~/.local/share/free-pi-llm/server-active.log
```

`mypi` detects the iGPU/eGPU pair automatically and asks whether to use both.
It only offers the eGPU when `lspci` shows it on the PCI bus *and* Vulkan
enumerates it, so a dock that is switched off is never selected:

```text
note: ignoring Vulkan1 from runtime.env: no eGPU on the PCI bus right now.
```

Override the automatic split for one launch:

```bash
FREE_PI_EGPU_SPLIT=7,1 mypi
```

`runtime.sh start` also re-validates the recorded devices and prunes
`runtime.env` if the dock went away:

```bash
./scripts/runtime.sh status   # flags "stale: Vulkan1 not enumerated"
./scripts/runtime.sh start
```

Black desktop when the eGPU is on during boot? See
[docs/egpu-boot.md](docs/egpu-boot.md). Do not put a `KWIN_DRM_DEVICES` value
containing `:` (e.g. a `/dev/dri/by-path/...` name) into `/etc/environment` —
KWin splits on `:` and the SDDM greeter dies, which looks exactly like a black
screen.

Boot **with** the dock powered on (after one-time setup, just boot and log in
normally — the auto-fix service handles the GPU before the login screen):

```bash
sudo ~/python/free_pi_llm/scripts/egpu-deferred.sh install    # once
# ... then: dock on, boot, log in. that's it.
free-pi-egpu status                                          # check state
sudo free-pi-egpu fix                                        # manual, rarely needed
```

## Run regular Pi with local Qwen4

The model is already registered as provider `llamacpp`:

```bash
cd ~/python/free_pi_llm

./scripts/runtime.sh start
pi --provider llamacpp --model qwen4-35b-a3b
```

Or let the launcher start and stop the server automatically:

```bash
./scripts/runtime.sh run
```

## Run pi-rust (Rust port of Pi) with local Qwen4

`pi-rust` is the Rust agent: a 1:1 port of upstream Pi that runs the original
TypeScript extensions on embedded QuickJS, reads the same `~/.pi/agent` setup
(settings, models, packages, sessions), and **fires `context_with_system`**, so
context-paging **0.4.0 works unpatched**.

```bash
./scripts/runtime.sh start
pi-rust --provider llamacpp --model qwen4-35b-a3b
```

One-time install (checksum-verified release, keeps the reference `pi` untouched):

```bash
cd ~/python/free_pi_llm
./scripts/install.sh --agent pi-rust --profile safe64 --no-model --skip-llama
# or add it next to an existing setup:
./scripts/install.sh --agent pi --with-pi-rust --profile safe64 --no-model --skip-llama
```

That installs the release binary at `~/.local/share/free-pi-llm/pi-rust/bin/pi`,
symlinks `~/.local/bin/pi-rust` to it, and installs context-paging 0.4.0 into the
shared Pi setup (skip with `--no-config`). Pin or move a version with
`PI_RUST_VERSION=v0.12.52 ./scripts/install.sh ...`; update later with
`pi-rust update --self`.

Context paging (shared with reference `pi`, no pinning needed):

```bash
pi-rust install "npm:@rochecompaan/pi-context-paging@0.4.0"
pi-rust list                       # shows 0.4.0
```

Budgets in `~/.pi/agent/settings.json`: 48000 for the local server (64 GB profiles
run llama.cpp with 131072 context; 8k output headroom), 120000 for cloud models so
they are not over-trimmed. The paging estimate runs ~2x under Qwen4's real token
count on tool-heavy turns, which is why the 32K default ran out of room.

Let the launcher start and stop the server:

```bash
./scripts/runtime.sh run --agent pi-rust
```

Check what it loads:

```bash
pi-rust --version
pi-rust extensions list
pi-rust doctor
```

Known upstream gaps (not repo bugs): extension fullscreen layout tree
([#320](https://github.com/yannelli/pi-rust/issues/320)), MCP 2026-07-28 extension
hooks ([#370](https://github.com/yannelli/pi-rust/issues/370)). Details:
[docs/agents.md](docs/agents.md#21-pi-rust-yannelli--closest-drop-in-port).

## Interactive launcher: `mypi`

`install.sh` installs the launcher as `mypi` (symlink) into `~/.local/bin`.
To install it manually:

```bash
cd ~/python/free_pi_llm
ln -sfn "$PWD/scripts/mypi.sh" ~/.local/bin/mypi
```

Run:

```bash
mypi
```

The launcher first reports whether the local model server is running.

- If the server is already running, it asks whether to
  1. use the running server,
  2. stop it and start a fresh one, or
  3. stop it and exit without launching an agent.
- Otherwise it starts a fresh server.

When starting a fresh server it lists the installed models: llama.cpp (current
`start-llm.sh` model), plus Shifter SHI4 checkpoints if installed
(`shifter-chris` = chrisjaustin SHI4+SQ6 head, `shifter-swift` = luispabon
Swift). Then it asks which agent to launch: `pi` (reference) or `pi-rust`
(Rust port), and whether to stop the server when the agent exits.

When using an already-healthy server, `mypi` skips Vulkan device probing,
because llama.cpp's `--list-devices` can block while a server already owns
the GPU.

## Context paging commands

Inside a `pi` or `pi-rust` session:

```text
/context-paging status
/context-paging on
/context-paging off
/context-paging stats
/context-paging rotate [tokens]
```

Paging is enabled by default when the extension loads.

If paging ever reports an aborted provider call, run the agent with
`PI_CONTEXT_PAGING_DEBUG=1` to print the JavaScript stack to stderr.

## Model configuration

Both harnesses read:

```text
~/.pi/agent/models.json
```

The local entry is:

```json
{
  "llamacpp": {
    "api": "openai-completions",
    "apiKey": "local",
    "baseUrl": "http://127.0.0.1:8080/v1",
    "models": [
      {
        "id": "qwen4-35b-a3b",
        "name": "Qwen4-35B-A3B (local)",
        "contextWindow": 131072,
        "maxTokens": 8192
      }
    ]
  }
}
```

Check what each harness sees:

```bash
pi --list-models llamacpp
pi-rust --list-models llamacpp
```

## Common problems

### `127.0.0.1 refused to connect`

The server is not running. Start it:

```bash
cd ~/python/free_pi_llm
./scripts/runtime.sh start
curl http://127.0.0.1:8080/health
```

### npm `EACCES` / permission denied

Do not use `sudo npm install -g`. Point npm at a user-writable prefix:

```bash
npm config set prefix "$HOME/.local"
mkdir -p "$HOME/.local/bin"
```

Then retry.

### Context paging is not active in `pi-rust`

Check that the package is installed and enabled:

```bash
pi-rust list
pi-rust extensions list
pi-rust install "npm:@rochecompaan/pi-context-paging@0.4.0"
```

Also confirm `"contextPaging": { "enabled": true, ... }` is in
`~/.pi/agent/settings.json` — both `pi` and `pi-rust` read that file.

### "Unrecognised setting: contextPaging" instead of an error

Older builds warn about unknown settings; the current setup uses reference `pi` or
`pi-rust`, both of which accept `contextPaging` with 0.4.0. Update the binary with
`pi-rust update --self` or `./scripts/install.sh --agent pi --with-pi-rust`.
