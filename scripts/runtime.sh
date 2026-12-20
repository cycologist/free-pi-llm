#!/usr/bin/env bash
# Switch Qwen4 between supported runtime modes without editing configs by hand:
#
#   llamacpp  -> llama.cpp Vulkan, integrated GPU or Thunderbolt/USB4 eGPU
#   shifter   -> shifter-780m Vulkan engine (SHI4), variant chris or swift
#   auto      -> eGPU/CUDA present: llama.cpp; integrated only: llama.cpp
#
# The selection is written to runtime.env and start-active.sh.
set -euo pipefail

VERSION="1.2.0"
DATA_DIR="${FREE_PI_DATA:-$HOME/.local/share/free-pi-llm}"
LOG_FILE="$DATA_DIR/server-active.log"
PID_FILE="$DATA_DIR/server-active.pid"
ACTION="status"
RUNTIME_ARG=""
AGENT="pi"
FOREGROUND="0"
NO_START="0"
KEEP="0"
DRY_RUN="0"
QUIET="0"
FORCE="0"
NO_CONFIG="0"
LLAMA_PORT="${FREE_PI_LLAMA_PORT:-8080}"
SHIFTER_PORT="${FREE_PI_SHIFTER_PORT:-8081}"
SHIFTER_VARIANT="${FREE_PI_SHIFTER_VARIANT:-chris}"
SHIFTER_VARIANT_GIVEN="0"
START_TIMEOUT="${FREE_PI_START_TIMEOUT:-420}"
FREE_PI_LLAMA_DEVICE="${FREE_PI_LLAMA_DEVICE:-}"
FREE_PI_LLAMA_TENSOR_SPLIT="${FREE_PI_LLAMA_TENSOR_SPLIT:-}"
FREE_PI_LLAMA_SPLIT_MODE="${FREE_PI_LLAMA_SPLIT_MODE:-}"
FREE_PI_LLAMA_MAIN_GPU="${FREE_PI_LLAMA_MAIN_GPU:-}"
PORT_GIVEN="0"

say()  { [ "$QUIET" = "1" ] || printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
run_with_timeout() {
  local secs="$1"
  shift
  if have timeout; then timeout "$secs" "$@"; else "$@"; fi
}

usage() {
  cat <<'USAGE'
runtime.sh — switch Qwen4 between supported runtime modes

Usage:
  ./scripts/runtime.sh status
  ./scripts/runtime.sh select auto|llamacpp|shifter [--dry-run]
  ./scripts/runtime.sh select shifter --shifter-model chris|swift
  ./scripts/runtime.sh start [--foreground]
  ./scripts/runtime.sh stop [--force]
  ./scripts/runtime.sh run [--runtime auto|llamacpp|shifter] [--agent NAME]
                           [--no-start] [--keep] [--] [agent args...]

Options:
  --data-dir DIR       runtime data directory (default: ~/.local/share/free-pi-llm)
  --llama-port N       llama.cpp port (default: 8080)
  --shifter-port N     Shifter port (default: 8081)
  --shifter-model NAME Shifter checkpoint: chris (default) or swift
  --shifter-variant    alias for --shifter-model
  --device LIST        llama.cpp devices, e.g. CUDA0,CUDA1 or Vulkan0,Vulkan1
  --tensor-split LIST  layer proportions for multiple devices, e.g. 1,2 or 6,1
  --split-mode MODE    layer (default), row, tensor, or none
  --main-gpu N         main Vulkan device index
  --runtime NAME       select/override runtime for run
  --agent NAME         pi (reference, default), pi-rust (yannelli/pi-rust),
                       omp, opencode_rust, opencode
  --no-start           do not start a server in run mode
  --keep               leave a server started by run mode running
  --foreground         exec the server instead of backgrounding it
  --dry-run            print the planned selection; change nothing
  --force              stop a listener even if it does not look like an LLM
  --quiet              suppress status chatter
  --no-config          do not update ~/.pi/agent/models.json
  -h, --help           this help

Auto rule:
  * NVIDIA CUDA devices detected -> llama.cpp CUDA, all GPUs with auto split
  * eGPU / second discrete GPU detected -> llama.cpp Vulkan
  * with iGPU + eGPU, both are used with an automatic layer split
  * integrated 780M only -> llama.cpp
  * select shifter explicitly for the 780M SHI4 engine:
      runtime.sh select shifter --shifter-model chris|swift
  * override at any time with: runtime.sh select llamacpp|shifter

Models are never downloaded by this script. It only starts a server against
the files already in ~/.local/share/free-pi-llm/models/.

Examples:
  ./scripts/runtime.sh select auto
  ./scripts/runtime.sh start
  ./scripts/runtime.sh run
  ./scripts/runtime.sh run --agent pi-rust
  ./scripts/runtime.sh run --agent pi-rust -- --no-session
  ./scripts/runtime.sh select llamacpp --device CUDA0,CUDA1
  ./scripts/runtime.sh select llamacpp --device Vulkan0
  ./scripts/runtime.sh select llamacpp --device Vulkan0,Vulkan1 --tensor-split 6,1
  ./scripts/runtime.sh select shifter --shifter-model chris
  ./scripts/runtime.sh select shifter --shifter-model swift
  ./scripts/runtime.sh stop
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    status) ACTION="status"; shift ;;
    select|use) ACTION="select"; shift; RUNTIME_ARG="${1:-}"; [ "$#" -gt 0 ] && shift ;;
    start) ACTION="start"; shift ;;
    stop) ACTION="stop"; shift ;;
    run) ACTION="run"; shift ;;
    --data-dir) DATA_DIR="${2:-}"; shift 2 ;;
    --llama-port) LLAMA_PORT="${2:-}"; PORT_GIVEN="1"; shift 2 ;;
    --shifter-port) SHIFTER_PORT="${2:-}"; shift 2 ;;
    --shifter-model|--shifter-variant) SHIFTER_VARIANT="${2:-}"; SHIFTER_VARIANT_GIVEN="1"; shift 2 ;;
    --device) FREE_PI_LLAMA_DEVICE="${2:-}"; shift 2 ;;
    --tensor-split) FREE_PI_LLAMA_TENSOR_SPLIT="${2:-}"; shift 2 ;;
    --split-mode) FREE_PI_LLAMA_SPLIT_MODE="${2:-}"; shift 2 ;;
    --main-gpu) FREE_PI_LLAMA_MAIN_GPU="${2:-}"; shift 2 ;;
    --runtime) RUNTIME_ARG="${2:-}"; shift 2 ;;
    --agent) AGENT="${2:-}"; shift 2 ;;
    --no-start) NO_START="1"; shift ;;
    --keep) KEEP="1"; shift ;;
    --foreground) FOREGROUND="1"; shift ;;
    --dry-run) DRY_RUN="1"; shift ;;
    --force) FORCE="1"; shift ;;
    --quiet) QUIET="1"; shift ;;
    --no-config) NO_CONFIG="1"; shift ;;
    --) shift; break ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1 (use --help)" ;;
  esac
