# free-pi-llm cheat sheet

## Paths

```text
Repo:              ~/python/free_pi_llm
Runtime data:      ~/.local/share/free-pi-llm
Model files:       ~/.local/share/free-pi-llm/models/Qwen4-35B-A3B-GGUF
Server log:        ~/.local/share/free-pi-llm/server-active.log
Pi model config:   ~/.pi/agent/models.json
Rust Pi extension: ~/.local/share/free-pi-llm/rust-pi-extensions/pi-context-paging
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

Plain Rust Pi:

```bash
./scripts/runtime.sh start
rust-pi --provider llamacpp --model qwen4-35b-a3b
```

With the local compatibility-patched context-paging extension:

```bash
./scripts/runtime.sh start

rust-pi --no-extensions \
  -e ~/.local/share/free-pi-llm/rust-pi-extensions/pi-context-paging/src/index.ts \
  --provider llamacpp --model qwen4-35b-a3b
```

Installed shortcut:

```bash
rust-pi-paging --provider llamacpp --model qwen4-35b-a3b
```

Let the launcher start and stop the server:

```bash
./scripts/runtime.sh run --agent rust-pi -- \
  --no-extensions \
  -e ~/.local/share/free-pi-llm/rust-pi-extensions/pi-context-paging/src/index.ts
```

`rust-pi` needs the local extension because its compatibility shim does not provide the
`sessionEntryToContextMessages` export used by the npm version of the extension.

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

Use the local patched Rust Pi extension shown above, not the npm package:

```bash
rust-pi --no-extensions \
  -e ~/.local/share/free-pi-llm/rust-pi-extensions/pi-context-paging/src/index.ts \
  --provider llamacpp --model qwen4-35b-a3b
```

### npm `EACCES` / permission denied

Do not use `sudo npm install -g`. Point npm at a user-writable prefix:

```bash
npm config set prefix "$HOME/.local"
mkdir -p "$HOME/.local/bin"
```

Then retry.

### Rust Pi extension is not using the local copy

Check that the file exists:

```bash
ls ~/.local/share/free-pi-llm/rust-pi-extensions/pi-context-paging/src/index.ts
```

If it is missing, reinstall or rebuild the local extension copy.
