#!/usr/bin/env bash
# Automatic eGPU recovery for boot with the dock powered on
# (docs/egpu-boot.md). No special boot entry, no manual steps.
#
# Problem: when the BosGame (Titan Ridge) dock is powered on *before* the
# laptop boots, amdgpu probes it while the tunnel link is still training and
# the GPU firmware init fails (SMU bus error, MES REMOVE_QUEUE timeouts).
# The same dock hot-plugged after login initialises cleanly.
#
# Fix: a oneshot systemd service runs before the graphical target on every
# boot. If the eGPU shows firmware errors, it replays the hot-plug in
# software: unbind the GPU, remove the dock's PCIe tunnel port
# (0000:62:00.0), re-authorise Thunderbolt, rescan, let the driver rebind.
# That retrains the tunnel link the same way a physical unplug/plug does.
# The desktop (always on the iGPU) is unaffected.
#
#   sudo ./scripts/egpu-deferred.sh install     # once
#   sudo ./scripts/egpu-deferred.sh uninstall   # remove again
#   ./scripts/egpu-deferred.sh status           # what state are we in?
#   sudo ./scripts/egpu-deferred.sh fix         # manual trigger (rarely needed)
set -euo pipefail

SELF="$(readlink -f "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "$SELF")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/.." && pwd)"

INSTALLED_BIN="/usr/local/sbin/free-pi-egpu"
UNIT_NAME="free-pi-egpu.service"
UNIT_FILE="/etc/systemd/system/${UNIT_NAME}"

EGPU_ADDR='0000:66:00.0'
# The dock's topmost PCIe port on the host bus (child of the AMD USB4 router).
# remove+rescan of this device re-trains the tunnel link, like a hot-plug.
UPSTREAM_HOSTPORT='0000:00:04.1'

die() { echo "egpu: $*" >&2; exit 1; }
info() { echo "egpu: $*"; }

need_root() {
    [ "$(id -u)" -eq 0 ] || die "this action needs root: sudo $SELF $1"
}

# ---------------------------------------------------------------- helpers

amdgpu_loaded() { test -d /sys/module/amdgpu; }

egpu_bound() { test -d "/sys/bus/pci/devices/${EGPU_ADDR}/driver"; }

egpu_driver() {
    readlink "/sys/bus/pci/devices/${EGPU_ADDR}/driver" 2>/dev/null | xargs -r basename
}

# Cumulative GPU-firmware bring-up failures for the eGPU in the current boot.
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
    local d
    for d in /sys/bus/thunderbolt/devices/[0-9]*-[0-9]*; do
        [ -d "$d" ] && [ -f "$d/device_name" ] && { echo "$d"; return 0; }
    done
    return 1
}

# ---------------------------------------------------------------- install

install() {
    need_root install
    [ -f "$SELF" ] || die "cannot resolve script path"

    info "installing helper at $INSTALLED_BIN ..."
    install -m 0755 "$SELF" "$INSTALLED_BIN"

    info "installing $UNIT_FILE ..."
    install -m 0644 /dev/null "$UNIT_FILE"
    {
        echo "[Unit]"
        echo "Description=free-pi-llm: re-initialise the eGPU if firmware bring-up failed at boot"
        echo "Documentation=file://${REPO}/docs/egpu-boot.md"
        echo "After=multi-user.target"
        echo "Before=graphical.target"
        echo ""
        echo "[Service]"
        echo "Type=oneshot"
        echo "ExecStart=${INSTALLED_BIN} fix"
        echo "TimeoutStartSec=90"
        echo ""
        echo "[Install]"
        echo "WantedBy=graphical.target"
    } > "$UNIT_FILE"

    systemctl daemon-reload
    systemctl enable "$UNIT_NAME" >/dev/null

    info "done. On every boot with the dock powered on, the service checks the"
    info "eGPU before the login screen starts and replays a hot-plug if the"
    info "firmware init failed. Boot normally, nothing else to do."
    echo
    "$INSTALLED_BIN" status || true
}

uninstall() {
    need_root uninstall
    systemctl disable --now "$UNIT_NAME" 2>/dev/null || true
    rm -f "$UNIT_FILE" "$INSTALLED_BIN"
    systemctl daemon-reload
    info "service removed. Boot behaviour is back to stock."
}

# ---------------------------------------------------------------- runtime

