#!/usr/bin/env bash
# Post-install health check for free-pi-llm.
set -euo pipefail

DATA_DIR="${HOME}/.local/share/free-pi-llm"
ENV_SCRIPT="${DATA_DIR}/env.sh"
START_SCRIPT="${DATA_DIR}/start-llm.sh"
PORT="${PORT:-8080}"
PORT_GIVEN="0"
START="0"
PROMPT="Reply with exactly: ok"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --start) START="1"; shift ;;
    --port) PORT="${2:-8080}"; PORT_GIVEN="1"; shift 2 ;;
    --prompt) PROMPT="${2:-}"; shift 2 ;;
    -h|--help)
      echo "usage: $0 [--start] [--port 8080] [--prompt TEXT]"
      exit 0
      ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

ok()   { printf '  ok   %s\n' "$*"; }
bad()  { printf '  FAIL %s\n' "$*"; FAILED="1"; }
note() { printf '  ..   %s\n' "$*"; }

FAILED="0"
echo "free-pi-llm verify"
echo "------------------"

if [ -f "$ENV_SCRIPT" ]; then
  # shellcheck disable=SC1090
  . "$ENV_SCRIPT"
  ok "loaded $ENV_SCRIPT"
else
  bad "missing $ENV_SCRIPT (run scripts/install.sh)"
fi

RUNTIME_ENV="${DATA_DIR}/runtime.env"
if [ -f "$RUNTIME_ENV" ]; then
  # shellcheck disable=SC1090
  . "$RUNTIME_ENV"
  [ "$PORT_GIVEN" = "1" ] || PORT="${FREE_PI_PORT:-$PORT}"
  ok "runtime: ${FREE_PI_RUNTIME:-unknown} (${FREE_PI_PROVIDER:-unknown})"
else
  note "no runtime.env; using llama.cpp defaults"
fi

ACTIVE_START="${DATA_DIR}/start-active.sh"
START_SCRIPT="${FREE_PI_START_SCRIPT:-$START_SCRIPT}"
if [ -x "$ACTIVE_START" ]; then
  ok "active start script: $ACTIVE_START"
else
  note "start-active.sh not found; run scripts/runtime.sh select auto"
fi

for bin in llama-server pi omp opencode opencode-rust; do
  if command -v "$bin" >/dev/null 2>&1; then
    ok "$bin: $(command -v "$bin")"
  else
    note "$bin not found (fine if you chose a different agent/runtime)"
  fi
done

if [ -n "${FREE_PI_MODEL:-}" ]; then
  if [ -e "$FREE_PI_MODEL" ]; then
    ok "model path exists: $FREE_PI_MODEL"
  else
    bad "model path missing: $FREE_PI_MODEL"
  fi
else
  bad "FREE_PI_MODEL is not set"
fi

if [ -x "$START_SCRIPT" ]; then
  ok "selected start script: $START_SCRIPT"
else
  bad "selected start script missing or not executable: $START_SCRIPT"
fi

SHIFTER_START="${DATA_DIR}/start-shifter.sh"
if [ -x "$SHIFTER_START" ]; then
  ok "Shifter start script: $SHIFTER_START"
else
  note "Shifter not installed (optional; see docs/shifter.md)"
fi
if [ -r /sys/module/ttm/parameters/pages_limit ]; then
  PAGES="$(cat /sys/module/ttm/parameters/pages_limit)"
  GIB="$((PAGES * 4096 / 1073741824))"
  if [ "$GIB" -ge 40 ]; then
    ok "TTM GTT cap: ${GIB} GiB"
  else
    note "TTM GTT cap: ${GIB} GiB (consider scripts/amd-uma.sh --check)"
  fi
fi

if command -v curl >/dev/null 2>&1; then
  ok "curl available"
else
  bad "curl is required for the health check"
fi

echo
if [ "$START" = "1" ] && [ "$FAILED" = "0" ]; then
  echo "Starting selected server in the background..."
  if [ -x "$ACTIVE_START" ]; then
    "$ACTIVE_START" >"${DATA_DIR}/server.log" 2>&1 &
  else
    "$START_SCRIPT" >"${DATA_DIR}/server.log" 2>&1 &
  fi
  SERVER_PID="$!"
  trap 'kill "$SERVER_PID" 2>/dev/null || true' EXIT

  echo "Waiting for http://127.0.0.1:${PORT}/health ..."
  i=0
  while [ "$i" -lt 60 ]; do
    if curl -fsS "http://127.0.0.1:${PORT}/health" >/dev/null 2>&1; then
      ok "health endpoint"
      break
    fi
    i=$((i + 1))
    sleep 1
  done
  if [ "$i" -ge 60 ]; then
    bad "health endpoint did not become ready; see ${DATA_DIR}/server.log"
  fi

  if [ "$FAILED" = "0" ]; then
    MODELS_JSON="$(curl -fsS "http://127.0.0.1:${PORT}/v1/models" || true)"
    echo "  models: ${MODELS_JSON}"
    echo "  chat completion:"
    RESPONSE="$(curl -fsS "http://127.0.0.1:${PORT}/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      -d "{\"model\":\"${FREE_PI_MODEL_ID:-qwen4-35b-a3b}\",\"messages\":[{\"role\":\"user\",\"content\":\"${PROMPT}\"}],\"max_tokens\":16,\"temperature\":0}" || true)"
    echo "  ${RESPONSE}"
    if printf '%s' "$RESPONSE" | grep -q '"choices"'; then
      ok "chat completion returned choices"
    else
      bad "chat completion did not return choices"
    fi
  fi
else
  echo "Run with --start to boot llama-server and test /health + /v1/chat/completions."
fi

echo
if [ "$FAILED" = "0" ]; then
  echo "Result: OK"
  exit 0
else
  echo "Result: FAILED"
  exit 1
fi