done
AGENT_ARGS=("$@")

# Recompute paths after --data-dir.
ENV_FILE="$DATA_DIR/runtime.env"
ACTIVE_START="$DATA_DIR/start-active.sh"
LLAMA_START="$DATA_DIR/start-llm.sh"
SHIFTER_START="$DATA_DIR/start-shifter.sh"
RUNTIME_FILE="$DATA_DIR/runtime"
LOG_FILE="$DATA_DIR/server-active.log"
PID_FILE="$DATA_DIR/server-active.pid"

# Keep the port recorded in runtime.env unless --llama-port overrides it;
# write_env runs on start/refresh and must not silently move the server.
if [ "$PORT_GIVEN" = "0" ] && [ -f "$ENV_FILE" ]; then
  RECORDED_RUNTIME="$(. "$ENV_FILE" >/dev/null 2>&1; printf '%s' "${FREE_PI_RUNTIME:-}")"
  if [ "$RECORDED_RUNTIME" = "llamacpp" ]; then
    RECORDED_PORT="$(. "$ENV_FILE" >/dev/null 2>&1; printf '%s' "${FREE_PI_LLAMA_PORT:-${FREE_PI_PORT:-}}")"
    case "$RECORDED_PORT" in
      ''|*[!0-9]*) ;;
      *) LLAMA_PORT="$RECORDED_PORT" ;;
    esac
  fi
fi

case "$LLAMA_PORT" in *[!0-9]*|"") die "--llama-port must be an integer" ;; esac
case "$SHIFTER_PORT" in *[!0-9]*|"") die "--shifter-port must be an integer" ;; esac
case "$SHIFTER_VARIANT" in chris|swift) ;; *) die "--shifter-model must be chris or swift" ;; esac
if [ "$SHIFTER_VARIANT_GIVEN" = "0" ] && [ -f "$ENV_FILE" ]; then
  RECORDED_SV="$(. "$ENV_FILE" >/dev/null 2>&1; printf '%s' "${FREE_PI_SHIFTER_VARIANT:-}")"
  case "$RECORDED_SV" in chris|swift) SHIFTER_VARIANT="$RECORDED_SV" ;; esac
fi

# ---------------------------------------------------------------- detection

IGPU_NAME=""
EGPU_NAME=""
HAS_IGPU="0"
HAS_EGPU="0"
IGPU_VULKAN=""
EGPU_VULKAN=""
HAS_NVIDIA="0"
HAS_CUDA="0"
CUDA_DEVICES=""
CUDA_DEVICE_MIB=""
CUDA_FREE_MIB=""
CUDA_AUTO_DEVICES=""

