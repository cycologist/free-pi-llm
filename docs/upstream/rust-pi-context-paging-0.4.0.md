# Upstream request: rust-pi compatibility with pi-context-paging 0.4.0

Draft for https://github.com/Dicklesworthstone/pi_agent_rust/issues

**Title:**
`Extension API: context-paging 0.4.0 needs getCurrentSystemMessage, calculateContextTokens, and the context_with_system hook`

---

## Summary

`@rochecompaan/pi-context-paging` 0.4.0 (published 2026-12-14) cannot run on any
`pi_agent_rust` build:

| build | context-paging 0.3.12 | context-paging 0.4.0 |
|---|---|---|
| release v0.9.0 | ❌ `Could not find export 'sessionEntryToContextMessages' in module '@mariozechner/pi-coding-agent'` | ❌ same, earlier |
| `main` @ `8cae1defb` | ✅ loads, hooks fire, paging intervenes, turn completes | ❌ `Could not find export 'getCurrentSystemMessage' in module '@mariozechner/pi-ai'` |
| `main` + the three fixes below (local patch) | ✅ | ⚠️ loads and trims via `context`, but `context_with_system` never fires |

`main` already closed the 0.3.x gap (`sessionEntryToContextMessages`,
`pi.getAllTools`, `ctx.isProjectTrusted`, `buildSessionProjection`, awaited async
hooks, and the namespace-scoped `contextPaging` settings grant — thank you).
0.4.0 adds three requirements on top.

## Reproduction

```bash
rust-pi --version                        # pi 0.9.0 (8cae1defb ...)
rust-pi install "npm:@rochecompaan/pi-context-paging@0.4.0"
rust-pi --provider llamacpp --model qwen4-35b-a3b --no-session -p 'say ok'
```

Observed:

```
Error: Extension error: Could not find export 'getCurrentSystemMessage' in module '@mariozechner/pi-ai'
```

Adding those two exports locally moves the failure to load success but silence —
see item 3.

## What 0.4.0 uses

`src/request-usage.ts`:

```ts
import { getCurrentSystemMessage } from "@earendil-works/pi-ai";
import { calculateContextTokens, convertToLlm, estimateTokens, type SessionEntry }
  from "@earendil-works/pi-coding-agent";
```

`src/index.ts:465`:

```ts
pi.on("context_with_system", (event, ctx) => {
  // With paging on, the `context` handler either selected this request or aborted it.
  const enabled = isEnabled();
  const aligned = alignUsageWithRequest(event.messages, enabled ? requestSizes : NO_RECORDS);
  pendingSentTokens = aligned.sentTokens;
  return aligned.messages === event.messages ? undefined : { messages: aligned.messages };
});
```

`convertToLlm`, `estimateTokens`, `sessionEntryToContextMessages`, `StringEnum` and
`pi.appendEntry` are all present on `main`; only the following are missing.

## 1. `@mariozechner/pi-ai`: `getCurrentSystemMessage` and friends

Upstream implementations are pure functions in
`@earendil-works/pi-ai/dist/utils/transcript.js` and `dist/utils/text.js` — no
host bridge needed, they can be copied as-is:

- `getCurrentTools(messages)` — replay `toolsAdded` / `toolsRemoved` deltas.
- `getCurrentSystemMessage(messages)` — merge every system message into one
  leading `{ role: "system", content, sections?, toolsAdded?, timestamp }`.
- `getCurrentSystemPrompt(messages)` — `content` + `sections` joined by `\n\n`.
- `collapseSystemMessages(context)` / `resolveTranscript(context, supportsMidConvo)`.

They are also exported from `pi-ai`'s index, which is why a type-only import in
0.3.x compiled but a value import in 0.4.0 links against a missing symbol.

## 2. `@mariozechner/pi-coding-agent`: `calculateContextTokens`

One line, from `@earendil-works/pi-ai/dist/utils/estimate.js`:

