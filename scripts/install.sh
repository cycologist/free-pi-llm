#!/usr/bin/env bash
# free-pi-llm installer
#
# Installs a Pi/OpenCode-compatible agent, llama.cpp (or MLX), and a Qwen4-35B-A3B
# profile that fits a 32 GB or 64 GB unified-memory laptop.
#
# Bash 3.2 compatible (macOS default). No associative arrays.
set -euo pipefail

VERSION="1.3.0"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DATA_DIR="${HOME}/.local/share/free-pi-llm"
BIN_DIR="${HOME}/.local/bin"
MODEL_DIR="${DATA_DIR}/models"
START_SCRIPT="${DATA_DIR}/start-llm.sh"
ENV_SCRIPT="${DATA_DIR}/env.sh"
MODEL_ALIAS="qwen4-35b-a3b"
PORT="8080"
CONTEXT="32768"
CONTEXT_GIVEN="0"
AGENT="pi"
PROFILE="auto"
RUNTIME="llama.cpp"
ENGRAM="bundled"
NGL="99"
NO_MODEL="0"
NO_CONFIG="0"
SKIP_LLAMA="0"
DRY_RUN="0"
ASSUME_YES="0"
FORCE="0"
VERIFY="0"
WITH_PI_RUST="0"
WITH_SHIFTER="0"
SHIFTER_VARIANT="all"
SHIFTER_PORT="8081"
SHIFTER_CONTEXT="131072"
SHARED_MODELS="0"
NO_DISCOVER="0"
SEARCH_DIRS=""
TUNE_UMA="0"

# Selected model fields
M_REPO=""
M_SUBDIR=""
M_DIR=""
M_VARIANT=""
M_MAIN_REL=""
M_PLE_REL=""
M_INC1=""
M_INC2=""
M_INC3=""
M_EXCLUDE=""
M_MMPROJ_REL=""
M_RESIDENT=""
M_DOWNLOAD=""
M_ENGRAAM=""
M_EXTERNAL_ENGRAM="0"
M_ENGRAAM_CPU="1"
M_LAZY_MODE="on"
M_MTP="1"
M_NOTES=""
M_RESIDENT_NOTE="Engram on SSD"

say()  { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

run() {
  if [ "$DRY_RUN" = "1" ]; then
    printf '+'
    for arg in "$@"; do printf ' %s' "$arg"; done
    printf '\n'
  else
    "$@"
  fi
}

run_shell() {
  if [ "$DRY_RUN" = "1" ]; then
    printf '+ sh -c %s\n' "$1"
  else
    sh -c "$1"
  fi
}

usage() {
  cat <<EOF
free-pi-llm installer ${VERSION}

Usage:
  ./scripts/install.sh [options]

Models are downloaded once into the model directory and reused. Starting a
server or re-running the installer with a complete model does not re-download.

Options:
  --agent NAME        pi (reference, default), pi-rust, omp,
                      opencode_rust, opencode
  --with-pi-rust      also install yannelli/pi-rust as 'pi-rust'
  --with-shifter      also build/install shifter-780m + both Qwen4 SHI4 checkpoints
                      (AMD 7040/Radeon 780M, 64 GB+; ~86 GB download)
  --shifter-variant V Shifter checkpoint(s): all (default), chris, swift
  --shifter-port N    Shifter server port (default: 8081)
  --profile NAME      auto (default), safe32, balanced32, max32, amd32, gsq,
                      safe64, max64, nvidia, hauhau_q6, mac32, mac64
  --runtime NAME      llama.cpp (default) or mlx (Apple Silicon, 64 GB+)
  --engram NAME       bundled (default), q8, q5, iq4, bf16
                      q8 is the highest useful precision; bf16 adds 19.2 GB
                      with no measured quality gain over q8
  --model-dir DIR     default: ~/.local/share/free-pi-llm/models
  --shared-models     store/use models in ${FREE_PI_SHARED_MODEL_DIR:-/opt/free-pi-llm/models};
                      readable by all users (created with sudo if needed)
  --search-dir DIR    add a model store root to auto-discovery (repeatable or
                      colon-separated; also FREE_PI_MODEL_SEARCH_DIRS)
  --no-discover       do not scan standard/shared model directories
  --port N            default: 8080
  --context N         default: 32768 (262144 for 64 GB and nvidia profiles)
  --cpu               force CPU-only (llama.cpp -ngl 0)
  --no-model          install tooling/agent only
  --no-config         do not write the agent models.json
  --skip-llama        do not install/build llama.cpp
  --verify            start the server and check /health
  --tune-uma          apply 64/40/16 GiB GTT boot settings (AMD 7040, sudo)
  --dry-run           print actions, change nothing
  --yes               non-interactive; accept the download
  --force             reinstall even if a binary exists
  -h, --help          this help

Profiles:
  safe32      Unsloth UD-IQ4_XS (20.5 GB resident, 32.0 GB download)
  balanced32  Unsloth UD-Q4_K_XL (24.7 GB resident, 36.2 GB download)
  max32       same as balanced32; 32 GB is not enough for Q6/Q8
  amd32/gsq   GSQ-RCO IQ3_XXS + Q8 Engram on SSD (15.5 GB resident)
  safe64      Unsloth UD-Q6_K_XL (30.5 GB resident, 52.2 GB download)
  q5_64       Unsloth UD-Q5_K_XL (27.8 GB resident, 43.2 GB download)
  max64       Unsloth UD-Q8_K_XL (40.5 GB resident, 62.3 GB download)
  nvidia      Unsloth UD-Q8_K_XL on NVIDIA CUDA; Q8 backbone on all GPUs,
              Engram table resident in host RAM/page cache (62.3 GB total
              weights; needs >= 48 GB total VRAM, 64 GB+ preferred)
  hauhau_q6   HauhauCS Balanced uncensored Q6_K_P single GGUF with full Q8_0
              Engram + MTP (30 GB backbone, 51.8 GB total; aliases: hauhau,
              uncensored, hauhau_balanced, hauhau_q6_k_p). Needs NVIDIA
              >=36 GB total VRAM or >=64 GB RAM.
  mac32       same as safe32
  mac64       same as safe64

Engram-upgrade combos (add --engram q8):
  safe32      20.5 GB resident / 42.2 GB download (UD-IQ4_XS + Q8)
  balanced32  24.7 GB resident / 46.4 GB download (UD-Q4_K_XL + Q8)
  q5_64       27.8 GB resident / 49.6 GB download (UD-Q5_K_XL + Q8)
  safe64      already bundled Q8 (30.5 GB resident / 52.2 GB download)
  amd32       already ships Q8 (15.5 GB resident / 37.3 GB download)
EOF
}

# ---------------------------------------------------------------- arguments

while [ "$#" -gt 0 ]; do
  case "$1" in
    --agent) AGENT="${2:-}"; shift 2 ;;
    --profile) PROFILE="${2:-}"; shift 2 ;;
    --runtime) RUNTIME="${2:-}"; shift 2 ;;
    --engram) ENGRAM="${2:-}"; shift 2 ;;
    --model-dir) MODEL_DIR="${2:-}"; shift 2 ;;
    --shared-models)
      SHARED_MODELS="1"
      MODEL_DIR="${FREE_PI_SHARED_MODEL_DIR:-/opt/free-pi-llm/models}"
      SEARCH_DIRS="${SEARCH_DIRS:+$SEARCH_DIRS:}$MODEL_DIR"
      shift ;;
    --search-dir) SEARCH_DIRS="${SEARCH_DIRS:+$SEARCH_DIRS:}${2:-}"; shift 2 ;;
    --no-discover) NO_DISCOVER="1"; shift ;;
    --port) PORT="${2:-}"; shift 2 ;;
    --context) CONTEXT="${2:-}"; CONTEXT_GIVEN="1"; shift 2 ;;
    --cpu) NGL="0"; shift ;;
    --no-model) NO_MODEL="1"; shift ;;
    --no-config) NO_CONFIG="1"; shift ;;
    --skip-llama) SKIP_LLAMA="1"; shift ;;
    --verify) VERIFY="1"; shift ;;
    --with-pi-rust) WITH_PI_RUST="1"; shift ;;
    --with-shifter) WITH_SHIFTER="1"; shift ;;
    --shifter-variant) SHIFTER_VARIANT="${2:-}"; shift 2 ;;
    --shifter-port) SHIFTER_PORT="${2:-}"; shift 2 ;;
    --tune-uma) TUNE_UMA="1"; shift ;;
    --dry-run) DRY_RUN="1"; shift ;;
    --yes) ASSUME_YES="1"; shift ;;
    --force) FORCE="1"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1 (use --help)" ;;
  esac
done

case "$AGENT" in
  pi|reference|pi-ts) AGENT="pi" ;;
  pi-rust|pi_rust_parity|parity|yannelli) AGENT="pi_rust_parity" ;;
  omp|oh-my-pi) AGENT="omp" ;;
  opencode_rust|opencode-rust) AGENT="opencode_rust" ;;
  opencode) AGENT="opencode" ;;
  *) die "unsupported agent: $AGENT" ;;