detect_cuda_devices() {
  [ "${FREE_PI_IGNORE_EGPU:-0}" = "1" ] && return 0
  [ "$(uname -s)" = "Linux" ] || return 0
  have nvidia-smi && HAS_NVIDIA="1"
  local bin out dev mib free_mib
  bin="${LLAMA_SERVER_BIN:-}"
  [ -n "$bin" ] || bin="$(command -v llama-server 2>/dev/null || true)"
  [ -n "$bin" ] && [ -x "$bin" ] || return 0
  out="$(run_with_timeout 8 "$bin" --list-devices 2>/dev/null || true)"
  while read -r dev mib free_mib; do
    [ -n "$dev" ] || continue
    case "$dev" in CUDA[0-9]*) ;; *) continue ;; esac
    CUDA_DEVICES="${CUDA_DEVICES:+$CUDA_DEVICES,}$dev"
    CUDA_DEVICE_MIB="${CUDA_DEVICE_MIB:+$CUDA_DEVICE_MIB,}$mib"
    CUDA_FREE_MIB="${CUDA_FREE_MIB:+$CUDA_FREE_MIB,}${free_mib:-$mib}"
    HAS_CUDA="1"
  done < <(printf '%s\n' "$out" | sed -nE 's/^[[:space:]]*(CUDA[0-9]+):.*\(([0-9]+) MiB, ([0-9]+) MiB free\).*/\1 \2 \3/p')
  if [ "$HAS_CUDA" = "1" ]; then
    HAS_NVIDIA="1"
    # Auto mode should skip GPUs that are substantially busy with other jobs.
    # Keep devices with at least half the free memory of the freest device.
    CUDA_AUTO_DEVICES="$(printf '%s\n%s\n' "$CUDA_DEVICES" "$CUDA_FREE_MIB" | awk -F, '
      NR==1 { for (i = 1; i <= NF; i++) dev[i] = $i }
      NR==2 { for (i = 1; i <= NF; i++) { free[i] = $i + 0; if (free[i] > mx) mx = free[i] } }
      END {
        thr = mx / 2
        out = ""
        for (i = 1; i <= length(dev); i++) {
          if (length(dev) == 1 || free[i] >= thr) {
            out = out (out == "" ? "" : ",") dev[i]
          }
        }
        print out
      }')"
    [ -n "$CUDA_AUTO_DEVICES" ] || CUDA_AUTO_DEVICES="$CUDA_DEVICES"
  fi
}

detect_gpu() {
  [ "${FREE_PI_IGNORE_EGPU:-0}" = "1" ] && return 0
  [ "$(uname -s)" = "Linux" ] || return 0
  have lspci || return 0
  while IFS= read -r line; do
    case "$line" in
      *VGA*|*3D*|*Display*)
        if printf '%s\n' "$line" | grep -qiE '1002:15bf|Radeon 780M|Phoenix'; then
          HAS_IGPU="1"
          IGPU_NAME="$line"
        else
          HAS_EGPU="1"
          EGPU_NAME="$line"
        fi
        ;;
    esac
  done < <(lspci -Dnn 2>/dev/null || true)
}

detect_vulkan_devices() {
  [ "$HAS_IGPU$HAS_EGPU" != "00" ] || return 0
  have vulkaninfo || return 0
  local idx name
  while IFS='|' read -r idx name; do
    [ -n "$idx" ] || continue
    if printf '%s' "$name" | grep -qiE '780M|Phoenix|Radeon 780M'; then
      [ -n "$IGPU_VULKAN" ] || IGPU_VULKAN="Vulkan$idx"
    else
      [ -n "$EGPU_VULKAN" ] || EGPU_VULKAN="Vulkan$idx"
    fi
  done < <(run_with_timeout 10 vulkaninfo --summary 2>/dev/null | awk '
    /GPU[0-9]+:/ { idx=$1; gsub(/[^0-9]/, "", idx) }
    /deviceName/ {
      name=$0
      sub(/^.*deviceName *= */, "", name)
      print idx "|" name
    }
  ' || true)
}

detect_gpu
detect_vulkan_devices
detect_cuda_devices

normalize_runtime_arg() {
  case "${1:-}" in
    shifter-chris) SHIFTER_VARIANT="chris"; SHIFTER_VARIANT_GIVEN="1"; set -- shifter ;;
    shifter-swift) SHIFTER_VARIANT="swift"; SHIFTER_VARIANT_GIVEN="1"; set -- shifter ;;
  esac
  printf '%s' "${1:-}"
}

effective_runtime() {
  case "${1:-auto}" in
    auto) printf 'llamacpp' ;;
    llama.cpp|llamacpp|llama|vulkan) printf 'llamacpp' ;;
    shifter|shifter-780m|shifter-chris|shifter-swift) printf 'shifter' ;;
    *) die "unknown runtime: $1 (auto|llamacpp|shifter)" ;;
  esac
}

selected_runtime() {
  if [ -f "$RUNTIME_FILE" ]; then
    tr -d '[:space:]' < "$RUNTIME_FILE"
  else
    printf 'auto'
  fi
}

