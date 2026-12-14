# eGPU at boot: why the KDE desktop stays dark

Scope: Framework 13 (AMD 7040, Radeon 780M) + a Thunderbolt 3 (Intel JHL7440
Titan Ridge) eGPU dock with a Radeon RX 7600M 8 GB, CachyOS/Arch, KDE Plasma
Wayland, kernel 7.3.x, rEFInd on the ESP. The boot and hot-plug analysis below
comes from the `journalctl -k` of successive boots on this exact machine; the
numbers are not generic estimates.

## Symptom

- Dock powered on **before** the laptop boots: firmware/POST starts, the kernel
  boots, but the internal panel never shows SDDM/KDE.
- Booting with the dock **off**, then switching it on after login: works.

There is a second, unrelated black-screen cause documented below (a bad
`KWIN_DRM_DEVICES` value in `/etc/environment`), which reproduced on four boots
and did not depend on the dock at all.

## What the logs show

### 1. The eGPU takes `card0` — and that alone does **not** break the desktop

```text
[drm] Initialized simpledrm 1.0.0 for simple-framebuffer.0 on minor 0
[drm] Initialized amdgpu 3.64.0 for 0000:66:00.0 on minor 1   # eGPU -> card0
[drm] Initialized amdgpu 3.64.0 for 0000:c1:00.0 on minor 2   # iGPU -> card1
```

The eGPU owns the dock's `HDMI-A-1`, `HDMI-A-2`, `DP-9`, `DP-10`; the internal
panel hangs off the iGPU as `card1-eDP-1`.

**Correction (measured 2026-12-13 21:23, eGPU hot-plugged and desktop working):**
the eGPU also ends up as `card0` in a *healthy* boot
(`/dev/dri/by-path/pci-0000:66:00.0-card -> ../card0`,
`pci-0000:c1:00.0-card -> ../card1`). KWin does not take the first enumerated
card; it prefers the device udev marks `boot_vga=1`, which is the 780M. So
`card0` ordering is **not** the reason the panel stays dark, and pinning KWin by
card number is both unnecessary and fragile (the iGPU was `card2` in one boot
with the dock present at POST).

### 1b. What actually produced the black screen on 2026-12-13 21:06–21:10

`KWIN_DRM_DEVICES` was set to a `/dev/dri/by-path/...` path. **KWin splits that
variable on `:`**, and the by-path name contains two colons, so KWin tried three
bogus devices and exited:

```text
sddm-helper-start-wayland: kwin_wayland_drm: Failed to open drm device : No such file or directory
sddm-helper-start-wayland: kwin_core: Failed to fstat drm fd "/dev/dri/by-path/pci-0000"
sddm-helper-start-wayland: kwin_core: Failed to fstat drm fd "c1"
sddm-helper-start-wayland: kwin_core: Failed to fstat drm fd "00.0-card"
sddm: Auth: sddm-helper (...) crashed (exit code 1)
```

Because it was in `/etc/environment`, PAM injected it into **every** session,
including the SDDM greeter, so the greeter died before drawing anything. The
four consecutive dark boots prove it was independent of both the dock and the
kernel command line:

| boot | eGPU at POST | cmdline | greeter | result |
|------|--------------|---------|---------|--------|
| -4 21:06 | yes | `... pci=realloc` | KWin colon error, crashed | black |
| -3 21:07 | no  | `... pci=realloc` | KWin colon error, crashed | black |
| -2 21:08 | no  | minimal options (no `pci=realloc`) | KWin colon error, crashed | black |
| -1 21:09 | no  | `pci=realloc`, LTS kernel | KWin colon error, crashed | black |
| 0 21:23 | yes (hot-plugged) | default | fine | desktop |

The system itself was healthy in all four (it reached `Reached target System
Power Off` when the power button was pressed).

### 2. The eGPU is not healthy when it is part of the boot path

```text
amdgpu 0000:66:00.0: SMU: bus error for message: DisallowGfxOff(41) response:0xFFFFFFFF
amdgpu 0000:66:00.0: Failed to disable gfxoff!
amdgpu 0000:66:00.0: MES failed to respond to msg=REMOVE_QUEUE
```

At the same time the tunnel is reported as degraded:

```text
pci 0000:66:00.0: 2.000 Gb/s available PCIe bandwidth, limited by 2.5 GT/s PCIe x1 link at 0000:00:04.1
```

compared with the same dock hot-plugged after login:

```text
current_link_speed: 16.0 GT/s PCIe      # Gen4
current_link_width: 8
```

Careful: those sysfs values belong to the link between the GPU and the switch
*inside* the enclosure (Navi 10 XL upstream/downstream ports) and read
`16.0 GT/s` × `8` in both cases. The host tunnel at `0000:00:04.1` stays
`2.000 Gb/s / 2.5 GT/s x1` on every boot on record. The real difference between
POST and hot-plug is the firmware bring-up: powered at POST the GPU logs
SMU/MES failures and never finishes init; hot-plugged it initialises cleanly.

### 3. Hot-plug cannot get the full 8 GiB BAR

