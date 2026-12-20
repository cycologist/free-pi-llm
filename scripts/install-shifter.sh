#!/usr/bin/env bash
# Install shifter-780m alongside llama.cpp. Shifter is a Vulkan engine tuned for
# the Radeon 780M (gfx1103), not a general llama.cpp replacement. It uses the
# same Mesa RADV Vulkan driver; no ROCm stack is required.
#
# Pinned source: busterwood/shifter-780m @ 61a7e160f92b49a4d0792c06c9c5dea26bd2e905
#
# Two Qwen4-35B-A3B SHI4 checkpoints are supported (both are downloaded by
# default; select with `--variant chris|swift` or `runtime.sh select shifter
# --shifter-model ...`):
#
#   chris  chrisjaustin/Qwen4-35B-A3B-SHI4-GGUF  (SHI4 + SQ6 head)
#   swift  luispabon/Swift-Qwen4-35B-A3B-SHI4-GGUF (Swift community checkpoint)
#
# See docs/shifter.md.
set -euo pipefail

DATA_DIR="${HOME}/.local/share/free-pi-llm"
MODEL_DIR="${FREE_PI_SHIFTER_MODEL_DIR:-${DATA_DIR}/models/qwen4-shifter}"
SRC_DIR="${DATA_DIR}/src/shifter-780m"
BIN_DIR="${HOME}/.local/bin"
PORT="${FREE_PI_SHIFTER_PORT:-8081}"
COMMIT="${SHIFTER_COMMIT:-61a7e160f92b49a4d0792c06c9c5dea26bd2e905}"
VARIANT="all"
NO_MODEL="0"
SKIP_DEPS="0"
FORCE="0"
DRY_RUN="0"
ASSUME_YES="0"
MODE="install"
RAM_GIB="$(awk '/MemTotal/ {print int($2/1024/1024)}' /proc/meminfo 2>/dev/null || echo 0)"
CAPACITY="204800"
[ "$RAM_GIB" -ge 80 ] || CAPACITY="131072"

say()  { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }
run() {
  if [ "$DRY_RUN" = "1" ]; then
    printf '+'; printf ' %q' "$@"; printf '\n'
  else
    "$@"
  fi
}
have() { command -v "$1" >/dev/null 2>&1; }

usage() {
  cat <<'USAGE'
install-shifter.sh — build/install shifter-780m next to llama.cpp

Usage:
  ./scripts/install-shifter.sh [options]

Options:
  --variant NAME        checkpoint(s) to download: all (default), chris, swift
  --no-model            install engine + server, skip SHI4 model downloads
  --model-dir DIR       model directory (default: ~/.local/share/free-pi-llm/models/qwen4-shifter)
  --src-dir DIR         source/build directory (default: ~/.local/share/free-pi-llm/src/shifter-780m)
  --port PORT           server port (default: 8081)
  --skip-deps           do not install distro packages; use what is present
  --force               rebuild even if build/engine exists; allow non-780M
  --dry-run             print commands, do not change anything
  --yes                 assume yes for package install and model downloads
  --check               report detected hardware/paths and exit
  -h, --help            this help

Checkpoints:
  chris  chrisjaustin/Qwen4-35B-A3B-SHI4-GGUF   SHI4 + SQ6 head + Q8 Engram + mmproj
  swift  luispabon/Swift-Qwen4-35B-A3B-SHI4-GGUF Swift checkpoint + Swift Engram + mmproj
  all    both (default, ~86 GB total download)

Requirements:
  Linux x86_64, Radeon 780M (gfx1103) recommended, Vulkan RADV, glslc,
  C++20 compiler, cmake/make, Python 3 with venv, and ~90 GB free for both
  checkpoints. The engine itself is ~31 MB.
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --variant) VARIANT="${2:-}"; shift 2 ;;
    --no-model) NO_MODEL="1"; shift ;;
    --model-dir) MODEL_DIR="${2:-}"; shift 2 ;;
    --src-dir) SRC_DIR="${2:-}"; shift 2 ;;
    --port) PORT="${2:-}"; shift 2 ;;
    --skip-deps) SKIP_DEPS="1"; shift ;;
    --force) FORCE="1"; shift ;;
    --dry-run) DRY_RUN="1"; shift ;;
    --yes) ASSUME_YES="1"; shift ;;
    --check) MODE="check"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1 (use --help)" ;;
  esac
