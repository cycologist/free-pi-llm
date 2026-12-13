#!/usr/bin/env bash
# Interactive launcher for the local Qwen4 server and Pi agents.
#
#   ./scripts/mypi.sh
#
# It asks whether to start the local model server, then whether to launch
# regular Pi or Rust Pi. Rust Pi uses the locally patched context-paging
# extension when it is available.
set -euo pipefail

SELF="$(readlink -f "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "$SELF")" && pwd)"
REPO="${FREE_PI_LLM_HOME:-$(cd "$SCRIPT_DIR/.." && pwd)}"
RUNTIME="$REPO/scripts/runtime.sh"
DATA_DIR="${FREE_PI_DATA:-$HOME/.local/share/free-pi-llm}"
RUNTIME_ENV="$DATA_DIR/runtime.env"
RUST_PI_EXT="$HOME/.local/share/free-pi-llm/rust-pi-extensions/pi-context-paging/src/index.ts"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

ask_yes() {
	local prompt="$1" default="${2:-y}" answer suffix
	if [ "$default" = "n" ]; then suffix="[y/N]"; else suffix="[Y/n]"; fi
	while true; do
		printf '%s %s ' "$prompt" "$suffix" >&2
		IFS= read -r answer || return 1
		answer="${answer:-$default}"
		case "$answer" in
			y|Y|yes|YES) return 0 ;;
			n|N|no|NO) return 1 ;;
			*) printf 'Please answer y or n.\n' >&2 ;;
		esac
	done
}

load_runtime_env() {
	if [ -f "$RUNTIME_ENV" ]; then
		# shellcheck disable=SC1090
		. "$RUNTIME_ENV"
	fi
	PROVIDER="${FREE_PI_PROVIDER:-llamacpp}"
	MODEL="${FREE_PI_MODEL_ID:-qwen4-35b-a3b}"
	BASE_URL="${FREE_PI_BASE_URL:-http://127.0.0.1:8080/v1}"
	HEALTH_URL="${BASE_URL%/v1}/health"
}

healthy() {
	curl -fsS --max-time 2 "$HEALTH_URL" >/dev/null 2>&1
}

[ -x "$RUNTIME" ] || die "runtime.sh not found at $RUNTIME (set FREE_PI_LLM_HOME)"

load_runtime_env

printf 'free-pi-llm launcher\n'
printf '  server: %s\n' "$HEALTH_URL"
printf '  model:  %s / %s\n\n' "$PROVIDER" "$MODEL"

STARTED=0
if healthy; then
	printf 'The local model server is already running.\n'
	if ! ask_yes "Use the running server?" y; then
		exit 0
	fi
else
	if ask_yes "Start the local model server?" y; then
		"$RUNTIME" start
		STARTED=1
		load_runtime_env
	else
		printf 'No server started. Exiting.\n'
		exit 0
	fi
fi

cat >&2 <<'MENU'

Which agent?
  1) pi       regular Pi
  2) rust-pi  Rust Pi + local context-paging extension
MENU

AGENT=""
while true; do
	printf 'Choice [1/2]: ' >&2
	IFS= read -r choice || exit 1
	case "$choice" in
		1|pi|Pi) AGENT="pi"; break ;;
		2|rust-pi|rust|Rust) AGENT="rust-pi"; break ;;
		*) printf 'Please choose 1 or 2.\n' >&2 ;;
	esac
done

if [ "$AGENT" = "pi" ]; then
	have pi || die "pi not found in PATH"
	CMD=(pi --provider "$PROVIDER" --model "$MODEL")
else
	have rust-pi || die "rust-pi not found in PATH"
	if [ -f "$RUST_PI_EXT" ]; then
		CMD=(rust-pi --no-extensions -e "$RUST_PI_EXT" --provider "$PROVIDER" --model "$MODEL")
	else
		printf 'warning: local context-paging extension not found at %s\n' "$RUST_PI_EXT" >&2
		printf 'warning: starting rust-pi without it\n' >&2
		CMD=(rust-pi --provider "$PROVIDER" --model "$MODEL")
	fi
fi

printf '\nStarting: %s\n\n' "${CMD[*]}" >&2
set +e
"${CMD[@]}"
RC=$?
set -e

if [ "$STARTED" = "1" ]; then
	if ask_yes "Stop the local model server?" y; then
		"$RUNTIME" stop
	fi
else
	if ask_yes "Stop the already-running local model server?" n; then
		"$RUNTIME" stop
	fi
fi

exit "$RC"