esac
case "$AGENT" in
  pi) AGENT_LABEL="pi" ;;
  pi_rust_parity) AGENT_LABEL="pi-rust" ;;
  *) AGENT_LABEL="$AGENT" ;;
esac

case "$RUNTIME" in
  llama.cpp|llamacpp|llama) RUNTIME="llama.cpp" ;;
  mlx) RUNTIME="mlx" ;;
  *) die "unsupported runtime: $RUNTIME" ;;
esac

if [ "$WITH_SHIFTER" = "1" ]; then
  [ "$RUNTIME" = "llama.cpp" ] || die "--with-shifter requires --runtime llama.cpp"
  case "$SHIFTER_VARIANT" in all|chris|swift) ;; *) die "--shifter-variant must be all, chris or swift" ;; esac
fi
case "$SHIFTER_PORT" in *[!0-9]*|"") die "--shifter-port must be an integer" ;; esac

case "$ENGRAM" in
  bundled|q8|q5|iq4|bf16) ;;
  *) die "unsupported engram: $ENGRAM (bundled|q8|q5|iq4|bf16)" ;;
esac

case "$PROFILE" in
  hauhau|hauhau_q6|hauhau_q6_k_p|hauhau_balanced|uncensored|nvidia_hauhau)
    PROFILE="hauhau_q6" ;;
esac

# ---------------------------------------------------------------- detection

detect_platform() {
  OS="$(uname -s)"
  ARCH="$(uname -m)"
  PLATFORM="${OS}-${ARCH}"
  APPLE="0"
  AMD7040="0"
  HAS_NVIDIA="0"
  NVIDIA_VRAM_GB="0"
  NVIDIA_DISPLAY="not detected"
  if [ "$OS" = "Darwin" ] && [ "$ARCH" = "arm64" ]; then
    APPLE="1"
  fi
  if [ "$OS" = "Linux" ]; then
    if have lscpu && lscpu 2>/dev/null | grep -qiE '7840U|7640U|7040|Radeon 780M'; then
      AMD7040="1"
    fi
  fi
}

detect_nvidia() {
  HAS_NVIDIA="0"
  NVIDIA_VRAM_GB="0"
  NVIDIA_DISPLAY="not detected"
  local names mibs mib sum=0 total_gb name
  if have nvidia-smi; then
    names=""
    while IFS='|' read -r name mib; do
      [ -n "$mib" ] || continue
      case "$mib" in *[!0-9]*) continue ;; esac
      sum=$((sum + mib))
      names="${names:+$names + }${name}"
    done < <(nvidia-smi --query-gpu=name,memory.total --format=csv,noheader,nounits 2>/dev/null | awk -F',' '{gsub(/^ +| +$/, "", $1); gsub(/^ +| +$/, "", $2); print $1 "|" $2}')
    if [ "$sum" -gt 0 ]; then
      HAS_NVIDIA="1"
      NVIDIA_VRAM_GB=$(((sum + 1023) / 1024))
      NVIDIA_DISPLAY="${names} (${NVIDIA_VRAM_GB} GB total VRAM)"
    fi
  fi
  if [ "$HAS_NVIDIA" = "0" ] && [ "$(uname -s)" = "Linux" ] && have lspci; then
    if lspci -Dnn 2>/dev/null | grep -qiE '10de:'; then
      HAS_NVIDIA="1"
      NVIDIA_DISPLAY="NVIDIA GPU detected (VRAM unknown)"
    fi
  fi
}

detect_ram() {
  RAM_BYTES="0"
  if [ "$(uname -s)" = "Darwin" ]; then
    RAM_BYTES="$(sysctl -n hw.memsize 2>/dev/null || echo 0)"
  elif [ -r /proc/meminfo ]; then
    RAM_KB="$(awk '/MemTotal/ {print $2}' /proc/meminfo)"
    RAM_BYTES=$((RAM_KB * 1024))
  fi
  RAM_VISIBLE_GB=$((RAM_BYTES / 1073741824))
  RAM_UMA_GB="0"
  # MemTotal excludes the BIOS UMA carve-out. On the Framework 13 AMD 7040,
  # add the 780M's VRAM back so a 64 GB machine is not mistaken for 60 GB.
  if [ "$(uname -s)" = "Linux" ] && [ "$AMD7040" = "1" ]; then
    for VRAM_FILE in /sys/class/drm/card*/device/mem_info_vram_total; do
      [ -r "$VRAM_FILE" ] || continue
      VRAM_DIR="${VRAM_FILE%/*}"
      # Only the integrated 780M (1002:15bf), not an attached eGPU.
      [ "$(cat "$VRAM_DIR/vendor" 2>/dev/null || true)" = "0x1002" ] || continue
      case "$(cat "$VRAM_DIR/device" 2>/dev/null || true)" in
        0x15bf|0x15c8|0x15c9) ;;
        *) continue ;;
      esac
      VRAM_BYTES="$(cat "$VRAM_FILE" 2>/dev/null || echo 0)"
      case "$VRAM_BYTES" in ""|*[!0-9]*) VRAM_BYTES=0 ;; esac
      if [ "$VRAM_BYTES" -gt 0 ]; then
        RAM_BYTES=$((RAM_BYTES + VRAM_BYTES))
        RAM_UMA_GB=$(( (VRAM_BYTES + 1073741823) / 1073741824 ))
      fi
      break
    done
  fi
  RAM_GB=$((RAM_BYTES / 1073741824))
  if [ "$RAM_GB" -lt 1 ]; then
    RAM_GB="$(awk '/MemTotal/ {printf "%d", $2/1024/1024}' /proc/meminfo 2>/dev/null || echo 0)"
  fi
  [ "$RAM_GB" -ge 1 ] || die "could not detect RAM"
  RAM_DISPLAY="${RAM_GB} GB"
  if [ "$RAM_UMA_GB" -gt 0 ]; then
    RAM_DISPLAY="${RAM_GB} GB (${RAM_VISIBLE_GB} visible + ${RAM_UMA_GB} UMA)"
  fi
}

disk_free_gb() {
  df -Pk "$1" 2>/dev/null | awk 'NR==2 {printf "%d", $4/1024/1024}'
}

# ---------------------------------------------------------------- profiles

set_model_paths() {
  local root="$1"
  root="${root%/}"
  M_DIR="${root}/${M_SUBDIR}"
  M_MAIN="${M_DIR}/${M_MAIN_REL}"
  M_PLE=""
  if [ -n "$M_PLE_REL" ]; then M_PLE="${M_DIR}/${M_PLE_REL}"; fi
  return 0
}

discover_existing_model() {
  [ "$NO_DISCOVER" = "1" ] && return 0
  [ "$RUNTIME" = "mlx" ] && return 0
  local roots root old_root
  old_root="$MODEL_DIR"
  roots="$MODEL_DIR:${SEARCH_DIRS}:${FREE_PI_MODEL_SEARCH_DIRS:-}:${HOME}/.local/share/free-pi-llm/models:/opt/free-pi-llm/models:/usr/local/share/free-pi-llm/models:/var/cache/free-pi-llm/models:/srv/free-pi-llm/models"
  local IFS=':'
  for root in $roots; do
    [ -n "$root" ] || continue
    root="${root%/}"
    [ -d "$root" ] || continue
    set_model_paths "$root"
    if model_complete; then
      M_SOURCE_ROOT="$root"
      if [ "$root" != "$old_root" ]; then
        say "Found existing model: $M_MAIN"
        say "Using model directory: $M_DIR"
      fi
      return 0
    fi
  done
  unset IFS
  set_model_paths "$old_root"
  M_SOURCE_ROOT="$old_root"
}

prepare_model_dir() {
  [ "$RUNTIME" = "mlx" ] && return
  if [ "$SHARED_MODELS" = "1" ] && [ ! -d "$MODEL_DIR" ]; then
    if [ "$DRY_RUN" = "1" ]; then
      say "+ create shared model directory $MODEL_DIR (mode 2775)"
    elif have sudo; then
      say "Creating shared model directory: $MODEL_DIR"
      sudo install -d -m 2775 -o "$(id -un)" -g "$(id -gn)" "$MODEL_DIR" \
        || die "could not create shared model directory $MODEL_DIR"
    else
      die "shared model directory $MODEL_DIR does not exist and sudo is unavailable; create it manually: mkdir -p $MODEL_DIR"
    fi
  fi
  if [ -d "$MODEL_DIR" ] && [ ! -r "$MODEL_DIR" ]; then
    die "model directory is not readable: $MODEL_DIR"
  fi
}