# The service entry point: fix the eGPU if it came up broken, else exit fast.
fix() {
    need_root fix

    # Dock may still be enumerating; wait up to 20 s for it to appear.
    local waited=0
    while [ "$waited" -lt 20 ]; do
        test -d "/sys/bus/pci/devices/${EGPU_ADDR}" && break
        sleep 2; waited=$((waited + 2))
    done
    if ! test -d "/sys/bus/pci/devices/${EGPU_ADDR}"; then
        info "no eGPU on the bus (dock off or not attached) - nothing to do"
        exit 0
    fi

    # Give amdgpu time to probe and the firmware retries to accumulate.
    local waited2=0
    while [ "$waited2" -lt 20 ] && ! egpu_bound; do
        sleep 2; waited2=$((waited2 + 2))
    done

    if egpu_bound && [ "$(mes_errors)" -eq 0 ]; then
        info "eGPU bound to $(egpu_driver) with 0 firmware errors - healthy, nothing to do"
        exit 0
    fi

    local e0; e0="$(mes_errors)"
    if [ "$e0" -gt 0 ]; then
        info "$e0 firmware error(s) at boot - replaying a hot-plug ..."
    else
        info "eGPU present but unbound - replaying a hot-plug ..."
    fi
    replug_inner "$e0"
}

# remove + rescan of the dock's PCIe subtree = retrain the tunnel link,
# the software equivalent of switching the dock off and on.
# Argument: the firmware-error count before the replug, for the delta check.
replug_inner() {
    local before="${1:-0}" up tb auth delta after

    if egpu_bound; then
        echo "$EGPU_ADDR" > "/sys/bus/pci/devices/${EGPU_ADDR}/driver/unbind" 2>/dev/null || true
    fi

    up="$(dock_upstream)"
    info "removing ${up} (dock PCIe subtree) ..."
    echo 1 > "/sys/bus/pci/devices/${up}/remove"
    sleep 2

    # A removed tunnel can drop the Thunderbolt authorisation; re-approve it.
    if tb="$(tb_device)"; then
        auth="$(cat "${tb}/authorized" 2>/dev/null || echo 0)"
        if [ "$auth" != "1" ]; then
            info "re-authorising Thunderbolt device ${tb##*/} ..."
            echo 1 > "${tb}/authorized" 2>/dev/null || true
        fi
    fi

    info "re-scanning PCI bus ..."
    echo 1 > /sys/bus/pci/rescan
    sleep 3
    if ! test -d "/sys/bus/pci/devices/${EGPU_ADDR}"; then
        echo 1 > /sys/bus/pci/rescan
        sleep 3
    fi
    if ! test -d "/sys/bus/pci/devices/${EGPU_ADDR}"; then
        die "eGPU did not come back on the bus (dock off, or link dead). Switch the dock off, wait 5 s, switch it on."
    fi

    amdgpu_loaded || modprobe amdgpu || true
    # wait for the driver to bind and for any new firmware errors to show up
    local w=0
    while [ "$w" -lt 15 ] && ! egpu_bound; do sleep 2; w=$((w + 2)); done

    sleep 8
    after="$(mes_errors)"
    delta=$(( after - before ))

    if egpu_bound && [ "$delta" -le 0 ]; then
        info "OK - replug retrained the link; eGPU bound to $(egpu_driver), no new firmware errors"
        exit 0
    fi

    die "replug did not fix it (${delta} new firmware error(s), bound: $(egpu_bound && echo yes || echo no)). Last resort: power-cycle the dock physically (off, 5 s, on)."
}

# ---------------------------------------------------------------- status

status() {
    echo "== boot service"
    if systemctl is-enabled "$UNIT_NAME" >/dev/null 2>&1; then
        echo "  $UNIT_NAME: enabled (auto-fix on boot)"
        echo "  last run:  $(systemctl show "$UNIT_NAME" -p ExecMainStatus -p ExecMainExitTimestamp --value 2>/dev/null | tr '\n' ' ')"
    else
        echo "  $UNIT_NAME: not installed - run: sudo $SELF install"
    fi
    echo "== eGPU (${EGPU_ADDR})"
    if test -d "/sys/bus/pci/devices/${EGPU_ADDR}"; then
        if egpu_bound; then
            echo "  bound:     yes ($(egpu_driver))"
        else
            echo "  bound:     no (device present, no driver)"
        fi
        printf '  link:      %s x %s\n' \
            "$(cat /sys/bus/pci/devices/${EGPU_ADDR}/current_link_speed 2>/dev/null)" \
            "$(cat /sys/bus/pci/devices/${EGPU_ADDR}/current_link_width 2>/dev/null)"
        echo "  fw errors: $(mes_errors) (cumulative this boot)"
    else
        echo "  present:   no (dock off or detached)"
    fi
    echo "== suggestion"
    if systemctl is-enabled "$UNIT_NAME" >/dev/null 2>&1; then
        if test -d "/sys/bus/pci/devices/${EGPU_ADDR}" && [ "$(mes_errors)" -gt 0 ]; then
            echo "  errors this boot: sudo $SELF fix"
        else
            echo "  nothing to do"
        fi
    else
        echo "  sudo $SELF install"
    fi
}

case "${1:-status}" in
    install)   install ;;
    uninstall) uninstall ;;
    fix)       fix ;;
    status)    status ;;
    *) die "usage: $SELF {install|uninstall|fix|status}" ;;
esac
