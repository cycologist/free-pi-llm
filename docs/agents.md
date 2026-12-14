# Agent compatibility: Pi and OpenCode clones

**Snapshot: 2026‑12‑11.** This page compares free coding agents that claim to run **original Pi extensions** or **original OpenCode plugins**. It is deliberately stricter than “it has a plugin system”: a custom plugin API does not count.

---

## 1. What “runs the original extension” means

### Pi

A Pi extension is a TypeScript/JavaScript module with a default factory:

```ts
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function (pi: ExtensionAPI) {
  pi.registerTool(/* ... */);
  pi.registerCommand(/* ... */);
  pi.on("tool_call", /* ... */);
}
```

The compatibility surface includes:

- **ABI:** the `ExtensionAPI` object (`registerTool`, `registerCommand`, `on`, `registerProvider`, `registerFlag`, UI APIs, session/message injection).
- **Imports:** `@earendil-works/pi-coding-agent`, `@earendil-works/pi-tui`, and transitive npm dependencies.
- **Discovery:** `.pi/extensions`, package.json `pi.extensions`, settings `extensions`, `-e/--extension`.
- **Lifecycle:** load order, event order, tool interception (`tool_call` / `tool_result`), reload, and teardown.
- **UI:** custom renderers, dialogs, key hints, themes, transcript presenters.

An agent can be “Pi-shaped” and still fail an original extension because of UI imports, native Node addons, or private internal imports.

### OpenCode

OpenCode V2 plugins use `@opencode/plugin` (Promise API) or `@opencode/plugin/effect` (Effect API). V1 plugins are still supported. The host owns the `effect` runtime; plugins must not bundle a second copy.

The compatibility surface includes:

- **ABI:** plugin exports and hook signatures, tool/command/agent registration, config presets, auth hooks.
- **Imports:** `@opencode/plugin`, `@opencode/plugin/effect`, `@opencode/plugin/rpc`, host `effect`.
- **Discovery:** `.opencode/plugin`, `opencode.json/jsonc` plugin entries, package manifests.
- **Lifecycle:** server/TUI plugin loading, crash containment, hot reload where supported.
- **Protocol:** the agent must expose the same server/OpenAPI surface if the plugin talks to it.

A Rust rewrite with a “TypeScript plugin bridge” is not automatically V2-compatible. The bridge must implement the same module contract and host imports.

---

## 2. Pi-family matrix

| Agent | Lang / runtime | License | Stars* | Original Pi extensions | Discovery | TUI/UI extensions | Evidence | Score |
|---|---|---|---:|---|---|---|---|---:|
| **`pi`** (reference) | TS / Bun | MIT | 126.7k | **Yes**, by definition | `.pi/extensions`, `pi.extensions` | Full | Reference | **100** |
| **`pi_agent_rust`** | Rust + QuickJS | MIT + Rider | 2.1k | **Mostly** (205/223 corpus; 208/208 must-pass) | PiJS + `extension.json` | Hostcall-mapped; partial | Published corpus + tiers | **87** |
| **`pi-rust`** (yannelli) | Rust + QuickJS | MIT | 60 | **Yes**, 1:1 port; Node builtins on QuickJS | Same paths as `pi` | Upstream TUI ported; extension layout tree gap | Daily parity harness + hook-level test | **88** |
| **`oh-my-pi` (`omp`)** | TS / Bun | MIT | 41.0k | **Mostly** (legacy import shims) | `.omp/extensions`, `pi.extensions` | Upstream `pi-tui` imports fail | Code/docs; no corpus | **78** |
| **`PI-Desktop`** | Electron + Rust host | LGPL-3.0 | 8.5k | **Yes** (embeds Pi harness) | Pi plugin surface | Desktop-native | By construction | **91†** |
| **`pi-rs`** | Rust | MIT | 2 | **No** | — | — | 7 tools, no extension API | **5** |
| **`rupi`** | Rust | unknown | 3 | **No** | — | — | Minimal headless agent | **3** |

\* Stars at snapshot; refreshed monthly in [current.md](current.md).  
† Desktop host, excluded from the CLI ranking.

### 2.1 `pi_agent_rust` — best measured native Pi compatibility

The project publishes an extension compatibility matrix:

| Surface | Result |
|---|---:|
| Extension corpus (223 extensions) | **205/223 (91.9%)** |
| Must-pass gate (2026-11-25) | **208/208 (100%)** |
| Health delta | **225/226 (99.6%)** |
| Journey scenarios | **125/125 (100%)** |
| Tier 1 — simple single-file | **38/38 (100%)** |
| Tier 2 — multi-registration (tools + events + flags) | **83/87 (95.4%)** |
| Tier 3 — multi-file with local imports | **79/90 (87.8%)** |
| Tier 4 — npm dependencies | **1/3 (33.3%)** |
| Tier 5 — exec/network APIs | **4/5 (80.0%)** |
| Scenario conformance | 24/25 (96.0%) |
| Node API matrix | 13/13 (100%) |
| Bun API matrix | 7/7 (stubbed) |

