#!/usr/bin/env bash
# Inspect the persistent Qwen4 model store. This script never downloads.
#
# Model files live under:
#   ${FREE_PI_DATA:-$HOME/.local/share/free-pi-llm}/models
#
# llama.cpp:  models/Qwen4-35B-A3B-GGUF/<variant>/
# Shifter:    models/qwen4-shifter/{chris,swift}/
set -euo pipefail

DATA_DIR="${FREE_PI_DATA:-$HOME/.local/share/free-pi-llm}"
ENV_FILE="$DATA_DIR/env.sh"
ACTION="status"
JSON="0"

say() { printf '%s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

usage() {
  cat <<'USAGE'
models.sh — inspect the persistent Qwen4 model store; it never downloads

Usage:
  ./scripts/models.sh status [--data-dir DIR]
  ./scripts/models.sh verify [--data-dir DIR]
  ./scripts/models.sh path

Model locations:
  ~/.local/share/free-pi-llm/models/Qwen4-35B-A3B-GGUF/  llama.cpp GGUF
  ~/.local/share/free-pi-llm/models/qwen4-shifter/       Shifter SHI4 (chris + swift)
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    status) ACTION="status"; shift ;;
    verify) ACTION="verify"; shift ;;
    path) ACTION="path"; shift ;;
    --data-dir) DATA_DIR="${2:-}"; shift 2 ;;
    --json) JSON="1"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1 (use --help)" ;;
  esac
done
ENV_FILE="$DATA_DIR/env.sh"

# Load the installer's paths when available. They are the source of truth.
if [ -f "$ENV_FILE" ]; then
  # shellcheck disable=SC1090
  . "$ENV_FILE"
fi
DATA_DIR="${FREE_PI_DATA:-$DATA_DIR}"
MODEL_ROOT="${FREE_PI_DATA:-$DATA_DIR}/models"
MAIN="${FREE_PI_MODEL:-}"
LLAMA_DIR="${FREE_PI_MODEL_DIR:-}"
SHIFTER_DIR="${FREE_PI_SHIFTER_MODEL_DIR:-$MODEL_ROOT/qwen4-shifter}"

human() {
  if [ -e "$1" ]; then
    du -h "$1" 2>/dev/null | awk '{print $1}'
  else
    printf 'missing'
  fi
}

print_file() {
  local label="$1" path="$2"
  [ -n "$path" ] || return 0
  if [ -e "$path" ]; then
    say "  $label: $path ($(human "$path"))"
  else
    say "  $label: $path (missing)"
  fi
}

case "$ACTION" in
  path)
    say "data:          $DATA_DIR"
    say "model root:    $MODEL_ROOT"
    say "llama.cpp dir: ${LLAMA_DIR:-<not configured>}"
    say "shifter dir:   $SHIFTER_DIR"
    ;;

  status)
    say "free-pi-llm model store (persistent; start scripts never download)"
    say "data:          $DATA_DIR"
    say "model root:    $MODEL_ROOT"
    say ""
    say "llama.cpp:"
    if [ -n "$LLAMA_DIR" ]; then
      say "  dir: $LLAMA_DIR"
      print_file "main " "$MAIN"
      if [ -n "$MAIN" ]; then
        case "$MAIN" in
          *-00001-of-00002.gguf)
            print_file "shard2" "${MAIN%-00001-of-00002.gguf}-00002-of-00002.gguf" ;;
        esac
      fi
      [ -n "${FREE_PI_PLE:-}" ] && print_file "engram" "$FREE_PI_PLE"
    else
      say "  not configured (run scripts/install.sh --profile safe64)"
    fi
    say ""
    say "shifter (SHI4 checkpoints; start with runtime.sh select shifter --shifter-model NAME):"
    if [ -d "$SHIFTER_DIR" ]; then
      say "  dir: $SHIFTER_DIR"
      print_file "chris model " "$SHIFTER_DIR/chris/Qwen4-35B-A3B-SHI4.gguf"
      print_file "chris engram" "$SHIFTER_DIR/chris/engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file"
      print_file "chris mmproj" "$SHIFTER_DIR/chris/mmproj-F16.gguf"
      print_file "swift model " "$SHIFTER_DIR/swift/Swift-Qwen4-35B-A3B-SHI4.gguf"
      print_file "swift engram" "$SHIFTER_DIR/swift/engram/Swift-Qwen4-35B-A3B-engram-Q8_0.gguf_file"
      print_file "swift mmproj" "$SHIFTER_DIR/swift/mmproj-BF16.gguf"
    else
      say "  not installed ($SHIFTER_DIR)"
    fi
    say ""
    if have df; then
      say "disk: $(df -h "$MODEL_ROOT" 2>/dev/null | awk 'NR==2 {print $4 " free on " $6}' || true)"
    fi
    ;;

  verify)
    fail=0
    check() {
      local label="$1" path="$2"
      if [ -n "$path" ] && [ -f "$path" ]; then
        say "ok   $label: $path"
      else
        say "MISS $label: ${path:-<not configured>}"
        fail=1
      fi
    }
    check "llama.cpp main" "$MAIN"
    if [ -n "$MAIN" ]; then
      case "$MAIN" in
        *-00001-of-00002.gguf) check "llama.cpp shard2" "${MAIN%-00001-of-00002.gguf}-00002-of-00002.gguf" ;;
      esac
    fi
    if [ -n "${FREE_PI_PLE:-}" ]; then check "llama.cpp engram" "$FREE_PI_PLE"; fi
    if [ -x "$DATA_DIR/start-shifter.sh" ]; then
      check "shifter chris model" "$SHIFTER_DIR/chris/Qwen4-35B-A3B-SHI4.gguf"
      check "shifter chris engram" "$SHIFTER_DIR/chris/engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file"
      check "shifter chris mmproj" "$SHIFTER_DIR/chris/mmproj-F16.gguf"
      check "shifter swift model" "$SHIFTER_DIR/swift/Swift-Qwen4-35B-A3B-SHI4.gguf"
      check "shifter swift engram" "$SHIFTER_DIR/swift/engram/Swift-Qwen4-35B-A3B-engram-Q8_0.gguf_file"
      check "shifter swift mmproj" "$SHIFTER_DIR/swift/mmproj-BF16.gguf"
    fi
    exit "$fail"
    ;;
esac