select_model() {
  M_REPO=""; M_SUBDIR=""; M_VARIANT=""; M_MAIN_REL=""; M_PLE_REL=""
  M_INC1=""; M_INC2=""; M_INC3=""; M_EXCLUDE=""; M_MMPROJ_REL=""
  M_RESIDENT=""; M_DOWNLOAD=""
  M_ENGRAAM=""; M_EXTERNAL_ENGRAM="0"; M_ENGRAAM_CPU="1"; M_LAZY_MODE="on"; M_MTP="1"; M_NOTES=""
  M_RESIDENT_NOTE="Engram on SSD"

  case "$PROFILE" in
    safe32|mac32)
      M_REPO="unsloth/Qwen4-35B-A3B-GGUF"; M_SUBDIR="Qwen4-35B-A3B-GGUF"
      M_VARIANT="UD-IQ4_XS"
      M_MAIN_REL="UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
      M_INC1="UD-IQ4_XS/*"; M_INC3="mmproj-BF16.gguf"
      M_RESIDENT="20.5"; M_DOWNLOAD="32.0"; M_ENGRAAM="IQ4_NL 11.52 GB"
      M_NOTES="Safe 32 GB GGUF; leaves room for macOS/Linux and 32K context."
      ;;
    balanced32|max32)
      M_REPO="unsloth/Qwen4-35B-A3B-GGUF"; M_SUBDIR="Qwen4-35B-A3B-GGUF"
      M_VARIANT="UD-Q4_K_XL"
      M_MAIN_REL="UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf"
      M_INC1="UD-Q4_K_XL/*"; M_INC3="mmproj-BF16.gguf"
      M_RESIDENT="24.7"; M_DOWNLOAD="36.2"; M_ENGRAAM="IQ4_NL 11.52 GB"
      M_NOTES="Best 4-bit GGUF. Tight on a 32 GB Mac; raise the wired limit or close apps."
      ;;
    safe64|mac64)
      M_REPO="unsloth/Qwen4-35B-A3B-GGUF"; M_SUBDIR="Qwen4-35B-A3B-GGUF"
      M_VARIANT="UD-Q6_K_XL"
      M_MAIN_REL="UD-Q6_K_XL/Qwen4-35B-A3B-UD-Q6_K_XL-00001-of-00002.gguf"
      M_INC1="UD-Q6_K_XL/*"; M_INC3="mmproj-BF16.gguf"
      M_RESIDENT="30.5"; M_DOWNLOAD="52.2"; M_ENGRAAM="Q8_0 21.76 GB (bundled)"
      M_NOTES="Best 64 GB balance; Q8 Engram bundled."
      ;;
    q5_64)
      M_REPO="unsloth/Qwen4-35B-A3B-GGUF"; M_SUBDIR="Qwen4-35B-A3B-GGUF"
      M_VARIANT="UD-Q5_K_XL"
      M_MAIN_REL="UD-Q5_K_XL/Qwen4-35B-A3B-UD-Q5_K_XL-00001-of-00002.gguf"
      M_INC1="UD-Q5_K_XL/*"; M_INC3="mmproj-BF16.gguf"
      M_RESIDENT="27.8"; M_DOWNLOAD="43.2"; M_ENGRAAM="Q5_1 15.36 GB (bundled)"
      M_NOTES="Q5 comparison profile; Q6_K_XL is only +2.7 GB and has lower KLD."
      ;;
    max64)
      M_REPO="unsloth/Qwen4-35B-A3B-GGUF"; M_SUBDIR="Qwen4-35B-A3B-GGUF"
      M_VARIANT="UD-Q8_K_XL"
      M_MAIN_REL="UD-Q8_K_XL/Qwen4-35B-A3B-UD-Q8_K_XL-00001-of-00002.gguf"
      M_INC1="UD-Q8_K_XL/*"; M_INC3="mmproj-BF16.gguf"
      M_RESIDENT="40.5"; M_DOWNLOAD="62.3"; M_ENGRAAM="Q8_0 21.76 GB (bundled)"
      M_NOTES="Lowest KLD in the published GGUF table; 64 GB with the Engram on SSD."
      ;;
    nvidia|nvidia_q8|nvidia_q8_k_xl)
      M_REPO="unsloth/Qwen4-35B-A3B-GGUF"; M_SUBDIR="Qwen4-35B-A3B-GGUF"
      M_VARIANT="UD-Q8_K_XL"
      M_MAIN_REL="UD-Q8_K_XL/Qwen4-35B-A3B-UD-Q8_K_XL-00001-of-00002.gguf"
      M_INC1="UD-Q8_K_XL/*"; M_INC3="mmproj-BF16.gguf"
      M_RESIDENT="62.3"; M_DOWNLOAD="62.3"; M_ENGRAAM="Q8_0 21.76 GB (bundled, host page cache)"
      M_LAZY_MODE="off"
      M_RESIDENT_NOTE="backbone on GPU + Q8 Engram in host RAM"
      M_NOTES="NVIDIA CUDA profile: lowest KLD (0.0171), Q8_K_XL backbone on GPU across CUDA devices, Q8 Engram resident in host RAM."
      ;;
    hauhau_q6)
      M_REPO="HauhauCS/Qwen4-35B-A3B-Uncensored-HauhauCS-Balanced"
      M_SUBDIR="Qwen4-35B-A3B-Uncensored-HauhauCS-Balanced"
      M_VARIANT="Q6_K_P"
      M_MAIN_REL="Qwen4-35B-A3B-Uncensored-HauhauCS-Balanced-Q6_K_P.gguf"
      M_INC1="$M_MAIN_REL"
      M_MMPROJ_REL="mmproj-Qwen4-35B-A3B-Uncensored-HauhauCS-Balanced-f16.gguf"
      M_INC3="$M_MMPROJ_REL"
      M_RESIDENT="51.8"; M_DOWNLOAD="51.8"
      M_ENGRAAM="Q8_0 21.76 GB (bundled, full quality)"
      M_ENGRAAM_CPU="0"; M_LAZY_MODE="on"; M_MTP="1"
      if [ "$HAS_NVIDIA" = "1" ] && [ "$NVIDIA_VRAM_GB" -ge 36 ]; then
        M_LAZY_MODE="off"
        M_ENGRAAM="Q8_0 21.76 GB (bundled, host page cache)"
        M_RESIDENT_NOTE="backbone on GPU + Q8 Engram in host RAM"
      fi
      M_NOTES="HauhauCS Balanced uncensored Q6_K_P (6.69 BPW): single GGUF with full Q8_0 Engram + MTP; backbone 30.0 GB, total 51.8 GB."
      ;;
    amd32|gsq)
      M_REPO="ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF"; M_SUBDIR="Qwen4-35B-A3B-GSQ-RCO-GGUF"
      M_VARIANT="IQ3_XXS"
      M_MAIN_REL="Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf"
      M_PLE_REL="ngram/Qwen4-35B-A3B-ngram-Q8_0.gguf"
      M_INC1="*IQ3_XXS*"; M_INC2="ngram/*Q8_0*"; M_INC3="mmproj-Qwen4-35B-A3B-BF16.gguf"
      M_RESIDENT="15.5"; M_DOWNLOAD="37.3"; M_ENGRAAM="Q8_0 21.76 GB (SSD)"
      M_NOTES="Fits a 16 GB 780M UMA buffer; 100.2% benchmark recovery."
      ;;
    *) die "unknown profile: $PROFILE" ;;
  esac

  if [ "$PROFILE" = "nvidia" ] || [ "$PROFILE" = "nvidia_q8" ] || [ "$PROFILE" = "nvidia_q8_k_xl" ]; then
    M_ENGRAAM_CPU="0"
  fi

  set_model_paths "$MODEL_DIR"

  # Optional Engram replacement for Unsloth.
  if [ "$ENGRAM" != "bundled" ] && [ "$M_REPO" = "unsloth/Qwen4-35B-A3B-GGUF" ]; then
    case "$ENGRAM" in
      q8)  M_ENGRAAM="Q8_0 21.76 GB";  M_PLE_REL="engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file" ;;
      q5)  M_ENGRAAM="Q5_1 15.36 GB";  M_PLE_REL="engram/Qwen4-35B-A3B-engram-Q5_1.gguf_file" ;;
      iq4) M_ENGRAAM="IQ4_NL 11.52 GB"; M_PLE_REL="engram/Qwen4-35B-A3B-engram-IQ4_NL.gguf_file" ;;
      bf16) M_ENGRAAM="BF16 40.96 GB"; M_PLE_REL="engram/Qwen4-35B-A3B-engram-BF16.gguf_file" ;;
    esac
    M_EXTERNAL_ENGRAM="1"
    M_EXCLUDE="${M_VARIANT}/*-00002-of-00002.gguf"
    M_INC2="engram/*$(echo "$M_PLE_REL" | sed 's|.*engram-||; s|\.gguf_file||')*"
    set_model_paths "$MODEL_DIR"
    case "$M_VARIANT" in
      UD-Q6*|UD-Q8*) BUNDLED_ENGRAM="21.76" ;;
      UD-Q5*) BUNDLED_ENGRAM="15.36" ;;
      *) BUNDLED_ENGRAM="11.52" ;;
    esac
    case "$ENGRAM" in
      q8)  NEW_ENGRAM="21.76" ;;
      q5)  NEW_ENGRAM="15.36" ;;
      iq4) NEW_ENGRAM="11.52" ;;
      bf16) NEW_ENGRAM="40.96" ;;
    esac
    M_DOWNLOAD="$(awk -v a="$M_DOWNLOAD" -v b="$BUNDLED_ENGRAM" -v c="$NEW_ENGRAM" 'BEGIN {printf "%.1f", a-b+c}')"
  fi
}