done
case "$PORT" in *[!0-9]*|"") die "--port must be an integer" ;; esac
case "$VARIANT" in
  all|chris|swift) ;;
  *) die "--variant must be all, chris or swift" ;;
esac

OS="$(uname -s)"; ARCH="$(uname -m)"
[ "$OS" = "Linux" ] || die "shifter-780m is Linux-only (Vulkan/RADV)"
[ "$ARCH" = "x86_64" ] || die "shifter-780m is x86_64-only"

CPU="$(lscpu 2>/dev/null | awk -F: '/Model name/ {gsub(/^[ \t]+/, "", $2); print $2; exit}')"
IS_780M="0"
if printf '%s\n' "$CPU" | grep -qiE '7840U|7640U|7940HS|8845HS|8745HS|Radeon 780M|Phoenix'; then IS_780M="1"; fi
if have lspci && lspci -nn 2>/dev/null | grep -qiE '1002:15bf|Radeon 780M'; then IS_780M="1"; fi
GPU_LINE="$(lspci -nn 2>/dev/null | grep -Ei 'VGA|Display|3D' | head -1 || true)"
VULKAN_DEV="$(vulkaninfo --summary 2>/dev/null | awk -F= '/deviceName/ {gsub(/^[ \t]+/,"",$2); print $2; exit}' || true)"

say "shifter-780m installer"
say "----------------------"
say "source:   ${SRC_DIR}"
say "models:   ${MODEL_DIR}"
say "variants: ${VARIANT}"
say "port:     ${PORT}"
say "context:  ${CAPACITY} tokens"
say "commit:   ${COMMIT}"
say "GPU:      ${GPU_LINE:-unknown}"
say "Vulkan:   ${VULKAN_DEV:-not detected}"
if [ "$IS_780M" = "1" ]; then
  say "target:   Radeon 780M / gfx1103 detected"
else
  warn "Radeon 780M not detected; Shifter is tuned for it (use --force to continue)"
fi
if [ "$MODE" = "check" ]; then
  say "mode:     check only"
  exit 0
fi
[ "$IS_780M" = "1" ] || [ "$FORCE" = "1" ] || die "refusing to install on an unverified GPU; use --force to override"

# ---------------------------------------------------------------- dependencies

missing=()
[ -f /usr/include/vulkan/vulkan.h ] || missing+=("vulkan headers")
have glslc || missing+=("glslc")
have cmake || missing+=("cmake")
have make || missing+=("make")
have g++ || missing+=("g++")
have git || missing+=("git")
have python3 || missing+=("python3")

install_pkgs() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  elif have sudo; then
    sudo "$@"
  else
    die "package install needs root/sudo (or re-run with --skip-deps)"
  fi
}

if [ "${#missing[@]}" -gt 0 ]; then
  say "missing:  ${missing[*]}"
  if [ "$SKIP_DEPS" = "1" ]; then
    warn "continuing with --skip-deps; the build may fail"
  else
    if [ "$ASSUME_YES" = "0" ] && [ "$DRY_RUN" = "0" ]; then
      printf 'Install distro packages for the missing build dependencies? [y/N] '
      read -r answer || answer=""
      case "$answer" in y|Y|yes|YES) ;; *) die "aborted (or re-run with --skip-deps)" ;; esac
    fi
    if have pacman; then
      run install_pkgs pacman -S --needed --noconfirm \
        base-devel cmake git python vulkan-headers vulkan-icd-loader vulkan-tools shaderc glslang
    elif have apt-get; then
      run install_pkgs apt-get update
      run install_pkgs apt-get install -y \
        build-essential cmake git python3 python3-venv libvulkan-dev vulkan-tools glslc
    elif have dnf; then
      run install_pkgs dnf install -y \
        gcc-c++ make cmake git python3 vulkan-loader-devel vulkan-tools glslc
    elif have zypper; then
      run install_pkgs zypper install -y \
        gcc-c++ make cmake git python3 vulkan-devel vulkan-tools glslc
    else
      die "no supported package manager; install Vulkan headers/glslc/cmake/g++/python3 manually"
    fi
  fi