runtime_settings() {
  case "${1:-llamacpp}" in
    shifter)
      printf 'shifter|shifter|qwen4-35b-a3b-shi4-%s|%s|%s\n' \
        "$SHIFTER_VARIANT" "$SHIFTER_PORT" "$SHIFTER_START" ;;
    *)
      printf 'llamacpp|llamacpp|qwen4-35b-a3b|%s|%s\n' "$LLAMA_PORT" "$LLAMA_START" ;;
  esac
}

device_for_llama() {
  if [ -n "$FREE_PI_LLAMA_DEVICE" ]; then
    printf '%s' "$FREE_PI_LLAMA_DEVICE"
  elif [ "$HAS_CUDA" = "1" ] && [ -n "$CUDA_AUTO_DEVICES" ]; then
    printf '%s' "$CUDA_AUTO_DEVICES"
  elif [ -n "$IGPU_VULKAN" ] && [ -n "$EGPU_VULKAN" ]; then
    printf '%s,%s' "$IGPU_VULKAN" "$EGPU_VULKAN"
  elif [ -n "$EGPU_VULKAN" ]; then
    printf '%s' "$EGPU_VULKAN"
  elif [ -n "$IGPU_VULKAN" ]; then
    printf '%s' "$IGPU_VULKAN"
  fi
}

auto_tensor_split() {
  local device="$1" bin out mibs="" d mib count
  case "$device" in *,*) ;; *) return 0 ;; esac
  bin="${LLAMA_SERVER_BIN:-}"
  [ -n "$bin" ] || bin="$(command -v llama-server 2>/dev/null || true)"
  [ -n "$bin" ] && [ -x "$bin" ] || return 0
  out="$(run_with_timeout 8 "$bin" --list-devices 2>/dev/null || true)"
  local old_ifs="$IFS"
  IFS=','
  for d in $device; do
    d="${d//[[:space:]]/}"
    [ -n "$d" ] || continue
    mib="$(printf '%s\n' "$out" | sed -nE "s/^[[:space:]]*${d}:.*\([0-9]+ MiB, ([0-9]+) MiB free\).*/\1/p" | head -1)"
    case "$mib" in ''|*[!0-9]*) IFS="$old_ifs"; return 0 ;; esac
    [ "$mib" -gt 0 ] || { IFS="$old_ifs"; return 0; }
    mibs="${mibs:+$mibs }$mib"
  done
  IFS="$old_ifs"
  count="$(printf '%s\n' $mibs | wc -l | tr -d ' ')"
  [ "$count" -ge 2 ] || return 0
  printf '%s\n' $mibs | awk 'BEGIN{mn=1e18} {a[NR]=$1; if ($1<mn) mn=$1} END{r=""; for(i=1;i<=NR;i++){v=int(a[i]/mn+0.5); if(v<1)v=1; r=r (i>1?",":"") v}; printf "%s", r}'
}

llama_list_bin() {
  local bin="${LLAMA_SERVER_BIN:-}"
  [ -n "$bin" ] || bin="$(command -v llama-server 2>/dev/null || true)"
  [ -n "$bin" ] && [ -x "$bin" ] && printf '%s' "$bin"
}

# Vulkan devices the driver enumerates *right now*. A powered-off eGPU is not
# listed, even though runtime.env may still remember it.
live_vulkan_indices() {
  local bin out
  bin="$(llama_list_bin)" || true
  [ -n "$bin" ] || return 0
  out="$(run_with_timeout 8 "$bin" --list-devices 2>/dev/null || true)"
  printf '%s\n' "$out" | sed -nE 's/^[[:space:]]*((Vulkan|CUDA)[0-9]+):.*$/\1/p'
}

# Drop device indices that are not enumerated. Prints the remaining comma list.
prune_llama_devices() {
  local list="$1" live kept="" removed="" dev first family
  [ -n "$list" ] || return 0
  live="$(live_vulkan_indices | tr '\n' ' ')"
  # No enumeration (old llama.cpp without --list-devices): keep the list as-is.
  [ -n "${live// /}" ] || { printf '%s' "$list"; return 0; }
  # Only prune against devices of the same backend family (CUDA vs Vulkan).
  first="${list%%,*}"
  first="${first//[[:space:]]/}"
  family="$(printf '%s' "$first" | sed -E 's/[0-9]+$//')"
  case "$live" in
    *"${family}"[0-9]*) ;;
    *) printf '%s' "$list"; return 0 ;;
  esac
  local IFS=','
  for dev in $list; do
    dev="${dev//[[:space:]]/}"
    [ -n "$dev" ] || continue
    case " $live " in
      *" $dev "*) kept="${kept:+$kept,}$dev" ;;
      *) removed="${removed:+$removed,}$dev" ;;
    esac
  done
  unset IFS
  if [ -n "$removed" ] && [ "${PRUNE_QUIET:-0}" != "1" ]; then
    warn "ignoring device(s) not enumerated now: $removed (eGPU/GPU powered off or detached?)"
  fi
  printf '%s' "$kept"
}

