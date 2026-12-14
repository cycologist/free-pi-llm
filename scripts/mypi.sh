#!/usr/bin/env bash
# Interactive launcher for the local Qwen4 server and Pi agents.
#
#   ./scripts/mypi.sh
#
# It asks whether to start the local model server, then which agent to launch:
# the reference pi, rust-pi (pi_agent_rust), or pi-rust (yannelli/pi-rust).
# Both Rust agents use the shared ~/.pi/agent setup and context-paging.
set -euo pipefail

SELF="$(readlink -f "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "$SELF")" && pwd)"
REPO="${FREE_PI_LLM_HOME:-$(cd "$SCRIPT_DIR/.." && pwd)}"
RUNTIME="$REPO/scripts/runtime.sh"
DATA_DIR="${FREE_PI_DATA:-$HOME/.local/share/free-pi-llm}"
RUNTIME_ENV="$DATA_DIR/runtime.env"
RUST_PI_PKG="@rochecompaan/pi-context-paging"
LLAMA_LIST_BIN="${LLAMA_SERVER_BIN:-}"
[ -n "$LLAMA_LIST_BIN" ] || LLAMA_LIST_BIN="$(command -v llama-server 2>/dev/null || true)"
EGPU_SPLIT="${FREE_PI_EGPU_SPLIT:-}"
IGPU_DEV=""
IGPU_NAME=""
EGPU_DEV=""
EGPU_NAME=""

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

list_devices() {
	# Bounded: --list-devices can block while another llama-server owns Vulkan.
	if have timeout; then
		timeout 8 "$LLAMA_LIST_BIN" --list-devices 2>/dev/null || true
	else
		"$LLAMA_LIST_BIN" --list-devices 2>/dev/null || true
	fi
}

egpu_on_pci_bus() {
	[ "${FREE_PI_IGNORE_EGPU:-0}" = "1" ] && return 1
	have lspci || return 1
	local line
	while IFS= read -r line; do
		case "$line" in
			*VGA*|*3D*|*Display*) ;;
			*) continue ;;
		esac
		case "$line" in
			*1002:15bf*|*'Radeon 780M'*|*Phoenix*) ;;
			*) return 0 ;;
		esac
	done < <(lspci -Dnn 2>/dev/null || true)
	return 1
}

detect_vulkan_pair() {
	IGPU_DEV=""
	IGPU_NAME=""
	EGPU_DEV=""
	EGPU_NAME=""
	local cached="${LLAMA_DEVICE:-}" cached_igpu cached_egpu line dev name
	local live_egpu="0"

	IFS=',' read -r cached_igpu cached_egpu _ <<< "$cached"
	cached_igpu="${cached_igpu//[[:space:]]/}"
	cached_egpu="${cached_egpu//[[:space:]]/}"

	egpu_on_pci_bus && live_egpu="1"

	[ -n "$LLAMA_LIST_BIN" ] && [ -x "$LLAMA_LIST_BIN" ] || return 0

	while IFS= read -r line; do
		case "$line" in *Vulkan[0-9]*:*) ;; *) continue ;; esac
		dev="${line%%:*}"
		dev="${dev//[[:space:]]/}"
		case "$dev" in Vulkan[0-9]*) ;; *) continue ;; esac
		name="${line#*: }"
		name="${name%% (*}"
		if printf '%s' "$line" | grep -qiE '780M|Phoenix'; then
			[ -n "$IGPU_DEV" ] || { IGPU_DEV="$dev"; IGPU_NAME="$name"; }
		elif [ "$live_egpu" = "1" ]; then
			[ -n "$EGPU_DEV" ] || { EGPU_DEV="$dev"; EGPU_NAME="$name"; }
		fi
	done <<< "$(list_devices)"

	# Older llama.cpp builds have no --list-devices: fall back to runtime.env,
	# but still never resurrect an eGPU that is not on the PCI bus.
	if [ -z "$IGPU_DEV" ] && [ -z "$EGPU_DEV" ]; then
		IGPU_DEV="$cached_igpu"
		[ "$live_egpu" = "1" ] && EGPU_DEV="$cached_egpu"
	fi

	if [ -n "$cached_egpu" ] && [ -z "$EGPU_DEV" ] && [ "$live_egpu" = "0" ]; then
		printf 'note: ignoring %s from runtime.env: no eGPU on the PCI bus right now.\n' "$cached_egpu" >&2
	fi
	if [ "$live_egpu" = "1" ] && [ -z "$EGPU_DEV" ]; then
		printf 'note: eGPU found in lspci but not exposed to Vulkan (BAR/driver issue); using the iGPU only.\n' >&2
	fi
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
	# Detection is intentionally deferred until the server is known to be down.
	detect_vulkan_pair
	if ask_yes "Start the local model server?" y; then
		if [ -n "$IGPU_DEV" ] && [ -n "$EGPU_DEV" ]; then
			printf 'Detected iGPU %s%s and eGPU %s%s.\n' \
				"$IGPU_DEV" "${IGPU_NAME:+ ($IGPU_NAME)}" \
				"$EGPU_DEV" "${EGPU_NAME:+ ($EGPU_NAME)}"
			if ask_yes "Use the eGPU together with the iGPU?" y; then
				if [ -n "$EGPU_SPLIT" ]; then
					"$RUNTIME" select llamacpp --device "$IGPU_DEV,$EGPU_DEV" --tensor-split "$EGPU_SPLIT" --quiet
				else
					"$RUNTIME" select llamacpp --device "$IGPU_DEV,$EGPU_DEV" --quiet
				fi
			else
				"$RUNTIME" select llamacpp --device "$IGPU_DEV" --quiet
			fi
		fi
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
  1) pi       regular Pi (reference)
  2) rust-pi  pi_agent_rust + context-paging (pinned 0.3.12)
  3) pi-rust  yannelli/pi-rust parity port + context-paging 0.4.0