fi

# ---------------------------------------------------------------- source

if [ ! -d "$SRC_DIR/.git" ]; then
  run mkdir -p "$(dirname "$SRC_DIR")"
  run git clone https://github.com/busterwood/shifter-780m.git "$SRC_DIR"
fi
if [ "$DRY_RUN" = "0" ]; then
  git -C "$SRC_DIR" fetch --depth 1 origin "$COMMIT" >/dev/null 2>&1 || true
  git -C "$SRC_DIR" checkout --detach "$COMMIT"
  say "checked out: $(git -C "$SRC_DIR" rev-parse --short HEAD)"
else
  say "+ git -C $SRC_DIR fetch --depth 1 origin $COMMIT && git -C $SRC_DIR checkout --detach $COMMIT"
fi

VULKAN_CFLAGS=""
if [ ! -f /usr/include/vulkan/vulkan.h ]; then
  warn "system Vulkan headers not found; using a local Vulkan-Headers checkout"
  if [ ! -d "$SRC_DIR/third_party/Vulkan-Headers/.git" ]; then
    run git clone --depth 1 https://github.com/KhronosGroup/Vulkan-Headers.git "$SRC_DIR/third_party/Vulkan-Headers"
  fi
  VULKAN_CFLAGS="-I${SRC_DIR}/third_party/Vulkan-Headers/include"
fi

if [ "$FORCE" = "1" ] || [ ! -x "$SRC_DIR/build/engine" ]; then
  say "building the Vulkan engine..."
  run make -C "$SRC_DIR" -j"$(nproc)" \
    CXXFLAGS="-O2 -g -std=c++20 -Wall -Wextra -Wshadow -Wno-missing-field-initializers ${VULKAN_CFLAGS}"
else
  say "engine already built: $SRC_DIR/build/engine (use --force to rebuild)"
fi

# ---------------------------------------------------------------- python env

VENV="$SRC_DIR/.venv"
if [ ! -x "$VENV/bin/python" ]; then
  run python3 -m venv "$VENV"
fi
run "$VENV/bin/python" -m pip install --upgrade --disable-pip-version-check pip
run "$VENV/bin/pip" install --disable-pip-version-check \
  numpy "tokenizers<1" jinja2 pillow huggingface_hub

# ---------------------------------------------------------------- models

chris_files_complete() {
  [ -f "$MODEL_DIR/chris/Qwen4-35B-A3B-SHI4.gguf" ] &&
    [ -f "$MODEL_DIR/chris/engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file" ] &&
    [ -f "$MODEL_DIR/chris/mmproj-F16.gguf" ]
}
swift_files_complete() {
  [ -f "$MODEL_DIR/swift/Swift-Qwen4-35B-A3B-SHI4.gguf" ] &&
    [ -f "$MODEL_DIR/swift/engram/Swift-Qwen4-35B-A3B-engram-Q8_0.gguf_file" ] &&
    [ -f "$MODEL_DIR/swift/mmproj-BF16.gguf" ]
}

want_chris="0"; want_swift="0"
case "$VARIANT" in
  all) want_chris="1"; want_swift="1" ;;
  chris) want_chris="1" ;;
  swift) want_swift="1" ;;
esac