tensor_split_for_llama() {
  local device="$1" split
  case "$device" in
    *,*) ;;
    *)
      if [ -n "$FREE_PI_LLAMA_TENSOR_SPLIT" ]; then
        warn "ignoring tensor split ${FREE_PI_LLAMA_TENSOR_SPLIT}: only one Vulkan device is live"
      fi
      return 0
      ;;
  esac
  if [ -n "$FREE_PI_LLAMA_TENSOR_SPLIT" ]; then
    printf '%s' "$FREE_PI_LLAMA_TENSOR_SPLIT"
    return 0
  fi
  split="$(auto_tensor_split "$device")"
  if [ -z "$split" ]; then
    case "$device" in CUDA*) split="1,1" ;; *) split="6,1" ;; esac
  fi
  printf '%s' "$split"
}

# ---------------------------------------------------------------- config

write_env() {
  local requested="$1" resolved="$2" forced_explicit="${3:-}" provider model port start device split mode main explicit
  IFS='|' read -r _ provider model port start <<< "$(runtime_settings "$resolved")"
  device=""
  explicit="$([ -n "$FREE_PI_LLAMA_DEVICE" ] && printf 1 || printf 0)"
  [ -n "$forced_explicit" ] && explicit="$forced_explicit"
  split=""
  mode=""
  main=""
  if [ "$resolved" = "llamacpp" ]; then
    device="$(device_for_llama)"
    [ -z "$device" ] || device="$(prune_llama_devices "$device")"
    split="$(tensor_split_for_llama "$device")"
    mode="${FREE_PI_LLAMA_SPLIT_MODE:-layer}"
    main="${FREE_PI_LLAMA_MAIN_GPU:-}"
  fi
  if [ "$resolved" = "llamacpp" ] && [ "$HAS_EGPU" = "1" ] && [ "$HAS_CUDA" != "1" ] && [ -z "$device" ]; then
    warn "eGPU detected but no GPU device index; set FREE_PI_LLAMA_DEVICE=CUDA0 or VulkanN to choose devices explicitly"
  fi
  if [ "$DRY_RUN" = "1" ]; then
    say "would select: $requested (resolved: $resolved)"
    say "  provider: $provider"
    say "  model:    $model"
    say "  baseUrl:  http://127.0.0.1:$port/v1"
    say "  start:    $start"
    [ -n "$device" ] && say "  device:   $device"
    [ -n "$split" ] && say "  split:    $split"
    [ -n "$mode" ] && say "  mode:     $mode"
    [ -n "$main" ] && say "  main-gpu: $main"
    return 0
  fi
  mkdir -p "$DATA_DIR"
  printf '%s\n' "$requested" > "$RUNTIME_FILE"
  {
    printf '# generated by free-pi-llm runtime.sh\n'
    printf 'export FREE_PI_RUNTIME_SELECTION="%s"\n' "$requested"
    printf 'export FREE_PI_RUNTIME="%s"\n' "$resolved"
    printf 'export FREE_PI_PROVIDER="%s"\n' "$provider"
    printf 'export FREE_PI_MODEL_ID="%s"\n' "$model"
    printf 'export FREE_PI_PORT="%s"\n' "$port"
    printf 'export PORT="%s"\n' "$port"
    printf 'export FREE_PI_BASE_URL="http://127.0.0.1:%s/v1"\n' "$port"
    printf 'export FREE_PI_START_SCRIPT="%s"\n' "$start"
    printf 'export FREE_PI_LLAMA_PORT="%s"\n' "$LLAMA_PORT"
    printf 'export FREE_PI_SHIFTER_PORT="%s"\n' "$SHIFTER_PORT"
    printf 'export FREE_PI_SHIFTER_VARIANT="%s"\n' "$SHIFTER_VARIANT"
    printf 'export SHIFTER_VARIANT="%s"\n' "$SHIFTER_VARIANT"
    printf 'export FREE_PI_EGPU="%s"\n' "$HAS_EGPU"
    printf 'export FREE_PI_IGPU="%s"\n' "$HAS_IGPU"
    printf 'export FREE_PI_NVIDIA="%s"\n' "$HAS_NVIDIA"
    printf 'export FREE_PI_CUDA="%s"\n' "$HAS_CUDA"
    printf 'export FREE_PI_CUDA_DEVICES="%s"\n' "$CUDA_DEVICES"
    printf 'export FREE_PI_LLAMA_DEVICE_EXPLICIT="%s"\n' "$explicit"
    [ -n "$device" ] && printf 'export LLAMA_DEVICE="%s"\n' "$device"
    [ -n "$split" ] && printf 'export LLAMA_TENSOR_SPLIT="%s"\n' "$split"
    [ -n "$mode" ] && printf 'export LLAMA_SPLIT_MODE="%s"\n' "$mode"
    [ -n "$main" ] && printf 'export LLAMA_MAIN_GPU="%s"\n' "$main"
  } > "$ENV_FILE"
  cat > "$ACTIVE_START" <<ACTIVE
#!/usr/bin/env bash
set -euo pipefail
. "$ENV_FILE"
exec "\$FREE_PI_START_SCRIPT" "\$@"
ACTIVE
  chmod +x "$ACTIVE_START"
  [ "$QUIET" = "1" ] || {
    say "selected: $requested (resolved: $resolved)"
    say "provider: $provider"
    say "model:    $model"
    say "baseUrl:  http://127.0.0.1:$port/v1"
    say "start:    $ACTIVE_START"
    if [ -n "$device" ]; then say "device:   $device"; fi
    if [ -n "$split" ]; then say "split:    $split"; fi
    if [ -n "$mode" ]; then say "mode:     $mode"; fi
  }
}