Architecture:

- Legacy `.js/.jsx/.ts/.mjs/.cjs/.tsx/.mts/.cts` entrypoints run in a **QuickJS** runtime.
- Native `*.native.json` descriptors run Rust extensions.
- Node builtins are shimmed: `path`, `fs`, `crypto`, `buffer`, `child_process`, `http(s)`, `events`, `os`, `url`, `process`, `util`, `stream`, `zlib`, `readline`, `timers`, `assert`, `querystring`, `string_decoder`, `module`.
- `node:net` sockets are stubs; network I/O goes through `pi.http()`. Bun `connect`/`listen` are stubbed.
- `exec`/network are capability-gated.

**Verdict:** the strongest evidence-based choice if you need a native binary and accept that Tier 3/4 extensions may need porting. Keep the reference `pi` for anything mission-critical.

**Context paging (measured 2026-12-14):** the published v0.9.0 binary cannot run
`@rochecompaan/pi-context-paging` unpatched — `stats.ts` imports
`sessionEntryToContextMessages`, which v0.9.0's compat module does not export. `main`
(`8cae1defb`) fixed this and everything else the extension touches: `pi.getAllTools()`,
`ctx.isProjectTrusted()`, `ctx.sessionManager.buildSessionProjection()`, the missing
exports, awaited async hook handlers, and a filtered `contextPaging` settings-section
grant keyed on the installed package namespace. With `main` the unmodified npm package
runs as-is:

```bash
rust-pi install npm:@rochecompaan/pi-context-paging
# ~/.pi/agent/settings.json: "contextPaging": {"enabled": true, "tokenBudget": 24000}
```

The grant is namespace-scoped, so `-e /path/to/index.ts` is still denied
(`EACCES: host read denied: path outside extension root`) — install the package. One
cosmetic residue: the host logs `Unrecognised setting: contextPaging` at startup
(`RUST_LOG=warn,pi::settings=error` silences it).

**Pin 0.3.12.** 0.4.0 (2026-12-14) is not usable on any rust-pi build yet:

| 0.4.0 requirement | rust-pi `main` |
|---|---|
| `getCurrentSystemMessage`, `calculateContextTokens` from `pi-ai` | absent (added locally, not upstream) |
| `calculateContextTokens` from `pi-coding-agent` | absent (added locally, not upstream) |
| `context_with_system` hook | **not fired at all** — reply-limit alignment silently skipped |

The host stays forward-compatible (unknown hooks only warn), but paging loses the
measured-usage reply cap, so the pinned release is the correct choice: install
`npm:@rochecompaan/pi-context-paging@0.3.12`, not plain `npm:@rochecompaan/pi-context-paging`.
If npm updates the installed copy anyway, the lock pin mismatches and the extension
refuses to load (`provenance_mismatch`) — re-establish it with
`rust-pi remove <pkg>` then `rust-pi install "npm:<pkg>@0.3.12"`. `scripts/mypi.sh`
preflights that mismatch and prints the fix.

Upstream request covering items 1–4 (drafted for `Dicklesworthstone/pi_agent_rust`):
[upstream/rust-pi-context-paging-0.4.0.md](upstream/rust-pi-context-paging-0.4.0.md).

**Why this one, not the most-starred fork:** at the 2026-12-11 snapshot
`pi_agent_rust` had 2.1k stars and had been pushed that day (latest release
v0.9.0, 2026-11-21). `oh-my-pi` has ~41k stars and a faster release cadence,
but scores 78 here because upstream `@earendil-works/pi-tui` imports fail.
`pi_agent_rust` was selected for the measured extension corpus, not for
popularity. The repo installer installs it as `rust-pi` and leaves the
reference `pi` as the default harness.

### 2.2 `pi-rust` (yannelli) — closest drop-in port

`yannelli/pi-rust` is a from-scratch Rust port written against the upstream TypeScript
sources with **1:1 parity as the stated goal**, not a compatibility layer.

- Extensions are the original TypeScript/JavaScript modules, evaluated on an embedded
  **QuickJS** engine (no Node.js needed). All Node built-in modules load, including
  `zlib`, `net`/`tls`/`http`/`https`, `worker_threads`, `node:sqlite`, and
  `vm`; `extensionRuntime: "node"` switches to Node 22 if you prefer.
