# free-pi-llm cheat sheet

## Paths

```text
Repo:              ~/python/free_pi_llm
Runtime data:      ~/.local/share/free-pi-llm
Model files:       ~/.local/share/free-pi-llm/models/Qwen4-35B-A3B-GGUF
Server log:        ~/.local/share/free-pi-llm/server-active.log
Pi model config:   ~/.pi/agent/models.json
Pi settings:       ~/.pi/agent/settings.json (contextPaging lives here)
Rust Pi:           ~/.local/share/free-pi-llm/rust-pi/bin/pi-rust (main build; 0.9.0 kept as pi-rust-0.9.0)
Context paging:    ~/.local/lib/node_modules/@rochecompaan/pi-context-paging (npm package)
```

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

## Run Rust Pi with local Qwen4

Rust Pi loads the installed context-paging package automatically (no `-e`, no patched copy):

```bash
./scripts/runtime.sh start
rust-pi --provider llamacpp --model qwen4-35b-a3b
```

One-time setup, already done on this machine — **pin the version**:

```bash
rust-pi install "npm:@rochecompaan/pi-context-paging@0.3.12"
# then in ~/.pi/agent/settings.json:
#   "contextPaging": { "enabled": true, "tokenBudget": 120000,
#                      "modelOverrides": { "llamacpp/qwen4-35b-a3b": { "tokenBudget": 24000 } } }
```

Why pinned: 0.3.12 is the last release that runs on rust-pi unpatched. **0.4.0 needs
`getCurrentSystemMessage`/`calculateContextTokens` from `pi-ai` and the new
`context_with_system` hook, which rust-pi does not fire** — it loads but loses the
reply-limit alignment. Do not `rust-pi update` it until that hook exists upstream.

Budgets: 24000 for the local server's 32k window (8k output headroom); 120000 for
cloud models so they are not over-trimmed.

Rust Pi prints one cosmetic `Unrecognised setting: contextPaging` warning at startup;
silence it (plus the fsqlite WAL noise) with:

```bash
RUST_LOG=warn,pi::settings=error,fsqlite_core=error \
  rust-pi --provider llamacpp --model qwen4-35b-a3b
```

Let the launcher start and stop the server:

```bash
./scripts/runtime.sh run --agent rust-pi
```

Check what Rust Pi loads:

```bash
rust-pi list                      # installed packages
rust-pi --version                 # 0.9.0 (8cae1defb...) = main build
```

## Interactive launcher: `mypi`

Install once:

```bash
cd ~/python/free_pi_llm
ln -sfn "$PWD/scripts/mypi.sh" ~/.local/bin/mypi
```

Run:

```bash
mypi
```

It asks:

1. Whether to start the local model server.
2. Whether to start regular `pi` or `rust-pi`.
3. Whether to stop the server when the agent exits.

If the server is already healthy, `mypi` uses it and does not start a second one.
It also skips Vulkan device probing in that case, because llama.cpp's
`--list-devices` can block while a server already owns the GPU.

## Context paging commands

Inside a Pi or Rust Pi session:

```text
/context-paging status
/context-paging on
/context-paging off
/context-paging stats
/context-paging rotate [tokens]
```

Paging is enabled by default when the extension loads.

Rust Pi 0.9.0 exposes `pi.getActiveTools()` but not `pi.getAllTools()`. The local
compatibility-patched extension skips resident tool-schema accounting when an API is
missing instead of aborting the provider call. If paging still reports an abort, run
Rust Pi with `PI_CONTEXT_PAGING_DEBUG=1` to print the JavaScript stack to stderr.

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
        "contextWindow": 32768,
        "maxTokens": 8192
      }
    ]
  }
}
```

Check what each harness sees:

```bash
pi --list-models llamacpp
rust-pi --list-models llamacpp
```

## Common problems

### `127.0.0.1 refused to connect`

The server is not running. Start it:

```bash
cd ~/python/free_pi_llm
./scripts/runtime.sh start
curl http://127.0.0.1:8080/health
```

### `session_start is not a function`

That was rust-pi 0.9.0. The installed binary is now the `main` build (8cae1defb), which
provides every API context-paging uses. Verify and reinstall the package if needed:

```bash
rust-pi --version                  # expect 0.9.0 (8cae1defb...)
rust-pi install npm:@rochecompaan/pi-context-paging
rust-pi list
```

### npm `EACCES` / permission denied

Do not use `sudo npm install -g`. Point npm at a user-writable prefix:

```bash
npm config set prefix "$HOME/.local"
mkdir -p "$HOME/.local/bin"
```

Then retry.

### Context paging reads nothing from `~/.pi/agent/settings.json`

rust-pi only serves the `contextPaging` section to the package installed under the
namespace `@rochecompaan/pi-context-paging`. Loading it with `-e /path/to/index.ts` is
denied (`EACCES: host read denied: path outside extension root`). Install the package:

```bash
rust-pi install "npm:@rochecompaan/pi-context-paging@0.3.12"
```

### `Package lock/provenance verification failed [provenance_mismatch]`

The npm package directory was updated (for example to 0.4.0) while the lock still pins
0.3.12, so rust-pi refuses to load it. Re-establish the pin:

```bash
rust-pi remove npm:@rochecompaan/pi-context-paging
rust-pi install "npm:@rochecompaan/pi-context-paging@0.3.12"
rust-pi list                      # installed + lock agree
```

Do not use plain `rust-pi update npm:@rochecompaan/pi-context-paging`: that moves to
0.4.0, which needs APIs and a `context_with_system` hook rust-pi does not provide yet.

### `Could not find export 'getCurrentSystemMessage' in module '@mariozechner/pi-ai'`

You are on 0.4.0. Re-pin 0.3.12 with the two commands above.