select_mlx_model() {
  [ "$APPLE" = "1" ] || die "--runtime mlx is Apple Silicon only"
  [ "$RAM_GB" -ge 64 ] || die "--runtime mlx uses a 34 GB checkpoint; use --runtime llama.cpp on 32 GB"
  M_REPO="unsloth/Qwen4-35B-A3B-MLX-4bit"
  M_SUBDIR="Qwen4-35B-A3B-MLX-4bit"
  M_DIR="${MODEL_DIR}/${M_SUBDIR}"
  M_MAIN="${M_DIR}"
  M_PLE=""
  M_RESIDENT="34.0"; M_DOWNLOAD="35.5"; M_ENGRAAM="4-bit bundled (no MTP)"
  M_MTP="0"
  M_NOTES="Unsloth dynamic MLX 4-bit. For oQ + SSD N-gram offload, use oMLX and docs/laptops.md."
  PROFILE="mlx64"
}

choose_profile() {
  if [ "$PROFILE" != "auto" ]; then
    return
  fi
  if [ "$HAS_NVIDIA" = "1" ] && [ "$NVIDIA_VRAM_GB" -ge 48 ]; then
    PROFILE="nvidia"
  elif [ "$RAM_GB" -ge 64 ]; then
    if [ "$APPLE" = "1" ]; then PROFILE="safe64"; else PROFILE="safe64"; fi
  elif [ "$RAM_GB" -ge 32 ]; then
    if [ "$AMD7040" = "1" ]; then PROFILE="amd32"; else PROFILE="safe32"; fi
  else
    die "32 GB minimum required; detected ${RAM_GB} GB. Use a smaller model or more RAM."
  fi
}

# ---------------------------------------------------------------- installers

install_hf() {
  if have hf; then HF_CLI="hf"
  elif have huggingface-cli; then HF_CLI="huggingface-cli"
  else
    say "Installing huggingface_hub CLI..."
    if ! have python3; then
      die "python3 is required to install huggingface_hub; install it or install the hf CLI manually"
    fi
    if have pipx; then
      run pipx install huggingface_hub
    elif have uv; then
      run uv tool install huggingface_hub
    else
      run python3 -m pip install --user --upgrade huggingface_hub
    fi
    if [ "$DRY_RUN" = "1" ]; then HF_CLI="hf"; return; fi
    if have hf; then HF_CLI="hf"
    elif have huggingface-cli; then HF_CLI="huggingface-cli"
    elif [ -x "${BIN_DIR}/hf" ]; then HF_CLI="${BIN_DIR}/hf"
    elif [ -x "${HOME}/.local/bin/huggingface-cli" ]; then HF_CLI="${HOME}/.local/bin/huggingface-cli"
    else die "could not install huggingface_hub; install it with pipx/uv/pip"
    fi
  fi
}

llama_supports_qwen4() {
  local bin="$1" f
  [ -x "$bin" ] || return 1
  for f in "$bin" $(ldd "$bin" 2>/dev/null | awk '/=> \// {print $3} /^\// {print $1}'); do
    [ -r "$f" ] || continue
    if grep -aqE '(^|[^[:alnum:]_])qwen4([^[:alnum:]_]|$)' "$f" 2>/dev/null; then
      return 0
    fi
  done
  return 1
}

llama_has_cuda() {
  local bin="$1"
  [ -x "$bin" ] || return 1
  "$bin" --list-devices 2>/dev/null | grep -q 'CUDA[0-9]'
}

install_llama() {
  if have llama-server && [ "$FORCE" = "0" ]; then
    LLAMA_SERVER="$(command -v llama-server)"
    if llama_supports_qwen4 "$LLAMA_SERVER"; then
      case "$PROFILE" in
        nvidia|nvidia_q8|nvidia_q8_k_xl)
          if llama_has_cuda "$LLAMA_SERVER"; then
            return
          fi
          warn "existing llama-server lacks CUDA devices: $LLAMA_SERVER"
          warn "building current llama.cpp with CUDA from source; this may take several minutes"
          ;;
        *) return ;;
      esac
    else
      warn "existing llama-server lacks Qwen4 tokenizer support: $LLAMA_SERVER"
      warn "building current llama.cpp from source; this may take several minutes"
    fi
  fi
  [ "$SKIP_LLAMA" = "1" ] && { warn "--skip-llama set; assuming llama-server is on PATH"; LLAMA_SERVER="$(command -v llama-server || echo llama-server)"; return; }

  if [ "$APPLE" = "1" ] && have brew; then
    say "Installing llama.cpp via Homebrew..."
    run brew install llama.cpp
    if have llama-server; then LLAMA_SERVER="$(command -v llama-server)"; return; fi
  fi

  have cmake || die "cmake is required to build llama.cpp"
  have git || die "git is required to build llama.cpp"
  have cc || have gcc || die "a C/C++ compiler is required to build llama.cpp"

  SRC="${DATA_DIR}/src/llama.cpp"
  if [ ! -d "$SRC/.git" ]; then
    run git clone --depth 1 https://github.com/ggml-org/llama.cpp "$SRC"
  else
    run git -C "$SRC" pull --ff-only
  fi

  CUDA="OFF"
  VULKAN="OFF"
  if [ "$NGL" != "0" ] && [ "$HAS_NVIDIA" = "1" ] && [ "$(uname -s)" != "Darwin" ]; then
    CUDA="ON"
    if ! have nvcc; then
      die "NVIDIA profile/build requires nvcc (CUDA toolkit); install cuda or use --cpu"
    fi
  elif [ "$(uname -s)" = "Linux" ] && [ "$NGL" != "0" ]; then
    VULKAN="ON"
    if ! have glslc; then
      warn "glslc not found; Vulkan build may fail. Install shaderc/glslang-tools or use --cpu."
    fi
    if ! { pkg-config --exists vulkan 2>/dev/null || [ -f /usr/include/vulkan/vulkan.h ]; }; then
      die "Vulkan headers not found; install vulkan-headers (Arch) or libvulkan-dev (Debian) and retry"
    fi
    if ! find /usr/share/cmake /usr/lib/cmake -name 'SPIRV-HeadersConfig.cmake' -print -quit 2>/dev/null | grep -q .; then
      die "SPIRV headers not found; install spirv-headers (Arch) or spirv-headers (Fedora/Debian) and retry"
    fi
  fi
  CMAKE_EXTRA=()
  if [ "$CUDA" = "ON" ]; then
    CMAKE_EXTRA=(-DGGML_CUDA=ON -DCMAKE_CUDA_COMPILER="$(command -v nvcc)")
    if cmake --help 2>/dev/null | grep -q 'CMAKE_CUDA_ARCHITECTURES'; then
      CMAKE_EXTRA+=(-DCMAKE_CUDA_ARCHITECTURES=native)
    fi
  fi
  run cmake -S "$SRC" -B "$SRC/build" -DCMAKE_BUILD_TYPE=Release -DGGML_VULKAN="$VULKAN" -DGGML_NATIVE=ON "${CMAKE_EXTRA[@]}"
  run cmake --build "$SRC/build" --config Release -j"$( (have nproc && nproc) || sysctl -n hw.ncpu 2>/dev/null || echo 4 )"
  run mkdir -p "$BIN_DIR"
  run install -m755 "$SRC/build/bin/llama-server" "$BIN_DIR/llama-server"
  LLAMA_SERVER="${BIN_DIR}/llama-server"
  if [ "$DRY_RUN" = "0" ] && [ ! -x "$LLAMA_SERVER" ]; then
    die "llama-server build did not produce $LLAMA_SERVER"
  fi
}

install_reference_pi() {
  if have pi; then
    say "Using reference pi: $(command -v pi)"
    return
  fi
  say "Installing reference pi..."
  if [ "$DRY_RUN" = "1" ]; then
    say '+ curl -fsSL https://pi.dev/install.sh | sh'
  else
    curl -fsSL https://pi.dev/install.sh | sh
  fi
}

