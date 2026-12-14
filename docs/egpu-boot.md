# eGPU at boot: why the KDE desktop stays dark

Scope: Framework 13 (AMD 7040, Radeon 780M) + USB4/Thunderbolt eGPU dock with a
Radeon RX 7600M 8 GB, CachyOS/Arch, KDE Plasma Wayland, kernel 7.3.x. The boot
and hot-plug analysis below comes from the `journalctl -k` of three successive
boots on this exact machine; the numbers are not generic estimates.

## Symptom

- Dock powered on **before** the laptop boots: firmware/POST starts, the kernel
  boots, but the internal panel never shows SDDM/KDE.
- Booting with the dock **off**, then switching it on after login: works.

## What the logs show

### 1. With the eGPU present at boot, it gets `card0`

```text
[drm] Initialized simpledrm 1.0.0 for simple-framebuffer.0 on minor 0
[drm] Initialized amdgpu 3.64.0 for 0000:66:00.0 on minor 1   # eGPU -> card0
[drm] Initialized amdgpu 3.64.0 for 0000:c1:00.0 on minor 2   # iGPU -> card1
```

The eGPU owns the dock's `HDMI-A-1`, `HDMI-A-2`, `DP-9`, `DP-10`; the internal
panel hangs off the iGPU as `card1-eDP-1`. KWin/SDDM select a DRM device by
heuristic (boot VGA, first enumerated card with connectors). When they land on
`card0` (the eGPU) and no monitor is plugged into the dock, the 13" panel gets
no CRTC. That is the black screen — the session is running, just on a connector
nobody can see.

The greeter also dies at that moment:

```text
sddm-helper-start-wayland: kwin_wayland_drm: Atomic commit failed: EACCESS
sddm-helper-start-wayland: Stopping... "kwin_wayland"
```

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

So the dock can negotiate Gen4 x8, but when it is woken as part of the boot
sequence the link came up at 1 lane / 2.5 GT/s and the GPU firmware
(SMU/MES/GFXOFF) did not complete initialisation. A half-initialised DRM card
plus a degraded link is the other half of the story: KMS probes stall
(`libinput: ... your system is too slow`), and anything that waits for the GPU
during boot waits a long time.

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

### 1. Pin KWin and SDDM to the iGPU (fixes the black screen)

The eGPU then stays available for compute (llama.cpp Vulkan), while the desktop
is rendered on the panel's GPU.

User session:

```bash
mkdir -p ~/.config/environment.d
cat > ~/.config/environment.d/60-kwin-igpu.conf <<'EOF'
KWIN_DRM_DEVICES=/dev/dri/by-path/pci-0000:c1:00.0-card
EOF
```

SDDM greeter (system-wide, needs root — append, do not replace the file):

```bash
echo 'KWIN_DRM_DEVICES=/dev/dri/by-path/pci-0000:c1:00.0-card' | sudo tee -a /etc/environment
```

The `by-path` name is stable: `pci-0000:c1:00.0` is the 780M on this board
(`lspci -Dnn | grep -i vga`). Verify the symlink exists:

```bash
ls -l /dev/dri/by-path/
```

Log out and back in (or reboot) to apply.

### 2. Check the tunnel link, not just "eGPU present"

Next time the dock is on, compare:

```bash
for f in current_link_speed current_link_width max_link_speed max_link_width; do
  printf '%-20s %s\n' "$f" "$(cat /sys/bus/pci/devices/0000:66:00.0/$f)"
done
```

Healthy is `16.0 GT/s` × `8`. `2.5 GT/s` × `1` means the tunnel negotiated a
fallback: try the other USB4 port, a certified 40 Gbps cable, and power the
dock before (not during) the laptop POST.

### 3. Let the kernel reallocate bridge windows (optional, test first)

`pci=realloc` lets Linux enlarge a bridge window for a late-arriving device, so
a hot-plugged eGPU can get its 8 GiB BAR. It can also shuffle MMIO for other
devices, so test it on a boot you can roll back:

```bash
sudo cp /etc/default/grub /etc/default/grub.bak
sudo sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 pci=realloc"/' /etc/default/grub
sudo grub-mkconfig -o /boot/grub/grub.cfg
```

Then re-check the `pci 0000:66:00.0: BAR 0` line in `journalctl -k`; it should
show `0x7000000000-0x71ffffffff` (8 GiB) even after hot-plug.

On CachyOS with `limine`/`systemd-boot` instead of GRUB, add `pci=realloc` to
the kernel command line the same way and regenerate.

### 4. Keep the current workflow (simplest)

Boot on the iGPU, then power the dock. This is also what gives the good Gen4 x8
link on this machine. `mypi` and `runtime.sh` now re-check the live Vulkan
device list before every start, so a dock that is off is never passed to
llama.cpp:

```bash
cd ~/python/free_pi_llm
./scripts/runtime.sh status     # shows "stale: ..." if runtime.env disagrees
./scripts/runtime.sh start      # prunes and rewrites runtime.env automatically
```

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