if [ "$NO_MODEL" = "0" ]; then
  need_chris="$want_chris"; need_swift="$want_swift"
  if [ "$want_chris" = "1" ] && chris_files_complete; then
    say "chris checkpoint already present; skipping download"
    need_chris="0"
  fi
  if [ "$want_swift" = "1" ] && swift_files_complete; then
    say "swift checkpoint already present; skipping download"
    need_swift="0"
  fi
  if [ "$need_chris" = "1" ] || [ "$need_swift" = "1" ]; then
    if [ "$DRY_RUN" = "0" ]; then
      mkdir -p "$MODEL_DIR"
      free_gib="$(df -Pk "$MODEL_DIR" | awk 'NR==2 {print int($4/1024/1024)}')"
      say "free space: ${free_gib} GiB (need ~45 GiB per checkpoint)"
      [ "$free_gib" -ge 45 ] || warn "free space may be insufficient for the SHI4 + Engram + mmproj downloads"
      if [ "$ASSUME_YES" = "0" ]; then
        printf 'Download the selected SHI4 checkpoint(s) (~43 GB each)? [y/N] '
        read -r answer || answer=""
        case "$answer" in y|Y|yes|YES) ;; *) die "aborted (use --no-model to install only the engine)" ;; esac
      fi
    fi
    HF="$VENV/bin/hf"
    if [ "$need_chris" = "1" ]; then
      say "downloading chris checkpoint (SHI4 + SQ6 head + Q8 Engram + mmproj)..."
      run "$HF" download chrisjaustin/Qwen4-35B-A3B-SHI4-GGUF \
        Qwen4-35B-A3B-SHI4.gguf --local-dir "$MODEL_DIR/chris"
      run "$HF" download unsloth/Qwen4-35B-A3B-GGUF \
        engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file --local-dir "$MODEL_DIR/chris"
      run "$HF" download unsloth/Qwen4-35B-A3B-GGUF \
        mmproj-F16.gguf --local-dir "$MODEL_DIR/chris"
    fi
    if [ "$need_swift" = "1" ]; then
      say "downloading swift checkpoint (Swift SHI4 + Swift Q8 Engram + mmproj)..."
      run "$HF" download luispabon/Swift-Qwen4-35B-A3B-SHI4-GGUF \
        Swift-Qwen4-35B-A3B-SHI4.gguf --local-dir "$MODEL_DIR/swift"
      run "$HF" download luispabon/Swift-Qwen4-35B-A3B-SHI4-GGUF \
        engram/Swift-Qwen4-35B-A3B-engram-Q8_0.gguf_file --local-dir "$MODEL_DIR/swift"
      run "$HF" download luispabon/Swift-Qwen4-35B-A3B-SHI4-GGUF \
        mmproj-BF16.gguf --local-dir "$MODEL_DIR/swift"
    fi
  fi
else
  say "skipping model downloads (--no-model)"
fi

# ---------------------------------------------------------------- launchers

START_SCRIPT="$DATA_DIR/start-shifter.sh"
ENV_SCRIPT="$DATA_DIR/shifter-env.sh"
if [ "$DRY_RUN" = "1" ]; then
  say "+ write $START_SCRIPT"
  say "+ write $ENV_SCRIPT"
else
  mkdir -p "$DATA_DIR" "$BIN_DIR"
  cat > "$START_SCRIPT" <<START