# yannelli/pi-rust: release binaries are static musl/Apple builds that install as
# `pi`. We keep the release binary under DATA_DIR and expose it as `pi-rust` so
# the reference `pi` stays the default command.
install_pi_rust_parity() {
  say "Installing yannelli/pi-rust as pi-rust..."
  case "${PLATFORM}" in
    Linux-x86_64) PI_RUST_TARGET="x86_64-unknown-linux-musl" ;;
    Linux-aarch64) PI_RUST_TARGET="aarch64-unknown-linux-musl" ;;
    Darwin-arm64) PI_RUST_TARGET="aarch64-apple-darwin" ;;
    Darwin-x86_64) PI_RUST_TARGET="x86_64-apple-darwin" ;;
    *) warn "no pi-rust release for ${PLATFORM}; build with: cargo install --locked --git https://github.com/yannelli/pi-rust pi-coding-agent"; return 0 ;;
  esac
  PI_RUST_DEST="${DATA_DIR}/pi-rust/bin"
  PI_RUST_VERSION_WANT="${PI_RUST_VERSION:-latest}"
  PI_RUST_PAGING_VERSION="${PI_RUST_PAGING_VERSION:-0.4.0}"
  if [ "$PI_RUST_VERSION_WANT" = "latest" ]; then
    # Resolve the tag without the API where possible: /releases/latest redirects.
    PI_RUST_TAG="$(curl -fsSLI -o /dev/null -w '%{url_effective}' \
      https://github.com/yannelli/pi-rust/releases/latest 2>/dev/null | sed 's#.*/tag/##')"
    case "$PI_RUST_TAG" in
      v*) ;;
      *) PI_RUST_TAG="$(curl -fsSL https://api.github.com/repos/yannelli/pi-rust/releases/latest \
           | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p')" ;;
    esac
  else
    case "$PI_RUST_VERSION_WANT" in
      v*) PI_RUST_TAG="$PI_RUST_VERSION_WANT" ;;
      *) PI_RUST_TAG="v${PI_RUST_VERSION_WANT}" ;;
    esac
  fi
  if [ -z "$PI_RUST_TAG" ]; then
    warn "could not resolve the pi-rust release tag (set PI_RUST_VERSION=vX.Y.Z)"
    return 1
  fi
  PI_RUST_BASE="https://github.com/yannelli/pi-rust/releases/download/${PI_RUST_TAG}"
  if [ "$DRY_RUN" = "1" ]; then
    say "+ download ${PI_RUST_BASE}/SHA256SUMS and pi-${PI_RUST_TAG}-${PI_RUST_TARGET}.tar.gz, verify sha256"
    say "+ install ${PI_RUST_DEST}/pi, ln -sf ${BIN_DIR}/pi-rust, pi-rust install npm:@rochecompaan/pi-context-paging@${PI_RUST_PAGING_VERSION}"
    return 0
  fi
  run mkdir -p "$PI_RUST_DEST" "$BIN_DIR"
  PI_RUST_TMP="$(mktemp -d)"
  if ! curl -fsSL -o "${PI_RUST_TMP}/SHA256SUMS" "${PI_RUST_BASE}/SHA256SUMS"; then
    warn "could not download pi-rust SHA256SUMS"
    rm -rf "$PI_RUST_TMP"
    return 1
  fi
  PI_RUST_FILE="pi-${PI_RUST_TAG}-${PI_RUST_TARGET}.tar.gz"
  if ! curl -fsSL -o "${PI_RUST_TMP}/${PI_RUST_FILE}" "https://github.com/yannelli/pi-rust/releases/download/${PI_RUST_TAG}/${PI_RUST_FILE}"; then
    warn "could not download ${PI_RUST_FILE}"
    rm -rf "$PI_RUST_TMP"
    return 1
  fi
  PI_RUST_WANT="$(awk -v n="$PI_RUST_FILE" '{m=$2; sub(/^\*/, "", m); if (m == n) {print tolower($1); exit}}' "${PI_RUST_TMP}/SHA256SUMS")"
  PI_RUST_GOT="$(sha256sum "${PI_RUST_TMP}/${PI_RUST_FILE}" | cut -d' ' -f1)"
  if [ -z "$PI_RUST_WANT" ] || [ "$PI_RUST_WANT" != "$PI_RUST_GOT" ]; then
    warn "pi-rust checksum mismatch (want=${PI_RUST_WANT:-none} got=${PI_RUST_GOT})"
    rm -rf "$PI_RUST_TMP"
    return 1
  fi
  tar xzf "${PI_RUST_TMP}/${PI_RUST_FILE}" -C "$PI_RUST_TMP"
  PI_RUST_BIN="$(find "$PI_RUST_TMP" -type f -name pi -perm -u+x | head -n1)"
  [ -n "$PI_RUST_BIN" ] || { warn "pi binary not found in the pi-rust archive"; rm -rf "$PI_RUST_TMP"; return 1; }
  install -m 0755 "$PI_RUST_BIN" "${PI_RUST_DEST}/pi"
  rm -rf "$PI_RUST_TMP"
  ln -sf "${PI_RUST_DEST}/pi" "${BIN_DIR}/pi-rust"
  say "pi-rust: ${BIN_DIR}/pi-rust -> ${PI_RUST_DEST}/pi (${PI_RUST_TAG})"
  install_pi_rust_paging
}

# context-paging 0.4.0 works unpatched on pi-rust (it fires context_with_system).
# It goes into the shared ~/.pi/agent setup, same as reference `pi`.
install_pi_rust_paging() {
  [ "$NO_CONFIG" = "1" ] && return 0
  if [ "$DRY_RUN" = "1" ]; then
    say "+ ${PI_RUST_DEST}/pi install npm:@rochecompaan/pi-context-paging@${PI_RUST_PAGING_VERSION}"
    return 0
  fi
  if ! have npm; then
    warn "npm not found: skipping context-paging install"
    warn "  run later: pi-rust install npm:@rochecompaan/pi-context-paging@${PI_RUST_PAGING_VERSION}"
    return 0
  fi
  say "Installing context-paging ${PI_RUST_PAGING_VERSION} (shared ~/.pi/agent)..."
  if ! "${PI_RUST_DEST}/pi" install "npm:@rochecompaan/pi-context-paging@${PI_RUST_PAGING_VERSION}"; then
    warn "context-paging install failed; run: pi-rust install npm:@rochecompaan/pi-context-paging@${PI_RUST_PAGING_VERSION}"
  fi
}

install_agent() {
  case "$AGENT" in
    pi) install_reference_pi ;;
    pi_rust_parity) install_pi_rust_parity ;;
    omp)
      if have omp && [ "$FORCE" = "0" ]; then say "omp already installed: $(command -v omp)"; return; fi
      say "Installing oh-my-pi (omp)..."
      if [ "$DRY_RUN" = "1" ]; then
        say '+ curl -fsSL https://omp.sh/install | sh'
      else
        curl -fsSL https://omp.sh/install | sh
      fi
      ;;
    opencode)
      if have opencode && [ "$FORCE" = "0" ]; then say "opencode already installed: $(command -v opencode)"; return; fi
      say "Installing upstream OpenCode..."
      if [ "$DRY_RUN" = "1" ]; then
        say '+ curl -fsSL https://opencode.ai/install | bash'
      else
        curl -fsSL https://opencode.ai/install | bash
      fi
      ;;
    opencode_rust)
      ensure_bun
      if have opencode-rust && [ "$FORCE" = "0" ]; then say "opencode-rust already installed"; return; fi
      install_opencode_rust
      ;;
  esac
}

ensure_bun() {
  if have bun; then
    say "bun: $(command -v bun)"
    return
  fi
  say "Installing Bun (required for OpenCode plugins)..."
  if [ "$DRY_RUN" = "1" ]; then
    say '+ curl -fsSL https://bun.sh/install | bash'
  else
    curl -fsSL https://bun.sh/install | bash
    export PATH="${HOME}/.bun/bin:${PATH}"
  fi
}

install_opencode_rust() {
  say "Installing Eternal130/OpenCode-Rust (release asset, fallback cargo)..."
  TARGET=""
  case "${PLATFORM}" in
    Darwin-arm64) TARGET="darwin-arm64" ;;
    Linux-x86_64) TARGET="linux-x64" ;;
    Linux-aarch64) TARGET="linux-arm64" ;;
    *) warn "no prebuilt OpenCode-Rust asset for ${PLATFORM}" ;;
  esac

  if [ "$DRY_RUN" = "1" ]; then
    say "+ download Eternal130/OpenCode-Rust release asset for ${TARGET:-$PLATFORM}"
    return
  fi

  if [ -n "$TARGET" ] && have python3; then
    URL="$(python3 - "$TARGET" <<'PY' 2>/dev/null || true
import json, sys, urllib.request
target = sys.argv[1]
api = "https://api.github.com/repos/Eternal130/OpenCode-Rust/releases/latest"
try:
    req = urllib.request.Request(api, headers={"User-Agent": "free-pi-llm-installer"})
    data = json.load(urllib.request.urlopen(req, timeout=20))
except Exception:
    sys.exit(1)
for asset in data.get("assets", []):
    name = asset.get("name", "")
    if target in name and name.endswith(".tar.gz") and ".sha256" not in name:
        print(asset["browser_download_url"])
        sys.exit(0)
