#!/usr/bin/env bash
# AMD 7040 / Radeon 780M unified-memory (GTT) diagnostic and boot tuner.
#
# Default is read-only. Use --apply to edit the detected bootloader, with a
# timestamped backup, then reboot. The current kernel's TTM knobs are:
#   ttm.pages_limit      hard cap, in 4 KiB pages
#   ttm.page_pool_size   initial/reserved pool, in 4 KiB pages
# amdgpu.gttsize is deprecated and amdttm.* is not a module on current kernels.
set -euo pipefail

MODE="check"
GTT_GIB=""
ASSUME_YES="0"
DRY_RUN="0"
LOCKUP_TIMEOUT=""

say()  { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'USAGE'
amd-uma.sh — inspect or tune unified memory (GTT) for AMD 7040 / Radeon 780M

Usage:
  ./scripts/amd-uma.sh [--check]
  sudo ./scripts/amd-uma.sh --apply [--gtt-gib N] [--yes] [--dry-run]
  sudo ./scripts/amd-uma.sh --apply --lockup-timeout 600000

Options:
  --check                 read-only report (default)
  --apply                 edit rEFInd/GRUB/systemd-boot cmdline, with backup
  --gtt-gib N             target GTT in GiB (default: 64 on 96 GB, 40 on 64 GB,
                          16 on 32 GB)
  --lockup-timeout MS     optionally add amdgpu.lockup_timeout=MS (e.g. 600000)
  --yes                   do not prompt before editing
  --dry-run               with --apply: print planned edits, change nothing
  -h, --help              this help

Notes:
  * 1 GiB of GTT = 262144 pages of 4 KiB.
  * Leave 16–24 GiB of RAM for Linux, the desktop, and page cache.
  * A reboot is required after --apply. Verify with:
      cat /sys/module/ttm/parameters/pages_limit
      journalctl -k -b | grep 'GTT memory ready'
  * This script does not change the BIOS/UMA carve-out. GTT is the dynamic
    pool that matters for a 20–40 GiB model on a 780M.
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --check) MODE="check"; shift ;;
    --apply) MODE="apply"; shift ;;
    --gtt-gib) GTT_GIB="${2:-}"; shift 2 ;;
    --lockup-timeout) LOCKUP_TIMEOUT="${2:-}"; shift 2 ;;
    --yes) ASSUME_YES="1"; shift ;;
    --dry-run) DRY_RUN="1"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1 (use --help)" ;;
  esac
done

[ "$(uname -s)" = "Linux" ] || die "this script is Linux-only"
case "${GTT_GIB:-}" in
  "") ;;
  *[!0-9]*) die "--gtt-gib must be an integer" ;;
  *) [ "$GTT_GIB" -ge 8 ] || die "--gtt-gib must be at least 8" ;;
esac
case "${LOCKUP_TIMEOUT:-}" in
  "") ;;
  *[!0-9]*) die "--lockup-timeout must be an integer in milliseconds" ;;
esac

# ---------------------------------------------------------------- detection

RAM_KB="$(awk '/MemTotal/ {print $2}' /proc/meminfo)"
RAM_GIB=$((RAM_KB / 1024 / 1024))

CPU="$(lscpu 2>/dev/null | awk -F: '/Model name/ {gsub(/^[ \t]+/, "", $2); print $2; exit}')"
AMD7040="0"
if printf '%s\n' "$CPU" | grep -qiE '7840U|7640U|7940HS|8845HS|8745HS|Radeon 780M|Phoenix'; then
  AMD7040="1"
fi
if command -v lspci >/dev/null 2>&1 && lspci -nn 2>/dev/null | grep -qiE '1002:15bf|Radeon 780M'; then
  AMD7040="1"
fi

KLOG="$(journalctl -k -b 2>/dev/null || true)"
VRAM_MIB="$(printf '%s\n' "$KLOG" | awk '/VRAM: [0-9]+M/ && !found {for(i=1;i<=NF;i++) if($i ~ /^VRAM:$/) {v=$(i+1); gsub(/M/,"",v); print v; found=1}}')"
GTT_MIB="$(printf '%s\n' "$KLOG" | awk '/GTT memory ready/ && !found {for(i=1;i<=NF;i++) if($i ~ /^[0-9]+M$/) {v=$i; gsub(/M/,"",v); print v; found=1}}')"
if [ -z "${GTT_MIB:-}" ]; then
  for f in /sys/class/drm/card*/device/mem_info_gtt_total; do
    [ -r "$f" ] || continue
    GTT_MIB=$(( $(cat "$f") / 1024 / 1024 ))
    break
  done
fi
VRAM_MIB="${VRAM_MIB:-0}"
GTT_MIB="${GTT_MIB:-0}"

PAGES_LIMIT="$(cat /sys/module/ttm/parameters/pages_limit 2>/dev/null || echo 0)"
POOL_SIZE="$(cat /sys/module/ttm/parameters/page_pool_size 2>/dev/null || echo 0)"
PAGES_LIMIT_GIB=$((PAGES_LIMIT * 4096 / 1073741824))
POOL_SIZE_GIB=$((POOL_SIZE * 4096 / 1073741824))
GTT_GIB_ACTUAL=$((GTT_MIB / 1024))