The RX 7600M exposes a ReBAR-sized 8 GiB BAR 0. When it is powered on during
boot, firmware has already reserved it:

```text
pci 0000:66:00.0: BAR 0 [mem 0x7000000000-0x71ffffffff 64bit pref]   # 8 GiB
```

When it appears later, the bridge window is already fixed:

```text
pcieport 0000:63:01.0: bridge window [mem size 0x200200000 64bit pref]: can't assign; no space
amdgpu 0000:66:00.0: BAR 0 [mem size 0x200000000 64bit pref]: failed to assign
pci 0000:66:00.0: BAR 0 [mem 0x7000000000-0x700fffffff 64bit pref]: assigned  # 256 MiB
```

The card works through a 256 MiB aperture (that is why `--list-devices` still
reports ~8 GB free VRAM), but the mapping window is 32x smaller, so bulk
transfers and some allocations are slower than with the 8 GiB BAR.

### 4. Suspend/resume with the eGPU attached fails

```text
amdgpu 0000:66:00.0: resume of IP block <gfx_v11_0> failed -110
amdgpu 0000:66:00.0: GPU Recovery Failed: -19
amdgpu 0000:66:00.0: device lost from bus!
```

After that the SDMA rings time out on every access until the next reboot, and
`amdgpu` cannot recover the device. Do not suspend with the dock powered on.

## Fixes, in order of effort

### 1. Keep logs long enough to diagnose (do this first)

CachyOS ships `SystemMaxUse=50M` in
`/usr/lib/systemd/journald.conf.d/00-journal-size.conf`. That is why the
eGPU-at-POST boot from 18:40 had already been vacuumed by the time it was
needed. Raise it:

```bash
sudo mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nSystemMaxUse=1G\n' | sudo tee /etc/systemd/journald.conf.d/10-retention.conf
sudo systemctl restart systemd-journald
journalctl --disk-usage
```

### 2. Recover from a dark screen without a reboot

`sshd` is enabled and listening on this install. Next time the panel stays
dark, do not power-cycle — the session is running:

```bash
ssh matthias@framework-13-cachyos    # or the LAN IP
journalctl -b -k | grep -E 'amdgpu|thunderbolt|no space|BAR|drm'
journalctl -b | grep -E 'kwin|sddm'
sudo systemctl restart sddm          # often enough to get the greeter back
```

### 3. If you pin KWin at all, never use a path containing `:`

KWin splits `KWIN_DRM_DEVICES` on `:`, so `/dev/dri/by-path/pci-0000:c1:00.0-card`
is parsed as three devices (`/dev/dri/by-path/pci-0000`, `c1`, `00.0-card`) and
KWin exits. The default heuristic (udev `boot_vga`) already picks the 780M on
this machine, so the safest setting is **leave `KWIN_DRM_DEVICES` unset**. Note
that `/etc/environment` reaches the SDDM greeter too — a bad value there means
no login screen at all.

If you ever need the pin, create a colon-free alias (needs root, once):

```bash
sudo tee /etc/udev/rules.d/70-dri-igpu-alias.rules <<'EOF'
SUBSYSTEM=="drm", KERNEL=="card[0-9]*", KERNELS=="0000:c1:00.0", SYMLINK+="dri/igpu"
EOF
sudo udevadm control --reload
sudo udevadm trigger --subsystem-match=drm
ls -l /dev/dri/igpu
```

and use it only in the user session (never in `/etc/environment`):

```bash
mkdir -p ~/.config/environment.d
printf 'KWIN_DRM_DEVICES=/dev/dri/igpu\n' > ~/.config/environment.d/60-kwin-igpu.conf
```

Log out and back in, then confirm there is no `Failed to open drm device` line in
`journalctl -b | grep kwin`.

### 4. Check the tunnel link, not just "eGPU present"

```bash
for f in current_link_speed current_link_width max_link_speed max_link_width; do
  printf '%-20s %s\n' "$f" "$(cat /sys/bus/pci/devices/0000:66:00.0/$f)"
done
lspci -Dnn | grep -E '0000:(00:04|63:|64:|65:|66:)'
```

The dock in this setup is **Thunderbolt 3** (Intel JHL7440 Titan Ridge), not
USB4-native, and it hangs off the AMD USB4 host router at `0000:00:04.1`. In
every boot on record the host-router port reports
`2.000 Gb/s ... limited by 2.5 GT/s PCIe x1 link`, i.e. the tunnel is ~250 MB/s
whether the dock is hot-plugged or powered at POST. `current_link_speed` on
`0000:66:00.0` (`16.0 GT/s` × `8`) is the link *inside* the enclosure, not the
tunnel — do not read it as proof of a fast host link.

### 5. `pci=realloc`: tested, not a fix, keep it off

Measured on boot `-4` (dock powered at POST, `pci=realloc` on the cmdline):