sys.exit(1)
PY
)"
    if [ -n "$URL" ]; then
      TMP="$(mktemp -d)"
      say "Downloading ${URL}"
      run curl -fL "$URL" -o "$TMP/opencode-rust.tar.gz"
      if [ "$DRY_RUN" = "0" ]; then
        tar -xzf "$TMP/opencode-rust.tar.gz" -C "$TMP"
        BIN="$(find "$TMP" -type f -name 'opencode-rust*' ! -name '*.sha256' -print -quit)"
        PTY="$(find "$TMP" -type f -name 'oc-pty*' ! -name '*.sha256' -print -quit)"
        [ -n "$BIN" ] || die "opencode-rust binary not found in release archive"
        mkdir -p "$BIN_DIR"
        install -m755 "$BIN" "$BIN_DIR/opencode-rust"
        [ -n "$PTY" ] && install -m755 "$PTY" "$BIN_DIR/oc-pty"
        say "Installed $BIN_DIR/opencode-rust"
      fi
      rm -rf "$TMP"
      return
    fi
  fi

  if have cargo; then
    warn "No release asset matched; building with cargo (this can take a while)"
    run cargo install --git https://github.com/Eternal130/OpenCode-Rust --locked --bin opencode-rust
  else
    die "no release asset and cargo is unavailable; install Rust or build OpenCode-Rust manually"
  fi
}

install_launcher() {
  # Install the interactive launcher as `mypi` in ~/.local/bin.
  local src="${ROOT}/scripts/mypi.sh" dest="${BIN_DIR}/mypi"
  if [ "$DRY_RUN" = "1" ]; then
    say "+ ln -sfn ${src} ${dest}"
    return
  fi
  if [ ! -f "$src" ]; then
    warn "launcher script not found at ${src}; skipping"
    return
  fi
  mkdir -p "$BIN_DIR"
  ln -sfn "$src" "$dest"
  say "Installed ${dest} -> ${src}"
}

install_mlx_runtime() {
  say "Installing MLX runtime (experimental)..."
  have python3 || die "python3 is required for MLX"
  run python3 -m pip install --user --upgrade mlx-lm
}

model_complete() {
  [ -f "$M_MAIN" ] || return 1
  if [ -n "${M_MMPROJ_REL:-}" ] && [ ! -f "$M_DIR/$M_MMPROJ_REL" ]; then
    return 1
  fi
  if [ "$M_EXTERNAL_ENGRAM" != "1" ]; then
    case "$M_MAIN" in
      *-00001-of-00002.gguf)
        [ -f "${M_MAIN%-00001-of-00002.gguf}-00002-of-00002.gguf" ] || return 1 ;;
    esac
  fi
  if [ -n "$M_PLE" ]; then
    [ -f "$M_PLE" ] || return 1
  fi
  return 0
}

download_model() {
  [ "$NO_MODEL" = "1" ] && return
  if model_complete; then
    say "Model already present; skipping download: $M_MAIN"
    say "Model directory: $M_DIR"
    return
  fi
  if [ "$DRY_RUN" = "0" ] && [ ! -w "$MODEL_DIR" ]; then
    die "model directory is not writable: $MODEL_DIR (model missing; ask an admin to add it or choose a writable --model-dir)"
  fi
  install_hf
  CHECK_DIR="$MODEL_DIR"
  while [ ! -d "$CHECK_DIR" ] && [ "$CHECK_DIR" != "/" ]; do
    CHECK_DIR="$(dirname "$CHECK_DIR")"
  done
  FREE_GB="$(disk_free_gb "$CHECK_DIR" || true)"
  NEED_GB="$(printf '%s' "$M_DOWNLOAD" | awk '{printf "%d", $1 + 10}')"
  if [ -n "$FREE_GB" ] && [ "$FREE_GB" -lt "$NEED_GB" ]; then
    if [ "$DRY_RUN" = "1" ]; then
      warn "dry-run: only ${FREE_GB} GB free, need about ${NEED_GB} GB in $MODEL_DIR"
    else
      die "not enough disk: ${FREE_GB} GB free, need about ${NEED_GB} GB in $MODEL_DIR"
    fi
  fi
  if [ "$ASSUME_YES" = "0" ] && [ "$DRY_RUN" = "0" ]; then
    printf 'Download %s GB for %s (%s)? [y/N] ' "$M_DOWNLOAD" "$PROFILE" "$M_ENGRAAM"
    read -r answer || answer=""
    case "$answer" in y|Y|yes|YES) ;; *) die "aborted" ;; esac
  fi

  run mkdir -p "$M_DIR"
  if [ "$RUNTIME" = "mlx" ]; then
    run "$HF_CLI" download "$M_REPO" --local-dir "$M_DIR"
    return
  fi

  set -- "$HF_CLI" download "$M_REPO" --include "$M_INC1"
  [ -n "$M_INC2" ] && set -- "$@" --include "$M_INC2"
  [ -n "$M_INC3" ] && set -- "$@" --include "$M_INC3"
  [ -n "$M_EXCLUDE" ] && set -- "$@" --exclude "$M_EXCLUDE"
  set -- "$@" --local-dir "$M_DIR"
  run "$@"
  if [ "$SHARED_MODELS" = "1" ]; then
    run chmod -R a+rX "$M_DIR" 2>/dev/null || true
  fi
}

# ---------------------------------------------------------------- config

merge_models_json() {
  [ "$NO_CONFIG" = "1" ] && return
  case "$AGENT" in
    pi|pi_rust_parity) TARGET_CFG="${HOME}/.pi/agent/models.json" ;;
    omp) TARGET_CFG="${HOME}/.omp/agent/models.json" ;;
    *) return ;;
  esac
  if ! have python3; then
    warn "python3 not found; skipping provider config. Add the llamacpp provider manually."
    return
  fi
  say "Writing provider config: $TARGET_CFG"
  run mkdir -p "$(dirname "$TARGET_CFG")"
  if [ "$DRY_RUN" = "1" ]; then
    say "+ merge llamacpp provider -> $TARGET_CFG"
    return
  fi
  if [ -f "$TARGET_CFG" ]; then
    cp "$TARGET_CFG" "${TARGET_CFG}.bak.$(date +%Y%m%d%H%M%S)"
  fi
  python3 - "$TARGET_CFG" "$PORT" "$MODEL_ALIAS" "$CONTEXT" "$WITH_SHIFTER" "$SHIFTER_PORT" "$SHIFTER_CONTEXT" <<'PY'
import json, os, sys
path, port, alias, context, with_shifter, shifter_port, shifter_context = sys.argv[1:8]
data = {}
if os.path.exists(path):
    try:
        with open(path, "r", encoding="utf-8") as fh:
            data = json.load(fh)
    except Exception:
        data = {}
data.setdefault("$schema", "https://pi.dev/schemas/models.schema.json")
providers = data.setdefault("providers", {})
provider = providers.setdefault("llamacpp", {})
provider.setdefault("api", "openai-completions")
provider.setdefault("apiKey", "local")
provider["baseUrl"] = f"http://127.0.0.1:{port}/v1"
models = provider.setdefault("models", [])
for model in models:
    if model.get("id") == alias:
        model["contextWindow"] = int(context)
        model["maxTokens"] = 8192
        break
else:
    models.append({
        "id": alias,
        "name": "Qwen4-35B-A3B (local)",
        "contextWindow": int(context),
        "maxTokens": 8192,
    })
if with_shifter == "1":
    sp = providers.setdefault("shifter", {})
    sp.setdefault("api", "openai-completions")
    sp.setdefault("apiKey", "local")
    sp["baseUrl"] = f"http://127.0.0.1:{shifter_port}/v1"
    smodels = sp.setdefault("models", [])
    for variant, name in (
        ("chris", "Qwen4-35B-A3B SHI4 (chrisjaustin, SHI4 + SQ6 head)"),
        ("swift", "Swift-Qwen4-35B-A3B SHI4 (luispabon)"),
    ):
        sid = f"{alias}-shi4-{variant}"
        for model in smodels:
            if model.get("id") == sid:
                model["contextWindow"] = int(shifter_context)
                model["maxTokens"] = 8192
                break
        else:
            smodels.append({
                "id": sid,
                "name": name,
                "contextWindow": int(shifter_context),
                "maxTokens": 8192,
            })
with open(path, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
    fh.write("\n")
PY
}

write_env() {
  say "Writing $ENV_SCRIPT"
  run mkdir -p "$DATA_DIR"
  if [ "$DRY_RUN" = "1" ]; then
    say "+ write env.sh"
    return
  fi
  cat > "$ENV_SCRIPT" <<EOF
# free-pi-llm environment
export PATH="${HOME}/.bun/bin:${HOME}/.local/bin:$PATH"
# Model files are persistent and are NOT re-downloaded by start scripts.
# They live under FREE_PI_MODEL_DIR.
export FREE_PI_DATA="${DATA_DIR}"
export FREE_PI_MODEL_DIR="${M_DIR}"
export FREE_PI_MODEL="${M_MAIN}"
export FREE_PI_PLE="${M_PLE}"
export LLAMA_BASE_URL="http://127.0.0.1:${PORT}/v1"
export FREE_PI_MODEL_ID="${MODEL_ALIAS}"
export FREE_PI_PROFILE="${PROFILE}"
export FREE_PI_NVIDIA="${HAS_NVIDIA}"
export FREE_PI_NVIDIA_VRAM_GB="${NVIDIA_VRAM_GB}"
export FREE_PI_SHIFTER_PORT="${SHIFTER_PORT}"
export FREE_PI_SHIFTER_MODEL_DIR="${MODEL_DIR}/qwen4-shifter"
export SHIFTER_BASE_URL="http://127.0.0.1:${SHIFTER_PORT}/v1"
export SHIFTER_START_SCRIPT="${DATA_DIR}/start-shifter.sh"
EOF
}