- It reads the **same `~/.pi/agent` layout** as `pi` (settings, `models.json`, auth,
  sessions, `extensions/`, skills, prompts, themes, `packages.lock.json`-free npm
  store), so one setup serves reference `pi`, `pi-rust`, and the local model config.
- A daily [Parity workflow](https://github.com/yannelli/pi-rust/blob/main/docs/parity/README.md)
  diffs CLI flags, settings keys, RPC/JSON events, session files, and the HTML export
  against upstream `main`, publishing a `parity-report` issue. Accepted differences
  live in `allowlist.json`; open ones in
  [`docs/parity/GAPS.md`](https://github.com/yannelli/pi-rust/blob/main/docs/parity/GAPS.md).
- Known extension gaps: the fullscreen layout tree for extensions is not exposed
  ([#320](https://github.com/yannelli/pi-rust/issues/320)), so sidebar-style
  extensions such as gentle-pi's cannot place components beside the chat; the
  `2026-07-28` MCP extension hooks are missing
  ([#370](https://github.com/yannelli/pi-rust/issues/370)); tool-argument coercion
  checks are looser than upstream.
- Ships a release per day or two (v0.12.51 at the time of writing), MIT, 60 stars,
  static musl binaries for Linux x86_64/aarch64/armv7 and Apple/Windows builds.

**Measured (2026-12-14, v0.12.51/52, this repo's setup):** `@rochecompaan/pi-context-paging`
**0.4.0** — which needs `getCurrentSystemMessage`, `calculateContextTokens`, and the
`context_with_system` hook — installs, loads, and runs against the local llama.cpp
Qwen4 server with no patch and no warning. Because reference `pi`/`rust-pi` stay pinned
to 0.3.12, this repo gives `pi-rust` a mirrored agent directory
(`~/.local/share/free-pi-llm/pi-rust-agent`, `PI_CODING_AGENT_DIR`) with symlinked
models/auth/sessions and its own npm store; see `cheatsheet.md`. Proof that the hook actually fires: the
extension only appends its `context-paging-request-size` session entry when
`context_with_system` sets `pendingSentTokens`, and that entry appears in the session
JSONL of a `pi-rust` turn.

**Verdict:** the best drop-in Pi for extension work today, and the one to pair with
context-paging 0.4.0. `pi_agent_rust` still has the larger *published* extension
corpus; `pi-rust`'s evidence is a parity harness plus this hook-level test, not an
extension corpus of its own, so test your own extension set.

### 2.3 `oh-my-pi` — best mature Pi fork

`oh-my-pi` is a fork of Pi, not a from-scratch port. Its compatibility strategy is import rewriting:

- Legacy specifiers `@mariozechner/*`, `@earendil-works/*`, and bare `@sinclair/typebox` are rewritten onto host-bundled compat copies before evaluation.
- `pi.extensions` package manifests are accepted; `pi.extensions` entries in package manifests still work.
- Native discovery is `.omp/extensions` and the active agent directory’s `extensions/`. **`.pi/extensions` is not a native root**; use a manifest or `.omp/extensions`.
- Upstream `@earendil-works/pi-tui` imports **fail** with a named error because the TUI package was replaced. TUI-heavy extensions need porting.
- `pi.zod`, `pi.typebox`, and the TypeBox compatibility shim remain for legacy tools.

**Verdict:** the best choice if you want a large, active Pi ecosystem and mostly non-UI extensions. It has no published corpus pass rate, so test your extension set.

### 2.4 `PI-Desktop` — a host, not a clone

`PI-Desktop` embeds the actual Pi agent harness in an Electron shell with a Rust host core and user-installable plugins. Non-UI Pi extensions should behave as they do in Pi, because the harness is the same. It is not a terminal agent and is excluded from the CLI ranking. Use it if you want a GUI and Pi compatibility.

### 2.5 The “no” column

- **`pi-rs`**: independent Rust agent with Pi-like UX, sessions, seven tools, provider support, skills/worktrees. No extension runtime; extensions are on the roadmap.
- **`rupi`**: deliberately minimal headless agent with four tools plus web search. No extension system.

These are useful lightweight agents, but they cannot run original Pi extensions.

---

## 3. OpenCode-family matrix

| Agent | Lang / runtime | License | Stars* | Original OpenCode plugins | Discovery | Evidence | Score |
|---|---|---|---:|---|---|---|---:|
| **`anomalyco/opencode`** (reference) | TS / Bun | MIT | 232.4k | **Yes**, by definition | `.opencode/plugin`, config | V2 `@opencode/plugin` | **100** |
| **`Eternal130/OpenCode-Rust`** | Rust + Bun plugin subprocess | MIT | 2 | **Yes, claimed** | Bun host | V1/V2, flagship self-check | **84** |
| **`CompactAIOfficial/OpencodeSwarms`** | TS / Bun | MIT | 9 | **Yes** (fork) | Inherits upstream | Experimental, stale | **81†** |
| **`vakandi/opencode-rust`** | Rust + Node bridge | MIT | 22 | **Partial** | Custom `~/.omo/omo.jsonc` | No ABI parity evidence | **54** |
| **`ChrisFeldmeier/OpenCodeRust`** | Rust + TS bridge | MIT | 76 | **Partial** | OpenCode-like | No parity evidence | **50** |
| **`anomalyco/opencode-rune`** | Rust client/crates | MIT | 2.7k | **No** (own Psychoscript plugins) | Rune plugins | Desktop client | **41** |
| **`Hona/dotnet-opencode`** | C#/.NET | unknown | 82 | **Unknown** | — | 1:1 port WIP | **26** |
| **`opencode-ai/opencode`** | Go | MIT | 14.0k | **No** (archived, pre-V2) | — | Historical | **5** |

\* Stars at snapshot.  
† Experimental fork; compatibility inherited, not independently verified.

### 3.1 `Eternal130/OpenCode-Rust` — best OpenCode plugin compatibility in Rust

This is a full Rust rewrite pinned to upstream **v2.0.24**, with a verified parity story:

- **OpenAPI contract:** semantically identical to upstream v2.0.24; error paths byte-equal 7/7.
- **Interoperability:** the official v2.0.24 TUI runs against the Rust server; SQLite session DB is read/write compatible in both directions.
- **Plugin host:** Bun subprocess; registration, commands, tools, config presets, CodeMode interpreter, crash containment, **V1/V2 formats**.
- **Flagship self-check:** `oh-my-opencode-slim` v3.0.3 loads through the real binary: 12 agents / 12 tools / 8 skills, session round-trips verified.
- **LLM protocols:** 274 cassettes replayed event-exactly; 132 golden request bodies.
- **TUI:** 42 golden scenarios; 35 Tier-A byte-equal.
- **Footprint:** ~44 MB release binary; ~80 MB idle RSS (~210 MB with the flagship plugin).

**Verdict:** the best candidate for “Rust speed + original OpenCode plugins” today. Bun is only spawned when plugins or MCP servers are configured, so install Bun even though the app binary is native. The caveats are maturity (2 stars, beta pre-release) and a small verified plugin sample. Keep upstream `opencode` installed as a fallback.

### 3.2 `vakandi/opencode-rust` — OpenCode-inspired, not ABI-verified

This is a Rust CLI/TUI/server with MCP, LSP, and a TypeScript plugin bridge that spawns Node subprocesses. It uses its own `~/.omo/omo.jsonc`, named-agent shortcuts, and plugin registration semantics. The README does **not** claim that original `@opencode/plugin` V2 modules load unmodified, and there is no OpenAPI/TUI/plugin parity harness. It also requires Node 18+ at runtime for the bridge and MCP.

**Verdict:** a capable alternative agent, but not a drop-in OpenCode plugin host without testing.

### 3.3 `ChrisFeldmeier/OpenCodeRust` — partial, unverified

Rust implementation with CLI/TUI/server, MCP/LSP, and a plugin bridge including TS plugins. The binary is named `opencode` for backward compatibility. No published OpenAPI, TUI golden-frame, or plugin-corpus parity evidence; last push was 2026‑02‑26. Build from source.

**Verdict:** interesting, but unverified for original plugins.

### 3.4 `opencode-rune` — a client with its own plugin tier

`opencode-rune` is the official Rust desktop client/embeddable crate set (session view, code view, terminal, browser pane, office preview). Its plugin tier is `plugins/*` with **Psychoscript JS plugins** and `--plugin-hot` live reload. That is a Rune API, not the `@opencode/plugin` host. It can connect to a real OpenCode server, where server plugins run normally, but Rune itself is not a drop-in plugin host.

### 3.5 The rest

- **`OpencodeSwarms`**: TypeScript fork of OpenCode with swarm orchestration. It inherits the original plugin runtime, but is experimental and stale (last push 2026‑02‑14). Good for experiments, not production.
- **`dotnet-opencode`**: 1:1 port in development. No plugin ABI or parity evidence.
- **`opencode-ai/opencode`**: the original Go project, archived 2025‑09‑18. It predates the V2 plugin API and cannot host current OpenCode plugins.

---

## 4. Scoring rubric

Each agent is scored out of 100:

| Component | Max | What earns points |
|---|---:|---|
| **ABI fidelity** | 40 | Original module contract, imports, hooks, registration APIs, lifecycle. Measured corpus or verified plugin sample earns full marks; “bridge” alone earns little. |
| **Discovery/config** | 15 | Reads original paths/manifests/config keys without migration. |
| **UI/TUI** | 15 | Original UI primitives, renderers, dialogs, themes. |
| **Evidence** | 20 | Independent corpus, parity harness, reproducible self-check. Claims alone score lower. |
| **Maturity** | 10 | Activity, releases, issue load, production use. |

Scores are editorial judgments from the evidence below, not benchmark results. A score of 87 means “high confidence, with known gaps”, not “87% of your extensions will work”.

---

## 5. Practical recommendation

### If you need maximum confidence

Install the **reference** implementation (`pi` or `opencode`) and run your extension/plugin set there first. Keep it as the oracle and fallback.

### If you want a native binary and Pi extensions

1. **`pi-rust`** (`yannelli/pi-rust`) — closest drop-in: same config paths, original extensions on QuickJS, daily parity checks, and it runs context-paging 0.4.0 unpatched. Gaps: extension layout tree (#320), MCP extension hooks (#370).
2. **`pi_agent_rust`** — install it as `rust-pi`; largest *published* extension corpus (205/223). Its extension host still lacks the `context_with_system` hook, so pin context-paging to 0.3.12 there.
3. **`oh-my-pi`** — fallback if you need a larger ecosystem and your extensions avoid upstream `pi-tui` imports.
4. **`PI-Desktop`** — if you want a GUI and the actual Pi harness.

### If you want a native binary and OpenCode plugins

1. **`Eternal130/OpenCode-Rust`** — start here, but pin a release and test your plugin set.
2. **`anomalyco/opencode`** — fallback / oracle.
3. **`vakandi/opencode-rust`** or **`ChrisFeldmeier/OpenCodeRust`** — only if you are willing to adapt plugins.

### If you want a lightweight agent without extensions

`pi-rs` and `rupi` are fine, but do not expect Pi extensions to load.

---

## 6. How to test an extension/plugin set

For Pi:

```bash
# Reference
pi -e ./my-extension.ts

# pi_agent_rust
rust-pi -e ./my-extension.ts

# pi-rust (yannelli)
pi-rust -e ./my-extension.ts

# oh-my-pi
omp -e ./my-extension.ts
```

Check:

1. The extension loads without an import error.
2. Tools appear in the tool list and are callable.
3. Slash commands appear.
4. `tool_call`/`tool_result` hooks fire.
5. Custom UI renders (the usual failure point).
6. Session reload and teardown do not leak.

For OpenCode:

```bash
opencode plugin ./my-plugin.ts
```

Check the plugin’s hooks, tools, commands, and config presets against the reference server. For Rust ports, also check that the OpenAPI surface and session DB behave identically.

---

## 7. Sources

- Pi reference: <https://github.com/earendil-works/pi>
- `pi_agent_rust` compatibility matrix: <https://github.com/Dicklesworthstone/pi_agent_rust/blob/main/docs/ext-compat.md>
- `pi_agent_rust` extension architecture: <https://github.com/Dicklesworthstone/pi_agent_rust/blob/main/docs/extension-architecture.md>
- `oh-my-pi` extension docs: <https://github.com/can1357/oh-my-pi/blob/main/docs/extensions.md>
- `oh-my-pi` loading/compat: <https://github.com/can1357/oh-my-pi/blob/main/docs/extension-loading.md>
- `PI-Desktop`: <https://github.com/vastsa/PI-Desktop>
- `pi-rs`: <https://github.com/123123213weqw/pi-rs>
- `rupi`: <https://github.com/cnmoro/rupi>
- OpenCode reference: <https://github.com/anomalyco/opencode>
- OpenCode plugin package: <https://github.com/anomalyco/opencode/tree/dev/packages/plugin>
- `OpenCode-Rust` (Eternal130): <https://github.com/Eternal130/OpenCode-Rust>
- `opencode-rust` (vakandi): <https://github.com/vakandi/opencode-rust>
- `OpenCodeRust` (ChrisFeldmeier): <https://github.com/ChrisFeldmeier/OpenCodeRust>
- `opencode-rune`: <https://github.com/anomalyco/opencode-rune>
- `OpencodeSwarms`: <https://github.com/CompactAIOfficial/OpencodeSwarms>
- `dotnet-opencode`: <https://github.com/Hona/dotnet-opencode>
- archived Go OpenCode: <https://github.com/opencode-ai/opencode>