```js
export function calculateContextTokens(usage) {
  return usage.totalTokens || usage.input + usage.output + usage.cacheRead + usage.cacheWrite;
}
```

`estimate.js` also exports `estimateTextTokens` / `estimateTokens`, which this host
already approximates; `calculateContextTokens` is used to decide whether a reply
carries usable usage, so an approximation would silently disable part of paging
rather than crash — worth matching upstream exactly.

## 3. `context_with_system` event (the substantive one)

The host fires `context` only. Upstream's two-phase contract, from
`pi-coding-agent/dist/core/extensions/runner.js` (`emitContext`):

> Run the request-time transforms in two phases. `context` handlers see the
> conversation only and Pi restores the prompt and tool state after each;
> `context_with_system` handlers then see the full transcript and their output is
> used as returned.

Behaviour to match:

1. `context` phase unchanged: strip system messages for handlers, then
   `restoreSystemMessages(...)` — upstream keeps the leading system message and
   re-inserts it after each handler's returned list.
2. `context_with_system` phase, after all `context` handlers:
   - `event = { type: "context_with_system", messages: currentMessages }` where
     `currentMessages` **includes** the leading system message;
   - `currentMessages = handlerResult?.messages ?? currentMessages` (no
     restore/rescue — the handler sees and owns the prompt);
   - if `currentMessages[0]?.role === "system"` before the handler and not after,
     log the upstream diagnostic and **still honour the returned list**:
     *"Handler removed the leading system message; the request has no prompt or
     initial tool declarations. Keep it at index 0 or replace a dropped prefix
     with getCurrentSystemMessage()."*
3. Handlers may also mutate `event.messages` in place and return `undefined`; the
   `context` shard dispatch already handles that shape.

Effect of not firing it (measured): paging still selects and trims through
`context`, but `pendingSentTokens` is never set, so
`alignUsageWithRequest` never adjusts the reply cap and Pi can reserve almost no
room for the answer on long sessions — the failure mode 0.4.0 exists to fix.

Template check: `templates/extension-api.d.ts` (or wherever the `context` event is
declared) needs the matching entry.

## 4. Cosmetic: `Unrecognised setting: contextPaging`

On every start the host logs

```
WARN Unrecognised setting; it is being ignored setting="contextPaging" file="~/.pi/agent/settings.json"
```

The key is consumed by the extension through the settings-section grant, so it is
working as designed, but it lands in the TypeScript-keys allowlist from gh #287
rather than the recognised set. Adding `contextPaging` there (or a general
"granted section" allowlist) removes the warn.

## Suggested test

Load a fixture extension that registers `context_with_system`, then assert:

- the handler is invoked exactly once per provider request;
- `event.messages[0].role === "system"`;
- returning `{ messages }` with one message removed actually reaches the provider
  (capture the request body);
- returning `undefined` after in-place mutation is honoured;
- dropping the leading system message emits the upstream diagnostic but does not
  throw;
- `pi.on("context_with_system", ...)` no longer counts as an unknown event.

## Workaround used today

`rust-pi install "npm:@rochecompaan/pi-context-paging@0.3.12"` — the last release
that runs on `main` unpatched. A plain (unpinned) install breaks the moment npm
publishes, and because rust-pi installs into the shared global npm prefix, an
unrelated `npm install -g` triggers
`package lock/provenance verification failed [provenance_mismatch]` on the next
start, which is how this report started.

## Environment

- Arch/CachyOS, AMD Ryzen 7 7840U (Framework 13), Radeon 780M + USB4 eGPU.
- `pi_agent_rust` `main` @ `8cae1defb`, built with the pinned
  `nightly-2026-08-31` toolchain (`cargo build --release --locked`, 13 min).
- Provider: local `llama.cpp` server, Qwen4-35B-A3B Q6_K + Q8_0 engram, OpenAI
  chat-completions API.
- Reference harness: `@earendil-works/pi-coding-agent` 1.10.0 (upstream
  behaviour quoted above is from its `dist/`).
