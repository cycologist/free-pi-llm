#!/usr/bin/env bash
# Deferred-driver boot for the eGPU dock (docs/egpu-boot.md, "Branch C").
#
# Problem: when the BosGame (Titan Ridge) dock is powered on *before* the
# laptop boots, amdgpu probes it while the tunnel link is still training and
# the GPU firmware init fails (SMU bus error, MES REMOVE_QUEUE timeouts).
# The same dock hot-plugged after login initialises cleanly.
#
# Fix strategy: boot with amdgpu blacklisted, so the broken-at-boot GPU is
# never probed. After boot, "load" brings the driver up and, if needed,
# simulates a hot-plug by removing and re-scanning the dock's PCIe subtree,
# which retrains the tunnel link the same way a real unplug/plug does.
#
#   sudo ./scripts/egpu-deferred.sh install    # add the rEFInd boot entry
#   sudo ./scripts/egpu-deferred.sh load       # after boot: load amdgpu
#   sudo ./scripts/egpu-deferred.sh replug     # only if load still shows errors
#   ./scripts/egpu-deferred.sh status          # what state are we in?
#   sudo ./scripts/egpu-deferred.sh uninstall  # remove the boot entry again
#
# Boot flow with the dock powered on:
#   1. reboot, pick the "Boot (eGPU deferred)" entry in the rEFInd submenu
#      (select the kernel and press F2/Tab to open the submenu);
#   2. the desktop starts on the basic framebuffer (slow, software-rendered);
#   3. log in, then run:  sudo ~/python/free_pi_llm/scripts/egpu-deferred.sh load
#   4. it prints either "OK" or the exact next step.
set -euo pipefail

SELF="$(readlink -f "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "$SELF")" && pwd)"

REFIND_CONF="/boot/refind_linux.conf"
BACKUP="${REFIND_CONF}.branchc.bak"
LABEL='Boot (eGPU deferred)'
BLACKLIST='module_blacklist=amdgpu'

EGPU_ADDR='0000:66:00.0'
# The dock's topmost PCIe port on the host bus (child of the AMD USB4 router).
# remove+rescan of this device re-trains the tunnel link, like a hot-plug.
UPSTREAM_HOSTPORT='0000:00:04.1'

die() { echo "egpu-deferred: $*" >&2; exit 1; }
info() { echo "egpu-deferred: $*"; }

need_root() {
    [ "$(id -u)" -eq 0 ] || die "this action needs root: sudo $SELF $1"
}

# ---------------------------------------------------------------- helpers

cmdline_has_blacklist() { grep -qw 'module_blacklist=amdgpu' /proc/cmdline; }

amdgpu_loaded() { grep -qw '^amdgpu' /proc/modules || test -d /sys/module/amdgpu; }

egpu_bound() { test -d "/sys/bus/pci/devices/${EGPU_ADDR}/driver"; }

egpu_driver() {
    readlink "/sys/bus/pci/devices/${EGPU_ADDR}/driver" 2>/dev/null | xargs -r basename
}

# Count GPU-firmware bring-up failures for the eGPU in the current boot.
mes_errors() {
    journalctl -b -k --no-pager 2>/dev/null \
        | grep -c "amdgpu ${EGPU_ADDR}: MES failed\|amdgpu ${EGPU_ADDR}: SMU: bus error" \
        || true
}

# Walk the parent chain from the eGPU up to the first device whose parent is
# the host USB4 router. That is the dock's upstream port on the host bus.
dock_upstream() {
    local dev="$EGPU_ADDR" parent
    while true; do
        parent="$(basename "$(readlink -f "/sys/bus/pci/devices/${dev}/..")")"
        case "$parent" in
            ${UPSTREAM_HOSTPORT}) echo "$dev"; return 0 ;;
            0000:00:*) die "no tunnel port found above ${EGPU_ADDR} (got $parent)" ;;
            *) dev="$parent" ;;
        esac
    done
}

tb_device() {
    # Latest enumerated Thunderbolt device path, e.g. /sys/bus/thunderbolt/devices/1-2
    local d
    for d in /sys/bus/thunderbolt/devices/[0-9]*-[0-9]*; do
        [ -d "$d" ] && [ -f "$d/device_name" ] && { echo "$d"; return 0; }
    done
    return 1
}

verify_egpu() {
    if ! egpu_bound; then
        info "eGPU ${EGPU_ADDR}: NOT bound to a driver"
        return 1
    fi
    local drv; drv="$(egpu_driver)"
    local err; err="$(mes_errors)"
    info "eGPU ${EGPU_ADDR}: bound to ${drv}, ${err} firmware error(s) this boot"
    [ "$drv" = "amdgpu" ] && [ "$err" -eq 0 ]
}

# ---------------------------------------------------------------- install

install() {
    need_root install
    [ -f "$REFIND_CONF" ] || die "$REFIND_CONF not found - is /boot the ESP (vfat) on this setup?"

    if grep -Fq "\"${LABEL}\"" "$REFIND_CONF"; then
        info "entry \"${LABEL}\" already present in $REFIND_CONF - nothing to do"
        return 0
    fi

    if [ ! -f "$BACKUP" ]; then
        cp -a "$REFIND_CONF" "$BACKUP"
        info "backup written: $BACKUP"
    fi

    # Copy the standard-options line and append the blacklist. rEFInd reads
    # this file at boot time; the submenu then shows the extra entry for both
    # kernels in /boot (vmlinuz-linux and vmlinuz-linux-cachyos-lts).
    # Line format: "label"<spaces>"options" -> options are the 4th quoted field.
    local opts
    opts="$(awk -F'"' 'NR==1{print $4}' "$REFIND_CONF")"
    [ -n "$opts" ] || die "could not read the standard options line from $REFIND_CONF"
    printf '"%s"\t"%s %s"\n' "$LABEL" "$opts" "$BLACKLIST" >> "$REFIND_CONF"

    info "added entry \"${LABEL}\" to $REFIND_CONF"
    echo "---- new file ----"
    cat "$REFIND_CONF"
    info "next boot: select the kernel in rEFInd, press F2/Tab, choose \"${LABEL}\"."
}