CMDLINE="$(cat /proc/cmdline)"
BOOTLOADER="unknown"
BOOTFILE=""
if [ -f /boot/refind_linux.conf ]; then
  BOOTLOADER="rEFInd"; BOOTFILE="/boot/refind_linux.conf"
elif [ -f /etc/default/grub ]; then
  BOOTLOADER="GRUB"; BOOTFILE="/etc/default/grub"
elif [ -f /etc/kernel/cmdline ]; then
  BOOTLOADER="systemd-boot/UKI"; BOOTFILE="/etc/kernel/cmdline"
elif [ -d /boot/loader/entries ]; then
  BOOTLOADER="systemd-boot"; BOOTFILE="/boot/loader/entries"
fi

if [ -z "${GTT_GIB:-}" ]; then
  if [ "$RAM_GIB" -ge 80 ]; then GTT_GIB=64
  elif [ "$RAM_GIB" -ge 56 ]; then GTT_GIB=40
  elif [ "$RAM_GIB" -ge 28 ]; then GTT_GIB=16
  else die "32 GB minimum recommended; detected ${RAM_GIB} GiB"
  fi
fi
TARGET_PAGES=$((GTT_GIB * 262144))

has_amdttm=0
printf '%s\n' "$CMDLINE" | grep -qE '(^| )amdttm\.' && has_amdttm=1
amdttm_loaded=0
[ -d /sys/module/amdttm ] && amdttm_loaded=1
has_gttsize=0
printf '%s\n' "$CMDLINE" | grep -qE '(^| )amdgpu\.gttsize=' && has_gttsize=1

# ---------------------------------------------------------------- report

say "AMD UMA / GTT check"
say "------------------"
say "CPU:            ${CPU:-unknown}"
say "RAM:            ${RAM_GIB} GiB"
say "UMA VRAM:       ${VRAM_MIB} MiB (BIOS carve-out)"
say "GTT ready:      ${GTT_MIB} MiB (${GTT_GIB_ACTUAL} GiB)"
say "pages_limit:    ${PAGES_LIMIT} pages = ${PAGES_LIMIT_GIB} GiB"
say "page_pool_size: ${POOL_SIZE} pages = ${POOL_SIZE_GIB} GiB"
say "Bootloader:     ${BOOTLOADER} (${BOOTFILE})"
say "Cmdline:        ${CMDLINE}"
say "Target:         ${GTT_GIB} GiB = ${TARGET_PAGES} pages"

[ "$AMD7040" = "1" ] || warn "this does not look like an AMD 7040 / Radeon 780M; inspect before applying"
if [ "$has_amdttm" = "1" ] && [ "$amdttm_loaded" = "0" ]; then
  warn "cmdline contains amdttm.* but no amdttm module is loaded on this kernel; those options are ignored"
fi
if [ "$has_gttsize" = "1" ]; then
  warn "amdgpu.gttsize is deprecated on current kernels; use ttm.pages_limit instead"
fi
if [ "$PAGES_LIMIT" -lt "$TARGET_PAGES" ]; then
  warn "GTT is below the ${GTT_GIB} GiB recommendation; 35B weights plus KV may be tight"
else
  say "ok: TTM cap is at least the ${GTT_GIB} GiB target"
fi
if [ "$POOL_SIZE" -lt "$((TARGET_PAGES * 6 / 10))" ]; then
  warn "page_pool_size is below 60% of the target; TTM may churn under load (equal to pages_limit is also common on APUs)"
fi
if [ "$GTT_MIB" -gt 0 ] && [ "$GTT_GIB_ACTUAL" -lt "$GTT_GIB" ]; then
  warn "the driver reports ${GTT_GIB_ACTUAL} GiB GTT, below the ${GTT_GIB} GiB target"
fi

say ""
say "Recommended cmdline additions:"
say "  ttm.pages_limit=${TARGET_PAGES} ttm.page_pool_size=${TARGET_PAGES}"
[ -n "${LOCKUP_TIMEOUT:-}" ] && say "  amdgpu.lockup_timeout=${LOCKUP_TIMEOUT}"
say "Then reboot and re-run: ./scripts/amd-uma.sh --check"

if [ "$MODE" = "check" ]; then
  say ""
  say "Read-only check complete. Use --apply (sudo) to edit ${BOOTLOADER}."
  exit 0
fi

# ---------------------------------------------------------------- apply

[ "$AMD7040" = "1" ] || die "refusing to apply on non-7040 hardware without --force (not implemented)"
if [ "$DRY_RUN" = "0" ] && [ "$(id -u)" -ne 0 ]; then
  command -v sudo >/dev/null 2>&1 || die "--apply needs root"
  say "Re-running with sudo..."
  exec sudo -- "$0" "$@"
fi