ensure_pi_provider() {
  local provider="$1" model="$2" port="$3" cfg
  have python3 || { warn "python3 missing; cannot update agent models.json"; return 0; }
  for cfg in "$HOME/.pi/agent/models.json" "$HOME/.omp/agent/models.json"; do
    [ -f "$cfg" ] || continue
    python3 - "$cfg" "$provider" "$model" "$port" <<'PY'
import json, sys
path, provider, model, port = sys.argv[1:5]
try:
    with open(path, encoding="utf-8") as fh:
        data = json.load(fh)
except Exception:
    raise SystemExit(0)
providers = data.setdefault("providers", {})
p = providers.setdefault(provider, {})
p.setdefault("api", "openai-completions")
p.setdefault("apiKey", "local")
p["baseUrl"] = f"http://127.0.0.1:{port}/v1"
models = p.setdefault("models", [])
for m in models:
    if m.get("id") == model:
        break
else:
    models.append({"id": model, "name": "Qwen4-35B-A3B (local)", "contextWindow": 131072, "maxTokens": 8192})
with open(path, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
    fh.write("\n")
PY
  done
}
# ---------------------------------------------------------------- process

port_from_env() {
  [ -f "$ENV_FILE" ] || { printf '%s' "$LLAMA_PORT"; return; }
  # shellcheck disable=SC1090
  . "$ENV_FILE"
  printf '%s' "${FREE_PI_PORT:-$LLAMA_PORT}"
}

health_url() {
  printf 'http://127.0.0.1:%s/health' "$(port_from_env)"
}

is_healthy() {
  have curl || return 1
  curl -fsS --max-time 2 "$(health_url)" >/dev/null 2>&1
}

listener_pids() {
  local port="$1"
  if have lsof; then
    lsof -t -iTCP:"$port" -sTCP:LISTEN 2>/dev/null || true
  elif have fuser; then
    fuser -n tcp "$port" 2>/dev/null || true
  elif have ss; then
    ss -ltnp 2>/dev/null | awk -v p=":$port" '$4 ~ p { if (match($0, /pid=[0-9]+/)) print substr($0, RSTART + 4, RLENGTH - 4) }'
  fi
}

stop_active() {
  local port pids pid cmd i
  port="$(port_from_env)"
  pids="$(listener_pids "$port" | tr '\n' ' ')"
  [ -n "${pids// /}" ] || { say "no listener on port $port"; return 0; }
  for pid in $pids; do
    [ -n "$pid" ] || continue
    if [ -r "/proc/$pid/cmdline" ]; then
      cmd="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)"
    else
      cmd="$(ps -p "$pid" -o command= 2>/dev/null || true)"
    fi
    case "$cmd" in
      *llama*|*serve.py*|*mlx_lm*) ;;
      *)
        [ "$FORCE" = "1" ] || die "port $port is held by an unrecognized process (pid $pid); use --force to stop it"
        ;;
    esac
    say "stopping pid $pid on port $port"
    kill "$pid" 2>/dev/null || true
  done
  i=0
  while [ "$i" -lt 30 ]; do
    pids="$(listener_pids "$port" | tr '\n' ' ')"
    [ -z "${pids// /}" ] && return 0
    sleep 1
    i=$((i + 1))
  done
  warn "listener on port $port did not stop within 30s"
}

refresh_runtime() {
  local requested resolved current
  requested="$(selected_runtime)"
  [ "$requested" = "auto" ] || return 0
  resolved="$(effective_runtime auto)"
  current=""
  [ -f "$ENV_FILE" ] && current="$(. "$ENV_FILE"; printf '%s' "${FREE_PI_RUNTIME:-}")"
  [ "$current" = "$resolved" ] || write_env auto "$resolved"
}