detect_llama_caps() {
  LLAMA_SHARD_FLAG=""
  LLAMA_DEFER_PLE="0"
  LLAMA_OLD_LOAD_MODE="0"
  LLAMA_MTP_STYLE="none"
  LLAMA_HAS_DEVICE="0"
  if ! have "$LLAMA_SERVER" 2>/dev/null; then
    return
  fi
  LLAMA_HELP="$("$LLAMA_SERVER" --help 2>&1 || true)"
  case "$LLAMA_HELP" in
    *"--ple"*) LLAMA_SHARD_FLAG="--ple" ;;
    *"--shard"*) LLAMA_SHARD_FLAG="--shard" ;;
  esac
  case "$LLAMA_HELP" in
    *"--defer-ple"*) LLAMA_DEFER_PLE="1" ;;
  esac
  case "$LLAMA_HELP" in
    *"--device"*) LLAMA_HAS_DEVICE="1" ;;
  esac
  case "$LLAMA_HELP" in
    *"--load-mode"*) LLAMA_OLD_LOAD_MODE="1" ;;
  esac
  case "$LLAMA_HELP" in
    *"--spec-draft-n-max"*) LLAMA_MTP_STYLE="old" ;;
    *"mtp:n_max"*) LLAMA_MTP_STYLE="new" ;;
  esac
}

write_start_script() {
  say "Writing $START_SCRIPT"
  run mkdir -p "$DATA_DIR"
  if [ "$DRY_RUN" = "1" ]; then
    say "+ write start-llm.sh"
    return
  fi
  if [ "$RUNTIME" = "mlx" ]; then
    cat > "$START_SCRIPT" <<EOF
#!/usr/bin/env bash
set -euo pipefail
MODEL="${M_MAIN}"
PORT="\${PORT:-${PORT}}"
CTX="\${CTX:-${CONTEXT}}"
exec python3 -m mlx_lm.server --model "\$MODEL" --host 127.0.0.1 --port "\$PORT" --max-tokens "\$CTX"
EOF
  else
    MMPROJ_FOR_SCRIPT=""
    if [ -n "$M_MMPROJ_REL" ] && [ -f "$M_DIR/$M_MMPROJ_REL" ]; then
      MMPROJ_FOR_SCRIPT="$M_DIR/$M_MMPROJ_REL"
    elif [ -f "$M_DIR/mmproj-BF16.gguf" ]; then
      MMPROJ_FOR_SCRIPT="$M_DIR/mmproj-BF16.gguf"
    elif [ -f "$M_DIR/mmproj-Qwen4-35B-A3B-BF16.gguf" ]; then
      MMPROJ_FOR_SCRIPT="$M_DIR/mmproj-Qwen4-35B-A3B-BF16.gguf"
    fi
    PLE_FOR_SCRIPT="$M_PLE"
    if [ -n "$PLE_FOR_SCRIPT" ] && [ -z "$LLAMA_SHARD_FLAG" ]; then
      if [ -f "$M_MAIN" ]; then
        case "$M_MAIN" in
          *-00001-of-00002.gguf)
            LINK="${M_MAIN%-00001-of-00002.gguf}-00002-of-00002.gguf" ;;
          *)
            LINK="${M_MAIN}.shard2.gguf" ;;
        esac
        ln -sf "$PLE_FOR_SCRIPT" "$LINK"
        say "Linked Engram as $LINK (this llama-server lacks --ple/--shard)"
      else
        warn "llama-server lacks --ple/--shard; cannot attach the Engram file"
      fi
      PLE_FOR_SCRIPT=""
    fi
    cat > "$START_SCRIPT" <<EOF
#!/usr/bin/env bash
set -euo pipefail
MODEL="${M_MAIN}"
PLE="${PLE_FOR_SCRIPT}"
MMPROJ="${MMPROJ_FOR_SCRIPT}"
ALIAS="${MODEL_ALIAS}"
PORT="\${PORT:-${PORT}}"
CTX="\${CTX:-${CONTEXT}}"
NGL="\${NGL:-${NGL}}"
ENGRAAM_CPU="\${LLAMA_ENGRAAM_CPU:-${M_ENGRAAM_CPU}}"
LAZY_MODE="\${LLAMA_LAZY_MODE:-${M_LAZY_MODE}}"
MTP="\${MTP:-${M_MTP}}"
LLAMA_TENSOR_SPLIT="\${LLAMA_TENSOR_SPLIT:-}"
LLAMA_SPLIT_MODE="\${LLAMA_SPLIT_MODE:-layer}"
LLAMA_MAIN_GPU="\${LLAMA_MAIN_GPU:-}"
LLAMA_HAS_DEVICE="${LLAMA_HAS_DEVICE}"
DEFAULT_LLAMA="${LLAMA_SERVER:-llama-server}"
LLAMA="\${LLAMA_SERVER_BIN:-\$DEFAULT_LLAMA}"

args=(-m "\$MODEL" --alias "\$ALIAS" --host 127.0.0.1 --port "\$PORT"
  -c "\$CTX" -ngl "\$NGL" -fa on --jinja --parallel 1)
if [ "\$ENGRAAM_CPU" = "1" ]; then args+=(-ot per_layer_token_embd=CPU); fi
if [ "${LLAMA_DEFER_PLE}" = "1" ]; then args+=(--defer-ple); fi
if [ "${LLAMA_OLD_LOAD_MODE}" = "1" ]; then args+=(--load-mode mmap --lazy-mode "\$LAZY_MODE"); fi
if [ -n "\$PLE" ]; then args+=("${LLAMA_SHARD_FLAG}" "\$PLE"); fi
if [ -n "\$MMPROJ" ]; then args+=(--mmproj "\$MMPROJ"); fi
if [ -n "\${LLAMA_DEVICE:-}" ] && [ "\$LLAMA_HAS_DEVICE" = "1" ]; then
  args+=(--device "\$LLAMA_DEVICE")
fi
if [ -n "\${LLAMA_TENSOR_SPLIT:-}" ] && [ "\$LLAMA_HAS_DEVICE" = "1" ]; then
  args+=(--tensor-split "\$LLAMA_TENSOR_SPLIT")
fi
if [ -n "\${LLAMA_SPLIT_MODE:-}" ] && [ "\$LLAMA_HAS_DEVICE" = "1" ]; then
  args+=(--split-mode "\$LLAMA_SPLIT_MODE")
fi
if [ -n "\${LLAMA_MAIN_GPU:-}" ] && [ "\$LLAMA_HAS_DEVICE" = "1" ]; then
  args+=(--main-gpu "\$LLAMA_MAIN_GPU")
fi
if [ "\$MTP" = "1" ]; then
  if [ "${LLAMA_MTP_STYLE}" = "old" ]; then
    args+=(--spec-type draft-mtp --spec-draft-n-max 2)
  elif [ "${LLAMA_MTP_STYLE}" = "new" ]; then
    args+=(--spec-type mtp:n_max=2)
  fi
fi
exec "\$LLAMA" "\${args[@]}"
EOF
  fi
  chmod +x "$START_SCRIPT"
}

print_summary() {
  PI_SUMMARY="${AGENT_LABEL}"
  if [ "$WITH_PI_RUST" = "1" ] && [ "$AGENT" != "pi_rust_parity" ]; then
    PI_SUMMARY="${PI_SUMMARY}; pi-rust"
  fi
  cat <<EOF

────────────────────────────────────────────────────────────
Installed: ${AGENT_LABEL} + ${RUNTIME}
Profile:   ${PROFILE}
Model:     ${M_MAIN}
Resident:  ${M_RESIDENT} GB (${M_RESIDENT_NOTE})
Download:  ${M_DOWNLOAD} GB
Context:   ${CONTEXT}
Engram:    ${M_ENGRAAM}
Notes:     ${M_NOTES}
Pi:        ${PI_SUMMARY}

NVIDIA:    ${NVIDIA_DISPLAY:-not detected}
Model files (persistent; NOT re-downloaded on restart):
  ${MODEL_DIR}
  llama.cpp: ${M_DIR}
  Shifter:   ${MODEL_DIR}/qwen4-shifter ({chris,swift}) [installed: ${WITH_SHIFTER}]

Runtime:
  ./scripts/runtime.sh status
  ./scripts/runtime.sh select auto
  ./scripts/runtime.sh select shifter --shifter-model chris|swift
  ./scripts/runtime.sh run
  ./scripts/runtime.sh run --agent pi-rust

Or start one directly:
  source "${ENV_SCRIPT}"
  "${START_SCRIPT}"          # llama-server on 127.0.0.1:${PORT}
  "${DATA_DIR}/start-active.sh"  # whichever runtime is selected
EOF
  case "$AGENT" in
    pi)
      echo "  pi --provider llamacpp --model ${MODEL_ALIAS}"
      [ "$WITH_PI_RUST" = "1" ] && echo "  pi-rust --provider llamacpp --model ${MODEL_ALIAS}"
      ;;
    pi_rust_parity) echo "  pi-rust --provider llamacpp --model ${MODEL_ALIAS}" ;;
    omp) echo "  omp   # configure the llamacpp provider at http://127.0.0.1:${PORT}/v1" ;;
    opencode_rust) echo "  opencode-rust   # add an OpenAI-compatible provider at http://127.0.0.1:${PORT}/v1" ;;
    opencode) echo "  opencode   # add an OpenAI-compatible provider at http://127.0.0.1:${PORT}/v1" ;;
  esac
  if [ "$TUNE_UMA" = "1" ]; then
    echo "  UMA: run ./scripts/amd-uma.sh --check after reboot"
  fi
  cat <<EOF