if [ "$ASSUME_YES" = "0" ] && [ "$DRY_RUN" = "0" ]; then
  printf 'Edit %s and add ttm.pages_limit=%s ttm.page_pool_size=%s? [y/N] ' "$BOOTFILE" "$TARGET_PAGES" "$TARGET_PAGES"
  read -r answer || answer=""
  case "$answer" in y|Y|yes|YES) ;; *) die "aborted" ;; esac
fi

apply_cmdline() {
  # $1 = file, $2 = mode (refind|grub|kernel|loader)
  python3 - "$1" "$2" "$TARGET_PAGES" "${LOCKUP_TIMEOUT:-}" "$DRY_RUN" <<'PY'
import os, re, shlex, sys, tempfile
path, mode, pages, lockup, dry = sys.argv[1:6]
pages = int(pages)
drop = re.compile(r'^(amdttm\.(pages_limit|page_pool_size)|amdgpu\.gttsize|ttm\.pages_limit|ttm\.page_pool_size|amdgpu\.lockup_timeout)=')
new = ['ttm.pages_limit=%d' % pages, 'ttm.page_pool_size=%d' % pages]
if lockup:
    new.append('amdgpu.lockup_timeout=%s' % lockup)

def fix_opts(text):
    try:
        opts = shlex.split(text)
    except ValueError:
        opts = text.split()
    opts = [o for o in opts if not drop.match(o)]
    opts.extend(new)
    return ' '.join(opts)

if mode == 'refind':
    s = open(path, encoding='utf-8').read()
    pat = re.compile(r'^("Boot with standard options"\s+")(.*)(")$', re.M)
    m = pat.search(s)
    if not m:
        raise SystemExit('could not find the rEFInd standard-options line')
    s = s[:m.start(2)] + fix_opts(m.group(2)) + s[m.end(2):]
elif mode == 'grub':
    s = open(path, encoding='utf-8').read()
    pat = re.compile(r'^(GRUB_CMDLINE_LINUX_DEFAULT=")(.*)(")$', re.M)
    m = pat.search(s)
    if not m:
        raise SystemExit('could not find GRUB_CMDLINE_LINUX_DEFAULT')
    s = s[:m.start(2)] + fix_opts(m.group(2)) + s[m.end(2):]
elif mode == 'kernel':
    s = fix_opts(open(path, encoding='utf-8').read().strip()) + '\n'
elif mode == 'loader':
    s = open(path, encoding='utf-8').read()
    s = re.sub(r'^(\s*options\s+)(.*)$', lambda m: m.group(1) + fix_opts(m.group(2)), s, flags=re.M)
else:
    raise SystemExit('unsupported mode')

if dry == '1':
    print('--- would write', path)
    print(s, end='' if s.endswith('\n') else '\n')
    raise SystemExit(0)

fd, tmp = tempfile.mkstemp(prefix='.amd-uma-', dir=os.path.dirname(path), text=True)
with os.fdopen(fd, 'w', encoding='utf-8') as f:
    f.write(s)
os.chmod(tmp, os.stat(path).st_mode)
os.replace(tmp, path)
print('wrote', path)
PY
}

backup() {
  [ "$DRY_RUN" = "1" ] && return
  stamp="$(date +%Y%m%d%H%M%S)"
  cp -a "$1" "$1.bak.$stamp"
  say "backup: $1.bak.$stamp"
}

case "$BOOTLOADER" in
  rEFInd)
    backup "$BOOTFILE"
    apply_cmdline "$BOOTFILE" refind
    ;;
  GRUB)
    backup "$BOOTFILE"
    apply_cmdline "$BOOTFILE" grub
    if [ "$DRY_RUN" = "0" ]; then
      if command -v grub-mkconfig >/dev/null 2>&1; then
        grub-mkconfig -o /boot/grub/grub.cfg
      elif command -v update-grub >/dev/null 2>&1; then
        update-grub
      else
        warn "GRUB config updated but no grub-mkconfig/update-grub found; regenerate grub.cfg manually"
      fi
    fi
    ;;
  systemd-boot/UKI)
    backup "$BOOTFILE"
    apply_cmdline "$BOOTFILE" kernel
    if [ "$DRY_RUN" = "0" ] && command -v mkinitcpio >/dev/null 2>&1; then
      mkinitcpio -P || warn "mkinitcpio -P failed; regenerate the UKI before rebooting"
    fi
    ;;
  systemd-boot)
    for f in /boot/loader/entries/*.conf; do
      [ -f "$f" ] || continue
      backup "$f"
      apply_cmdline "$f" loader
    done
    ;;
  *)
    die "unsupported bootloader; add ttm.pages_limit=${TARGET_PAGES} ttm.page_pool_size=${TARGET_PAGES} manually"
    ;;
esac

say ""
if [ "$DRY_RUN" = "1" ]; then
  say "Dry run complete; nothing changed."
else
  say "Boot config updated. Reboot, then run: ./scripts/amd-uma.sh --check"
  say "Rollback: restore the .bak.<timestamp> file and reboot."
fi