```text
pci 0000:66:00.0: BAR 0 [mem 0x7000000000-0x71ffffffff 64bit pref]: assigned   # 8 GiB, good
amdgpu 0000:66:00.0: SMU: bus error for message: DisallowGfxOff(41)
amdgpu 0000:66:00.0: Failed to disable gfxoff!
amdgpu 0000:66:00.0: MES failed to respond to msg=REMOVE_QUEUE     # every 3 s for the whole boot
pci 0000:63:04.0: bridge window [mem size 0x00200000]: can't assign; no space  # x12
```

So it does deliver the 8 GiB BAR at POST, but the GPU still fails firmware init
(SMU/MES) and it breaks window assignment for the dock's second Titan Ridge
bridge (`63:04.0`). It is not a remedy and it played no part in the black
screens above. Leave the stock cmdline as it is.

### 6. If you must boot with the dock powered on

This is firmware/link-training territory, not a kernel-parameter problem:

- try the other USB4-capable port on the laptop (Phoenix exposes two);
- use a certified 40 Gbps USB4/TB3 cable of ≤0.8 m — Titan Ridge docks fall back
  to 2.5 GT/s x1 on marginal cabling, which is exactly what the logs show;
- dock firmware: BosGame ships no updater, and no generic Titan Ridge NVM image
  can be flashed safely (the NVM carries per-product DROM data); this dock
  reports NVM 68.83, a late build;
- the bandwidth ceiling is on the laptop anyway: the AMD USB4 host port
  (`0000:00:04.1`) reports `max_link_speed: 2.5 GT/s`, `max_link_width: 1`
  (~250 MB/s tunnel), while the switch-to-GPU link inside the dock is 16 GT/s
  × 8. Fine for llama.cpp (the model lives in the dock's VRAM), but no dock
  firmware would change it.

Otherwise keep the current workflow (boot on the iGPU, then power the dock).
That is also the path that initialises the GPU cleanly. `mypi` and
`runtime.sh` re-check the live Vulkan device list before every start, so a dock
that is off is never passed to llama.cpp:

```bash
cd ~/python/free_pi_llm
./scripts/runtime.sh status     # shows "stale: ..." if runtime.env disagrees
./scripts/runtime.sh start      # prunes and rewrites runtime.env automatically
```

### 7. Deferred-driver boot for dock-on-at-boot (`scripts/egpu-deferred.sh`)

The workaround that keeps the dock powered through boot: boot **without** the
amdgpu driver so the half-trained GPU is never probed, then load the driver
after login — with a software replug (PCIe remove + rescan of the dock's
tunnel port `0000:62:00.0`) that retrains the link the same way a physical
unplug/plug does.

One-time setup (needs root, backs up the file first):

```bash
sudo ~/python/free_pi_llm/scripts/egpu-deferred.sh install
```

This appends a `Boot (eGPU deferred)` entry to `/boot/refind_linux.conf`
(stock options + `module_blacklist=amdgpu`). It appears in the rEFInd submenu
of **both** kernels; press F2/Tab on the selected kernel to see it.

Boot flow with the dock switched on before power-up:

```bash
# 1. boot, choose "Boot (eGPU deferred)" in the rEFInd kernel submenu
# 2. the desktop comes up on the fallback framebuffer (slow, software render)
# 3. after login:
sudo ~/python/free_pi_llm/scripts/egpu-deferred.sh load
#    -> loads amdgpu; if the eGPU still fails firmware init it removes and
#       re-scans the tunnel port, re-authorises Thunderbolt and tries again
# 4. if the desktop is still on the fallback framebuffer:
sudo systemctl restart sddm
# 5. start the model server as usual:
~/python/free_pi_llm/scripts/runtime.sh start
```

Check state at any time (no root needed):

```bash
~/python/free_pi_llm/scripts/egpu-deferred.sh status
```

Back to normal: `sudo ~/python/free_pi_llm/scripts/egpu-deferred.sh uninstall`
restores the original `/boot/refind_linux.conf` from the backup it made
(`/boot/refind_linux.conf.branchc.bak`).

If even the replug cannot clean the GPU up, the script says so; the last resort
is the physical power-cycle (dock off 5 s, on) followed by `load` again — and
that is exactly the "boot without dock, power on later" workflow with extra
steps, which is why it is the fallback, not the recommendation.

## Why `mypi` used to "see" a switched-off eGPU

`runtime.env` recorded `LLAMA_DEVICE="Vulkan0,Vulkan1"` from a session where the
dock was on. The launcher trusted that cache and offered the pair even after the
dock was switched off. It now:

1. checks `lspci` — a powered-off or detached dock is not on the PCI bus, so its
   Vulkan index is dropped with a `note:` line;
2. enumerates Vulkan live with `llama-server --list-devices` (bounded by an
   8 s timeout) and only treats a non-780M device as an eGPU if `lspci` agrees;
3. lets `runtime.sh` prune `runtime.env` at start and drop a tensor split that
   no longer has two devices to apply to.

Useful diagnostics:

```bash
lspci -Dnn | grep -Ei 'vga|3d|display'
llama-server --list-devices
ls /sys/bus/thunderbolt/devices/          # 1-0 is the host router, 1-2 a dock
journalctl -b -k | grep -E 'amdgpu|thunderbolt|no space|BAR'
```