# runtime.env records the device list from the last select. If the dock was
# powered off/detached since then, the recorded Vulkan index no longer exists
# and llama.cpp would fail (or silently fall back). Re-check before starting.
revalidate_devices() {
  local recorded requested resolved pruned saved original explicit
  [ -f "$ENV_FILE" ] || return 0
  # shellcheck disable=SC1090
  . "$ENV_FILE"
  [ "${FREE_PI_RUNTIME:-}" = "llamacpp" ] || return 0
  recorded="${LLAMA_DEVICE:-}"
  [ -n "$recorded" ] || return 0
  pruned="$(prune_llama_devices "$recorded")"
  [ "$pruned" = "$recorded" ] && return 0
  requested="$(selected_runtime)"
  resolved="$(effective_runtime "$requested")"
  explicit="${FREE_PI_LLAMA_DEVICE_EXPLICIT:-0}"
  original="$FREE_PI_LLAMA_DEVICE"
  FREE_PI_LLAMA_DEVICE="$pruned"
  saved="$QUIET"
  QUIET="1"
  PRUNE_QUIET="1"
  write_env "$requested" "$resolved" "$explicit"
  PRUNE_QUIET="0"
  QUIET="$saved"
  FREE_PI_LLAMA_DEVICE="$original"
  warn "runtime.env updated: LLAMA_DEVICE is now ${pruned:-auto-detected}"
}

start_active() {
  local i
  [ -f "$ENV_FILE" ] || die "no runtime selected; run: $0 select auto"
  refresh_runtime
  revalidate_devices
  if is_healthy; then
    say "already healthy: $(health_url)"
    return 0
  fi
  [ -x "$ACTIVE_START" ] || die "missing start script: $ACTIVE_START"
  if [ "$FOREGROUND" = "1" ]; then
    exec "$ACTIVE_START"
  fi
  mkdir -p "$DATA_DIR"
  say "starting $(. "$ENV_FILE"; printf '%s' "$FREE_PI_RUNTIME") on $(health_url)"
  nohup "$ACTIVE_START" >"$LOG_FILE" 2>&1 &
  echo "$!" > "$PID_FILE"
  i=0
  while [ "$i" -lt "$START_TIMEOUT" ]; do
    if is_healthy; then
      say "ready: $(health_url) (log: $LOG_FILE)"
      return 0
    fi
    sleep 2
    i=$((i + 2))
  done
  warn "server did not become healthy within ${START_TIMEOUT}s; tail of $LOG_FILE:"
  tail -30 "$LOG_FILE" >&2 || true
  return 1
}

# ---------------------------------------------------------------- actions