Docs: docs/laptops.md, docs/quantizations.md, docs/agents.md, docs/amd-uma.md, docs/models.md
────────────────────────────────────────────────────────────
EOF
}

# ---------------------------------------------------------------- main

main() {
  detect_platform
  detect_ram
  detect_nvidia
  say "free-pi-llm ${VERSION}"
  say "Platform: ${PLATFORM} · RAM: ${RAM_DISPLAY} · Agent: ${AGENT_LABEL} · Runtime: ${RUNTIME}"
  [ "$AMD7040" = "1" ] && say "Detected Framework 13 AMD 7040 / Radeon 780M"
  [ "$HAS_NVIDIA" = "1" ] && say "Detected NVIDIA: ${NVIDIA_DISPLAY}"

  if [ "$TUNE_UMA" = "1" ]; then
    [ "$AMD7040" = "1" ] || die "--tune-uma needs an AMD 7040 / Radeon 780M"
  fi
  if [ "$WITH_SHIFTER" = "1" ]; then
    [ "$AMD7040" = "1" ] || die "--with-shifter needs an AMD 7040 / Radeon 780M"
    [ "$RAM_GB" -ge 64 ] || die "--with-shifter needs at least 64 GB RAM; detected ${RAM_GB} GB"
  fi

  if [ "$RUNTIME" = "mlx" ]; then
    choose_profile
    select_mlx_model
  else
    choose_profile
    case "$PROFILE" in
      safe64|q5_64|max64)
        [ "$RAM_GB" -ge 64 ] || die "profile $PROFILE needs 64 GB; detected ${RAM_GB} GB (use safe32/amd32)" ;;
      nvidia|nvidia_q8|nvidia_q8_k_xl)
        if [ "$HAS_NVIDIA" != "1" ]; then
          if [ "$DRY_RUN" = "1" ]; then
            warn "nvidia profile requested but no NVIDIA GPU detected (dry-run continues)"
          else
            die "profile $PROFILE needs an NVIDIA GPU with CUDA; none detected (use safe64/max64)"
          fi
        elif [ "$NVIDIA_VRAM_GB" -gt 0 ] && [ "$NVIDIA_VRAM_GB" -lt 44 ]; then
          if [ "$DRY_RUN" = "1" ]; then
            warn "nvidia profile needs about 64 GB total VRAM; detected ${NVIDIA_VRAM_GB} GB (dry-run continues)"
          else
            die "profile $PROFILE needs about 64 GB total VRAM to keep the Q8 Engram on GPU; detected ${NVIDIA_VRAM_GB} GB (use safe64 or max64 with --engram q8)"
          fi
        fi
        if [ "$CONTEXT_GIVEN" = "0" ]; then CONTEXT="262144"; fi
        ;;
      hauhau_q6)
        if [ "$HAS_NVIDIA" = "1" ] && [ "$NVIDIA_VRAM_GB" -ge 36 ]; then
          :
        elif [ "$RAM_GB" -ge 64 ]; then
          :
        else
          if [ "$DRY_RUN" = "1" ]; then
            warn "hauhau_q6 needs NVIDIA with >=36 GB total VRAM or >=64 GB RAM (dry-run continues)"
          else
            die "profile $PROFILE needs an NVIDIA GPU with >=36 GB total VRAM or >=64 GB RAM; detected ${NVIDIA_VRAM_GB} GB VRAM / ${RAM_GB} GB RAM"
          fi
        fi
        if [ "$CONTEXT_GIVEN" = "0" ]; then CONTEXT="262144"; fi
        ;;
    esac
    select_model
    discover_existing_model
  fi

  if [ "$CONTEXT_GIVEN" = "0" ]; then
    case "$PROFILE" in
      q5_64|safe64|max64|mac64) CONTEXT="262144" ;;
    esac
  fi

  if [ "$ENGRAM" = "bf16" ]; then
    warn "BF16 Engram adds 19.2 GB over Q8_0 with no measured KLD gain; use --engram q8."
  fi
  if [ "$ENGRAM" != "bundled" ] && [ "$M_REPO" != "unsloth/Qwen4-35B-A3B-GGUF" ]; then
    warn "--engram ${ENGRAM} is ignored for profile ${PROFILE}; it already ships a Q8 Engram."
  fi

  say "Profile: ${PROFILE}"
  say "Model:   ${M_REPO}"
  say "Resident:${M_RESIDENT} GB · Download: ${M_DOWNLOAD} GB · Engram: ${M_ENGRAAM}"

  prepare_model_dir
  run mkdir -p "$DATA_DIR" "$MODEL_DIR" "$BIN_DIR"

  if [ "$RUNTIME" = "mlx" ]; then
    install_mlx_runtime
  else
    install_llama
    detect_llama_caps
  fi
  install_agent
  if [ "$WITH_PI_RUST" = "1" ] && [ "$AGENT" != "pi_rust_parity" ]; then
    install_pi_rust_parity || warn "pi-rust install skipped"
  fi
  download_model
  merge_models_json
  write_env
  write_start_script
  install_launcher

  if [ "$WITH_SHIFTER" = "1" ]; then
    say "Installing shifter-780m alongside llama.cpp..."
    SHIFTER_ARGS=(--model-dir "${MODEL_DIR}/qwen4-shifter" --port "$SHIFTER_PORT" --variant "$SHIFTER_VARIANT")
    [ "$NO_MODEL" = "1" ] && SHIFTER_ARGS+=(--no-model)
    [ "$DRY_RUN" = "1" ] && SHIFTER_ARGS+=(--dry-run)
    [ "$ASSUME_YES" = "1" ] && SHIFTER_ARGS+=(--yes)
    [ "$FORCE" = "1" ] && SHIFTER_ARGS+=(--force)
    run "$ROOT/scripts/install-shifter.sh" "${SHIFTER_ARGS[@]}"
  fi

  if [ "$RUNTIME" != "mlx" ]; then
    say "Selecting runtime..."
    RUNTIME_ARGS=(--data-dir "$DATA_DIR" --llama-port "$PORT" select auto)
    [ "$DRY_RUN" = "1" ] && RUNTIME_ARGS+=(--dry-run)
    [ "$NO_CONFIG" = "1" ] && RUNTIME_ARGS+=(--no-config)
    run "$ROOT/scripts/runtime.sh" "${RUNTIME_ARGS[@]}"
  fi

  if [ "$TUNE_UMA" = "1" ]; then
    say "Applying unified-memory boot settings..."
    if [ "$DRY_RUN" = "1" ]; then
      run "$ROOT/scripts/amd-uma.sh" --apply --yes --dry-run
    else
      run "$ROOT/scripts/amd-uma.sh" --apply --yes
    fi
  fi

  if [ "$VERIFY" = "1" ] && [ "$DRY_RUN" = "0" ]; then
    if [ -f "$DATA_DIR/runtime.env" ]; then
      # shellcheck disable=SC1090
      . "$DATA_DIR/runtime.env"
      PORT="${FREE_PI_PORT:-$PORT}"
    fi
    VERIFY_START="$DATA_DIR/start-active.sh"
    [ -x "$VERIFY_START" ] || VERIFY_START="$START_SCRIPT"
    say "Starting selected runtime for verification..."
    "$VERIFY_START" >"${DATA_DIR}/server.log" 2>&1 &
    SERVER_PID="$!"
    HEALTH_OK="0"
    i=0
    while [ "$i" -lt 90 ]; do
      if curl -fsS "http://127.0.0.1:${PORT}/health" >/dev/null 2>&1; then
        HEALTH_OK="1"
        break
      fi
      i=$((i + 2))
      sleep 2
    done
    if [ "$HEALTH_OK" = "1" ]; then
      say "Health check OK"
    else
      warn "health check did not become ready; see ${DATA_DIR}/server.log"
    fi
    kill "$SERVER_PID" 2>/dev/null || true
  fi

  print_summary
}

main "$@"
