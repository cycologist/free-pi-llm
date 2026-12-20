#!/usr/bin/env bash
# Interactive launcher for the local Qwen4 server and Pi agents.
#
#   ./scripts/mypi.sh
#
# It reports whether the local model server is running, then asks whether to
# use it, replace it, or stop it and exit. Otherwise it starts a fresh server,
# then asks which agent to launch: the reference pi, or pi-rust
# (yannelli/pi-rust). Both use the shared ~/.pi/agent setup and
# context-paging 0.4.0.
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
CUDA_LIVE=""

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

detect_cuda_devices() {
	CUDA_LIVE=""
	[ -n "$LLAMA_LIST_BIN" ] && [ -x "$LLAMA_LIST_BIN" ] || return 0
	local line dev name
	while IFS= read -r line; do
		case "$line" in *CUDA[0-9]*:*) ;; *) continue ;; esac
		dev="${line%%:*}"
		dev="${dev//[[:space:]]/}"
		case "$dev" in CUDA[0-9]*) ;; *) continue ;; esac
		name="${line#*: }"
		name="${name%% (*}"
		CUDA_LIVE="${CUDA_LIVE:+$CUDA_LIVE, }$dev${name:+ ($name)}"
	done < <(list_devices)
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
printf '  model:  %s / %s\n' "$PROVIDER" "$MODEL"
if healthy; then
	printf '  status: running\n\n'
else
	printf '  status: not running\n\n'
fi

STARTED=0

# Load Shifter companion paths when installed, so the launcher can list
# checkpoints that actually exist on disk.
if [ -f "$DATA_DIR/shifter-env.sh" ]; then
	# shellcheck disable=SC1090
	. "$DATA_DIR/shifter-env.sh"
fi
SHIFTER_START="$DATA_DIR/start-shifter.sh"
SHIFTER_CHRIS_MODEL="${SHIFTER_CHRIS_MODEL:-$DATA_DIR/models/qwen4-shifter/chris/Qwen4-35B-A3B-SHI4.gguf}"
SHIFTER_SWIFT_MODEL="${SHIFTER_SWIFT_MODEL:-$DATA_DIR/models/qwen4-shifter/swift/Swift-Qwen4-35B-A3B-SHI4.gguf}"

has_chris() {
	[ -x "$SHIFTER_START" ] && [ -f "$SHIFTER_CHRIS_MODEL" ]
}
has_swift() {
	[ -x "$SHIFTER_START" ] && [ -f "$SHIFTER_SWIFT_MODEL" ]
}

select_llama() {
	# Detection is intentionally deferred until a llama.cpp server is needed.
	detect_cuda_devices
	if [ -n "$CUDA_LIVE" ]; then
		printf 'Detected NVIDIA CUDA devices: %s.\n' "$CUDA_LIVE"
	else
		detect_vulkan_pair
	fi
	if [ -n "$CUDA_LIVE" ]; then
		# runtime.sh auto-selects all CUDA devices with a memory-proportional split.
		"$RUNTIME" select llamacpp --quiet
	elif [ -n "$IGPU_DEV" ] && [ -n "$EGPU_DEV" ]; then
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
	else
		"$RUNTIME" select llamacpp --quiet
	fi
}

# Pick which local model/runtime to start, then start it via runtime.sh.
choose_and_start() {
	local options=("llamacpp") labels=("llama.cpp (current start-llm.sh model)") choice i
	if has_chris; then
		options+=("shifter-chris")
		labels+=("Shifter SHI4 — chrisjaustin (SHI4 + SQ6 head)")
	fi
	if has_swift; then
		options+=("shifter-swift")
		labels+=("Shifter SHI4 — Swift (luispabon community checkpoint)")
	fi

	if [ "${#options[@]}" -eq 1 ]; then
		select_llama
	else
		printf '\nWhich model should run?\n' >&2
		for i in "${!options[@]}"; do
			printf '  %d) %s\n' "$((i + 1))" "${labels[$i]}" >&2
		done
		while true; do
			printf 'Choice [1-%d]: ' "${#options[@]}" >&2
			IFS= read -r choice || exit 1
			case "$choice" in
				''|*[!0-9]*) printf 'Please choose a number.\n' >&2 ;;
				*)
					if [ "$choice" -ge 1 ] && [ "$choice" -le "${#options[@]}" ]; then
						choice="${options[$((choice - 1))]}"
						break
					fi
					printf 'Please choose 1-%d.\n' "${#options[@]}" >&2
					;;
			esac
		done
		case "$choice" in
			llamacpp) select_llama ;;
			shifter-chris) "$RUNTIME" select shifter --shifter-model chris --quiet ;;
			shifter-swift) "$RUNTIME" select shifter --shifter-model swift --quiet ;;
		esac
	fi

	"$RUNTIME" start
	STARTED=1
	load_runtime_env
}

if healthy; then
	cat >&2 <<'RUNNING_MENU'
The local model server is already running. What should the launcher do?
  1) Use the running server
  2) Stop the running server and start a fresh one
  3) Stop the running server and exit
RUNNING_MENU
	while true; do
		printf 'Choice [1/2/3]: ' >&2
		IFS= read -r choice || exit 0
		case "$choice" in
			1) break ;;
			2)
				"$RUNTIME" stop
				choose_and_start
				break
				;;
			3)
				"$RUNTIME" stop
				printf 'Server stopped.\n' >&2
				exit 0
				;;
			*) printf 'Please choose 1, 2 or 3.\n' >&2 ;;
		esac
	done
else
	choose_and_start
fi

cat >&2 <<'MENU'

Which agent?
  1) pi       regular Pi (reference)
  2) pi-rust  yannelli/pi-rust (Rust port, same extensions and settings)
MENU

AGENT=""
while true; do
	printf 'Choice [1/2]: ' >&2
	IFS= read -r choice || exit 1
	case "$choice" in
		1|pi|Pi) AGENT="pi"; break ;;
		2|pi-rust|pirust|parity|rust) AGENT="pi-rust"; break ;;
		*) printf 'Please choose 1 or 2.\n' >&2 ;;
	esac
done

if [ "$AGENT" = "pi" ]; then
	have pi || die "pi not found in PATH"
	CMD=(pi --provider "$PROVIDER" --model "$MODEL")
else
	PI_RUST_BIN="$(command -v pi-rust 2>/dev/null || true)"
	[ -n "$PI_RUST_BIN" ] || {
		[ -x "$DATA_DIR/pi-rust/bin/pi" ] && PI_RUST_BIN="$DATA_DIR/pi-rust/bin/pi"
	}
	[ -n "$PI_RUST_BIN" ] || die "pi-rust not found (install with: ./scripts/install.sh --agent pi-rust)"
	# pi-rust is a 1:1 port of upstream pi: same ~/.pi/agent setup, TypeScript
	# extensions on embedded QuickJS, and it fires `context_with_system`, so
	# context-paging 0.4.0 runs unpatched.
	if ! "$PI_RUST_BIN" list 2>/dev/null | grep -q "$RUST_PI_PKG"; then
		printf 'warning: %s is not installed\n' "$RUST_PI_PKG" >&2
		printf 'warning: install it once with: pi-rust install "npm:%s@0.4.0"\n' "$RUST_PI_PKG" >&2
	fi
	CMD=("$PI_RUST_BIN" --provider "$PROVIDER" --model "$MODEL")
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