MENU

AGENT=""
while true; do
	printf 'Choice [1/2/3]: ' >&2
	IFS= read -r choice || exit 1
	case "$choice" in
		1|pi|Pi) AGENT="pi"; break ;;
		2|rust-pi|rust|Rust) AGENT="rust-pi"; break ;;
		3|pi-rust|pirust|parity) AGENT="pi-rust"; break ;;
		*) printf 'Please choose 1, 2 or 3.\n' >&2 ;;
	esac
done

if [ "$AGENT" = "pi" ]; then
	have pi || die "pi not found in PATH"
	CMD=(pi --provider "$PROVIDER" --model "$MODEL")
elif [ "$AGENT" = "pi-rust" ]; then
	PI_RUST_BIN="$(command -v pi-rust 2>/dev/null || true)"
	# Prefer the wrapper: it points pi-rust at its own agent dir, where
	# context-paging 0.4.0 lives (the shared ~/.pi/agent stays pinned at 0.3.12).
	if [ -z "$PI_RUST_BIN" ] && [ -x "$DATA_DIR/pi-rust/run" ]; then
		PI_RUST_BIN="$DATA_DIR/pi-rust/run"
	fi
	[ -n "$PI_RUST_BIN" ] || PI_RUST_BIN="$DATA_DIR/pi-rust/bin/pi"
	[ -x "$PI_RUST_BIN" ] || die "pi-rust not found (install with: ./scripts/install.sh --agent pi-rust)"
	# pi-rust is a 1:1 port of upstream pi: it reads the same ~/.pi/agent setup,
	# runs TypeScript extensions on embedded QuickJS, and fires
	# `context_with_system`, so context-paging 0.4.0 works unpatched.
	if ! "$PI_RUST_BIN" list 2>/dev/null | grep -q "$RUST_PI_PKG"; then
		printf 'warning: %s is not installed for pi-rust\n' "$RUST_PI_PKG" >&2
		printf 'warning: install it once with: pi-rust install "npm:%s"\n' "$RUST_PI_PKG" >&2
	fi
	CMD=("$PI_RUST_BIN" --provider "$PROVIDER" --model "$MODEL")
else
	have rust-pi || die "rust-pi not found in PATH"
	# rust-pi >= main 8cae1defb provides the extension API context-paging needs,
	# and grants it the contextPaging settings section when the package is
	# installed. No patched copy, no -e override.
	# Version pin: 0.3.12 is the last release that runs on rust-pi unpatched;
	# 0.4.0 also needs a `context_with_system` hook the host does not fire yet.
	PAGING_PIN="0.3.12"
	if ! rust-pi list 2>/dev/null | grep -q "$RUST_PI_PKG"; then
		printf 'warning: %s is not installed for rust-pi\n' "$RUST_PI_PKG" >&2
		printf 'warning: install it once with: rust-pi install "npm:%s@%s"\n' "$RUST_PI_PKG" "$PAGING_PIN" >&2
	else
		# npm drift (a newer copy in the global prefix) makes the package lock
		# pin mismatch and rust-pi then refuses to load the extension.
		PAGING_DIR=$(rust-pi list 2>/dev/null | awk -v pkg="$RUST_PI_PKG" \
			'index($0, pkg) { getline; gsub(/^[[:space:]]+/, ""); print; exit }')
		if [ -n "$PAGING_DIR" ] && command -v python3 >/dev/null 2>&1; then
			INSTALLED=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["version"])' \
				"$PAGING_DIR/package.json" 2>/dev/null)
			LOCKED=$(python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["entries"][0]["resolved"]["installed_version"])' \
				"${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/packages.lock.json" 2>/dev/null)
			if [ -n "$INSTALLED" ] && [ -n "$LOCKED" ] && [ "$INSTALLED" != "$LOCKED" ]; then
				printf 'warning: context-paging %s is installed but the lock pins %s; rust-pi will refuse to load it.\n' \
					"$INSTALLED" "$LOCKED" >&2
				printf 'fix:     rust-pi remove "npm:%s" && rust-pi install "npm:%s@%s"\n' \
					"$RUST_PI_PKG" "$RUST_PI_PKG" "$PAGING_PIN" >&2
			fi
		fi
	fi
	# Silence the host's cosmetic "Unrecognised setting: contextPaging" warning;
	# every other warn/error target stays visible.
	CMD=(env RUST_LOG="${RUST_LOG:-warn,pi::settings=error,fsqlite_core=error}" rust-pi --provider "$PROVIDER" --model "$MODEL")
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