uninstall() {
    need_root uninstall
    [ -f "$BACKUP" ] || die "no backup at $BACKUP - nothing this script installed"
    cp -a "$BACKUP" "$REFIND_CONF"
    rm -f "$BACKUP"
    info "restored $REFIND_CONF from backup; boot entry removed."
}

# ---------------------------------------------------------------- runtime

# Load amdgpu and check the eGPU. If firmware init failed at boot, offer the
# software replug.
load() {
    need_root load

    if amdgpu_loaded; then
        info "amdgpu is already loaded"
    else
        info "loading amdgpu ..."
        modprobe amdgpu
        sleep 3
    fi

    if verify_egpu; then
        info "OK - eGPU initialised cleanly."
        echo "  next: sudo systemctl restart sddm   (if the desktop is still on the fallback framebuffer)"
        echo "  then: ~/python/free_pi_llm/scripts/runtime.sh start"
        return 0
    fi

    info "eGPU did not come up cleanly - trying the software replug ..."
    replug_inner
}

# remove + rescan of the dock's PCIe subtree = retrain the tunnel link,
# the software equivalent of switching the dock off and on.
replug_inner() {
    local up tb auth

    # Drop any driver binding first, so the rescan starts clean.
    if egpu_bound; then
        echo "$EGPU_ADDR" > "/sys/bus/pci/devices/${EGPU_ADDR}/driver/unbind" 2>/dev/null || true
    fi

    up="$(dock_upstream)"
    info "removing ${up} (dock PCIe subtree) ..."
    echo 1 > "/sys/bus/pci/devices/${up}/remove"
    sleep 2

    # A removed tunnel can drop the Thunderbolt authorisation; re-approve it
    # if the device is still known to the manager.
    if tb="$(tb_device)"; then
        auth="$(cat "${tb}/authorized" 2>/dev/null || echo 0)"
        if [ "$auth" != "1" ]; then
            info "re-authorising Thunderbolt device ${tb##*/} ..."
            echo 1 > "${tb}/authorized" || die "could not re-authorise ${tb} - switch the dock off, wait 5 s, switch it on, then run: sudo $SELF load"
        fi
    fi

    info "re-scanning PCI bus ..."
    echo 1 > /sys/bus/pci/rescan
    sleep 5

    if ! test -d "/sys/bus/pci/devices/${EGPU_ADDR}"; then
        echo 1 > /sys/bus/pci/rescan
        sleep 5
    fi

    if ! test -d "/sys/bus/pci/devices/${EGPU_ADDR}"; then
        die "eGPU did not come back on the bus. Power-cycle the dock (off, 5 s, on), wait for USB ticks to stop, then run: sudo $SELF load"
    fi

    modprobe amdgpu 2>/dev/null || true
    sleep 5

    if verify_egpu; then
        info "OK - the replug retrained the link and the eGPU initialised cleanly."
        echo "  next: sudo systemctl restart sddm   (if the desktop is still on the fallback framebuffer)"
        echo "  then: ~/python/free_pi_llm/scripts/runtime.sh start"
    else
        die "still failing (${err:-} errors). Last resort: power-cycle the dock physically, then run: sudo $SELF load"
    fi
}

replug() {
    need_root replug
    replug_inner
}

status() {
    echo "== boot"
    if cmdline_has_blacklist; then
        echo "  mode:     deferred (amdgpu blacklisted at boot - expected with the \"${LABEL}\" entry)"
    else
        echo "  mode:     normal (amdgpu probed at boot, if the dock was powered on)"
    fi
    echo "== driver"
    if amdgpu_loaded; then echo "  amdgpu:   loaded"; else echo "  amdgpu:   NOT loaded"; fi
    echo "== eGPU (${EGPU_ADDR})"
    if test -d "/sys/bus/pci/devices/${EGPU_ADDR}"; then
        if egpu_bound; then
            echo "  bound:    yes ($(egpu_driver))"
        else
            echo "  bound:    no (device present, no driver)"
        fi
        printf '  link:     %s x %s\n' \
            "$(cat /sys/bus/pci/devices/${EGPU_ADDR}/current_link_speed 2>/dev/null)" \
            "$(cat /sys/bus/pci/devices/${EGPU_ADDR}/current_link_width 2>/dev/null)"
        echo "  fw errors: $(mes_errors)"
    else
        echo "  present:  no (dock off, or replug failed)"
    fi
    echo "== suggestion"
    if cmdline_has_blacklist && amdgpu_loaded && verify_egpu; then
        echo "  all good - start the runtime if needed: scripts/runtime.sh start"
    elif cmdline_has_blacklist && ! amdgpu_loaded; then
        echo "  run: sudo $SELF load"
    elif mes_errors | grep -qv '^0$'; then
        echo "  firmware errors present: sudo $SELF replug"
    fi
}

case "${1:-status}" in
    install)   install ;;
    uninstall) uninstall ;;
    load)      load ;;
    replug)    replug ;;
    status)    status ;;
    *) die "usage: $SELF {install|uninstall|load|replug|status}" ;;
esac