case "$ACTION" in
  status)
    SEL="$(selected_runtime)"
    EFF="$(effective_runtime "$SEL")"
    say "free-pi-llm runtime $VERSION"
    say "data:       $DATA_DIR"
    say "selected:   $SEL"
    say "effective:  $EFF"
    say "iGPU:       ${IGPU_NAME:-not detected}"
    say "eGPU:       ${EGPU_NAME:-not detected}"
    say "NVIDIA:     $([ "$HAS_NVIDIA" = "1" ] && echo yes || echo not detected)"
    [ -n "$CUDA_DEVICES" ] && say "CUDA:       $CUDA_DEVICES"
    [ -n "$IGPU_VULKAN" ] && say "iGPU Vulkan:$IGPU_VULKAN"
    [ -n "$EGPU_VULKAN" ] && say "eGPU Vulkan:$EGPU_VULKAN"
    say "llama.cpp:  $([ -x "$LLAMA_START" ] && echo yes || echo no) ($LLAMA_START)"
    say "shifter:    $([ -x "$SHIFTER_START" ] && echo yes || echo no) ($SHIFTER_START, variant ${SHIFTER_VARIANT})"
    PI_RUST_SHOWN="$(command -v pi-rust 2>/dev/null || true)"
    if [ -z "$PI_RUST_SHOWN" ] && [ -x "${DATA_DIR}/pi-rust/bin/pi" ]; then
      PI_RUST_SHOWN="${DATA_DIR}/pi-rust/bin/pi"
    fi
    if [ -n "$PI_RUST_SHOWN" ]; then
      say "pi-rust:    yes ($PI_RUST_SHOWN)"
    else
      say "pi-rust:    no"
    fi
    if [ -f "$ENV_FILE" ]; then
      say "provider:   $(. "$ENV_FILE"; printf '%s' "$FREE_PI_PROVIDER")"
      say "model:      $(. "$ENV_FILE"; printf '%s' "$FREE_PI_MODEL_ID")"
      say "baseUrl:    $(. "$ENV_FILE"; printf '%s' "$FREE_PI_BASE_URL")"
      DEVICE_SHOWN="$(. "$ENV_FILE"; printf '%s' "${LLAMA_DEVICE:-}")"
      if [ -n "$DEVICE_SHOWN" ]; then
        LIVE_DEVICES="$(live_vulkan_indices | tr '\n' ' ')"
        STALE_DEVICES=""
        if [ -n "${LIVE_DEVICES// /}" ]; then
          for d in ${DEVICE_SHOWN//,/ }; do
            case " $LIVE_DEVICES " in
              *" $d "*) ;;
              *) STALE_DEVICES="${STALE_DEVICES:+$STALE_DEVICES,}$d" ;;
            esac
          done
        fi
        if [ -n "$STALE_DEVICES" ]; then
          say "device:     $DEVICE_SHOWN (stale: $STALE_DEVICES not enumerated)"
        else
          say "device:     $DEVICE_SHOWN"
        fi
      fi
      SPLIT_SHOWN="$(. "$ENV_FILE"; printf '%s' "${LLAMA_TENSOR_SPLIT:-}")"
      if [ -n "$SPLIT_SHOWN" ]; then say "split:      $SPLIT_SHOWN"; fi
      say "health:     $(is_healthy && echo ok || echo down)"
    else
      say "health:     not configured"
    fi
    if [ -r /sys/module/ttm/parameters/pages_limit ]; then
      P="$(cat /sys/module/ttm/parameters/pages_limit)"
      say "GTT cap:    $((P * 4096 / 1073741824)) GiB"
    fi
    ;;

  select)
    [ -n "$RUNTIME_ARG" ] || die "select needs auto|llamacpp|shifter"
    RUNTIME_ARG="$(normalize_runtime_arg "$RUNTIME_ARG")"
    RESOLVED="$(effective_runtime "$RUNTIME_ARG")"
    if [ "$RESOLVED" = "llamacpp" ] && [ ! -x "$LLAMA_START" ]; then
      die "llama.cpp start script is missing: $LLAMA_START"
    fi
    if [ "$RESOLVED" = "shifter" ] && [ ! -x "$SHIFTER_START" ]; then
      die "Shifter start script is missing: $SHIFTER_START (run scripts/install-shifter.sh)"
    fi
    write_env "$RUNTIME_ARG" "$RESOLVED"
    if [ "$DRY_RUN" = "0" ]; then
      IFS='|' read -r _ provider model port _ <<< "$(runtime_settings "$RESOLVED")"
      if [ "$NO_CONFIG" = "0" ]; then
        ensure_pi_provider "$provider" "$model" "$port"
      fi
      say ""
      say "Next:"
      say "  source \"$ENV_FILE\""
      say "  \"$ACTIVE_START\"          # starts $RESOLVED on port $port"
      say "  ./scripts/runtime.sh run"
      say "  ./scripts/runtime.sh run --agent pi-rust"
    fi
    ;;

  start)
    start_active
    ;;

  stop)
    stop_active
    ;;

  run)
    if [ -n "$RUNTIME_ARG" ]; then
      RUNTIME_ARG="$(normalize_runtime_arg "$RUNTIME_ARG")"
      RESOLVED="$(effective_runtime "$RUNTIME_ARG")"
      write_env "$RUNTIME_ARG" "$RESOLVED"
    elif [ ! -f "$ENV_FILE" ]; then
      RESOLVED="$(effective_runtime auto)"
      write_env auto "$RESOLVED"
    else
      refresh_runtime
    fi
    STARTED="0"
    if [ "$NO_START" = "0" ]; then
      if ! is_healthy; then
        start_active
        STARTED="1"
      fi
    fi
    # shellcheck disable=SC1090
    . "$ENV_FILE"
    case "$AGENT" in
      pi|reference|pi-ts) AGENT_FAMILY="pi"; AGENT_CMD="${PI_BIN:-pi}" ;;
      pi-rust|pi_rust_parity|parity|yannelli) AGENT_FAMILY="pi_rust_parity"; AGENT_CMD="${PI_RUST_BIN:-pi-rust}" ;;
      omp|oh-my-pi) AGENT_FAMILY="omp"; AGENT_CMD="${OMP_BIN:-omp}" ;;
      opencode_rust|opencode-rust) AGENT_FAMILY="opencode_rust"; AGENT_CMD="${OPENCODE_RUST_BIN:-opencode-rust}" ;;
      opencode) AGENT_FAMILY="opencode"; AGENT_CMD="${OPENCODE_BIN:-opencode}" ;;
      *) die "unknown agent: $AGENT" ;;
    esac
    if [ "$AGENT_FAMILY" = "pi" ] && ! have "$AGENT_CMD" && [ -x "$HOME/.pi/agent/bin/pi" ]; then
      AGENT_CMD="$HOME/.pi/agent/bin/pi"
    fi
    if [ "$AGENT_FAMILY" = "pi_rust_parity" ] && ! have "$AGENT_CMD"; then
      for candidate in "$HOME/.local/bin/pi-rust" "$DATA_DIR/pi-rust/bin/pi"; do
        if [ -x "$candidate" ]; then AGENT_CMD="$candidate"; break; fi
      done
    fi
    have "$AGENT_CMD" || die "agent command not found: $AGENT_CMD (set PI_BIN/PI_RUST_BIN/OMP_BIN/...)"
    case "$AGENT_FAMILY" in
      pi|pi_rust_parity) set -- --provider "$FREE_PI_PROVIDER" --model "$FREE_PI_MODEL_ID" "${AGENT_ARGS[@]}" ;;
      *) set -- "${AGENT_ARGS[@]}" ;;
    esac
    set +e
    "$AGENT_CMD" "$@"
    rc=$?
    set -e
    if [ "$STARTED" = "1" ] && [ "$KEEP" = "0" ]; then
      stop_active
    fi
    exit "$rc"
    ;;
esac