#!/usr/bin/env bash
# Generated by free-pi-llm install-shifter.sh
# Usage: start-shifter.sh [chris|swift] [extra serve.py flags...]
set -euo pipefail
VARIANT="\${1:-\${SHIFTER_VARIANT:-chris}}"
if [ "\$#" -gt 0 ]; then shift; fi
case "\$VARIANT" in
  chris)
    MODEL="\${SHIFTER_CHRIS_MODEL:-$MODEL_DIR/chris/Qwen4-35B-A3B-SHI4.gguf}"
    ENGRAM="\${SHIFTER_CHRIS_ENGRAM:-$MODEL_DIR/chris/engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file}"
    MMPROJ="\${SHIFTER_CHRIS_MMPROJ:-$MODEL_DIR/chris/mmproj-F16.gguf}"
    ;;
  swift)
    MODEL="\${SHIFTER_SWIFT_MODEL:-$MODEL_DIR/swift/Swift-Qwen4-35B-A3B-SHI4.gguf}"
    ENGRAM="\${SHIFTER_SWIFT_ENGRAM:-$MODEL_DIR/swift/engram/Swift-Qwen4-35B-A3B-engram-Q8_0.gguf_file}"
    MMPROJ="\${SHIFTER_SWIFT_MMPROJ:-$MODEL_DIR/swift/mmproj-BF16.gguf}"
    ;;
  *)
    printf 'error: unknown Shifter variant: %s (use chris or swift)\\n' "\$VARIANT" >&2
    exit 1
    ;;
esac
[ -f "\$MODEL" ] || { printf 'error: model missing: %s\\n' "\$MODEL" >&2; exit 1; }
PORT="\${SHIFTER_PORT:-\${PORT:-$PORT}}"
CAPACITY="\${SHIFTER_CAPACITY:-$CAPACITY}"
ARGS=(
  --model "\$MODEL"
  --engram "\$ENGRAM"
  --mmproj "\$MMPROJ"
  --engine "$SRC_DIR/build/engine"
  --name "qwen4-35b-a3b-shi4-\$VARIANT"
  --host 127.0.0.1 --port "\$PORT" --capacity "\$CAPACITY"
  --spec-k 3 --mtp-vocab 65536
)
exec "$VENV/bin/python" "$SRC_DIR/serve.py" "\${ARGS[@]}" "\$@"
START
  chmod +x "$START_SCRIPT"
  for v in chris swift; do
    cat > "$DATA_DIR/start-shifter-$v.sh" <<WRAP
#!/usr/bin/env bash
exec "$START_SCRIPT" "$v" "\$@"
WRAP
    chmod +x "$DATA_DIR/start-shifter-$v.sh"
  done
  cat > "$ENV_SCRIPT" <<ENV
# generated by free-pi-llm install-shifter.sh
export SHIFTER_BASE_URL="http://127.0.0.1:$PORT/v1"
export SHIFTER_MODEL_ID="qwen4-35b-a3b-shi4-chris"
export SHIFTER_VARIANT="chris"
export SHIFTER_START_SCRIPT="$START_SCRIPT"
export SHIFTER_PORT="$PORT"
export SHIFTER_CHRIS_MODEL="$MODEL_DIR/chris/Qwen4-35B-A3B-SHI4.gguf"
export SHIFTER_CHRIS_ENGRAM="$MODEL_DIR/chris/engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file"
export SHIFTER_CHRIS_MMPROJ="$MODEL_DIR/chris/mmproj-F16.gguf"
export SHIFTER_SWIFT_MODEL="$MODEL_DIR/swift/Swift-Qwen4-35B-A3B-SHI4.gguf"
export SHIFTER_SWIFT_ENGRAM="$MODEL_DIR/swift/engram/Swift-Qwen4-35B-A3B-engram-Q8_0.gguf_file"
export SHIFTER_SWIFT_MMPROJ="$MODEL_DIR/swift/mmproj-BF16.gguf"
ENV
  chmod +x "$ENV_SCRIPT"
fi

say ""
say "installed: $START_SCRIPT"
say "wrappers:  $DATA_DIR/start-shifter-chris.sh, $DATA_DIR/start-shifter-swift.sh"
say "models:    $MODEL_DIR/{chris,swift}"
say "select:    ./scripts/runtime.sh select shifter --shifter-model chris|swift"
say "health:    curl http://127.0.0.1:${PORT}/health"
say "note:      Shifter is a second runtime on the same Mesa RADV Vulkan stack;"
say "           llama.cpp remains available via runtime.sh select llamacpp."
