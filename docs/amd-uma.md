# Unified memory on the Framework 13 AMD 7040 (Radeon 780M)

**Vetted 2026‑12‑12 on a Ryzen 7 7840U / Radeon 780M, 96 GB DDR5, CachyOS, kernel 7.3.6, Mesa RADV 26.3.1.**

This note covers the shared “unified memory under Linux” advice that circulates
for the 780M. The short version: **use `ttm.pages_limit` and
`ttm.page_pool_size`; ignore `amdttm.*`; do not rely on `amdgpu.gttsize`.**

---

## 1. What the machine actually reports

On this exact Framework 13, before any change:

```text
CPU:            AMD Ryzen 7 7840U w/ Radeon 780M Graphics
RAM:            86 GiB visible (96 GB installed, 8 GB UMA carved out)
UMA VRAM:       8192 MiB
GTT ready:      44144 MiB (43 GiB)
pages_limit:    11301087 pages = 43 GiB
page_pool_size: 0 pages = 0 GiB
Bootloader:     rEFInd (/boot/refind_linux.conf)
```

The boot cmdline contained:

```text
amdttm.pages_limit=16777216 amdttm.page_pool_size=16777216
```

Those options are **not applied** on this kernel. There is no
`/sys/module/amdttm`; the live TTM module is `/sys/module/ttm`. The kernel log
still says `44144M of GTT memory ready`, and `ttm.pages_limit` is
`11301087` pages. In other words, the intent was 64 GiB, but the effective GTT
was the kernel default (~50% of RAM).

This is the most important finding: a plausible-looking `amdttm.*` line can be
silently ignored. Always verify the live values, not the cmdline.

---

## 2. The three knobs

| Knob | Unit | What it does | Use it? |
|---|---|---|---|
| `ttm.pages_limit` | 4 KiB pages | Hard cap on TTM pages (GTT + VRAM + system pages managed by TTM) | **Yes** |
| `ttm.page_pool_size` | 4 KiB pages | Initial/reserved page pool; can grow toward `pages_limit` | **Yes**, equal to the limit on APUs |
| `amdgpu.gttsize` | MiB | Old hard cap on the userspace GTT domain | **No** — deprecated; kernel docs say use TTM |
| `amdttm.pages_limit` | — | Not a module on current kernels | **No** — silently ignored |

The kernel’s own documentation for `amdgpu.gttsize` says it is deprecated and
that the default is set by TTM. The current `amdgpu` module exposes `gttsize`
for compatibility, but the 780M guides and kernel logs use TTM.

### Page arithmetic

```text
1 GiB  = 262144 pages of 4 KiB
pages  = GiB × 262144
GiB    = pages ÷ 262144

64 GiB = 16,777,216 pages
40 GiB = 10,485,760 pages
16 GiB =  4,194,304 pages
```

### Sizing for a 780M laptop

Leave 16–24 GiB for Linux, the desktop, and page cache. Do not allocate all
RAM to GTT.

| Installed RAM | Visible RAM (approx.) | Target GTT | `ttm.pages_limit` / `page_pool_size` |
|---:|---:|---:|---:|
| 32 GB | ~30 GiB | 16 GiB | 4,194,304 |
| 64 GB | ~60 GiB | 40 GiB | 10,485,760 |
| 96 GB | ~86 GiB | **64 GiB** | **16,777,216** |

Why 64 GiB on 96 GB: a 35B model is ~20–40 GiB resident; KV/state and runtime
buffers add a few GiB; the OS and page cache need the rest. 64 GiB is enough
for UD‑Q8_K_XL or Shifter SHI4 plus a 128K–200K context, with ~22 GiB left for
Linux.

### `page_pool_size`: equal or 60%?

Sources differ:

- Some 780M guides set `page_pool_size = pages_limit` on APUs.
- Others recommend ~60% of `pages_limit` to avoid pinning too much.
- The kernel treats it as a pool size, not a hard cap; it can grow.

For a dedicated local-LLM laptop, **equal to `pages_limit`** is the simplest,
matches the common 780M recipes, and avoids a zero pool (the current state).
If you also use the machine for other GPU workloads and see memory pressure,
try 60%.

---

## 3. What not to copy

### `amdttm.*`

Current kernels (6.x/7.x, including CachyOS 7.3.6) have `ttm`, not `amdttm`.
`amdttm.pages_limit=...` is ignored. This is why the machine above reported
43 GiB, not the intended 64 GiB.

### `amdgpu.gttsize`

Deprecated. It may still cap the GTT, but it is not the current interface and
it can conflict with TTM. Remove it and use `ttm.pages_limit` +
`ttm.page_pool_size`.

### A huge GTT on 32 GB

A 32 GB machine with 16 GiB UMA and a huge GTT can fail at model load with
`Not enough memory for command submission` or `kv slab failed: VkResult -2`.
Keep 16 GiB GTT on 32 GB, and use a smaller UMA carve-out (8 GB or less) if the
BIOS allows it.

### `amd_iommu=off` by default

Some Strix Halo measurements show a gain from `amd_iommu=off` / `iommu=pt`.
That is a performance/security trade-off and is **not** a memory setting. This
project does not enable it by default.

---

## 4. Apply it

The helper is read-only unless you pass `--apply`:

```bash
./scripts/amd-uma.sh --check
```

It detects the CPU/GPU, RAM, UMA VRAM, GTT, TTM values, bootloader, and stale
options. To edit the bootloader:

```bash
sudo ./scripts/amd-uma.sh --apply --gtt-gib 64
sudo reboot
./scripts/amd-uma.sh --check
```

What `--apply` does:

1. Backs up the boot file with a timestamp.
2. Removes `amdttm.pages_limit`, `amdttm.page_pool_size`, and
   `amdgpu.gttsize`.
3. Adds/replaces `ttm.pages_limit` and `ttm.page_pool_size`.
4. Optionally adds `amdgpu.lockup_timeout=600000` with
   `--lockup-timeout 600000` (useful for very long prompts; not a memory knob).
5. Supports **rEFInd**, **GRUB**, and **systemd-boot** (including
   `/etc/kernel/cmdline` UKI setups).
6. Does not reboot automatically.

On this machine the resulting rEFInd line would be:

```text
"Boot with standard options" "quiet zswap.enabled=0 nowatchdog splash rw root=UUID=... amdgpu.reset_method=4 amdgpu.gpu_recovery=1 ttm.pages_limit=16777216 ttm.page_pool_size=16777216"
```

### Verify after reboot

```bash
cat /sys/module/ttm/parameters/pages_limit
cat /sys/module/ttm/parameters/page_pool_size
journalctl -k -b | grep 'GTT memory ready'
vulkaninfo --summary
```

Expected on 96 GB:

```text
pages_limit:    16777216 pages = 64 GiB
GTT memory ready: ~65536M
```

`vulkaninfo` should show a larger host-visible/GTT heap. On this machine the
two heaps were 17 GiB and 34 GiB before the change; the exact heap split is a
RADV/driver detail, so trust `mem_info_gtt_total` and the kernel log first.

---

## 5. Does the model fit?

```text
weights (20–40 GiB)
+ KV/state (Qwen4: ~10.6 KB/token; 128K ≈ 1.3 GiB)
+ runtime buffers (2–4 GiB)
+ page cache / OS (16–24 GiB)
```

| Stack on 96 GB | Weights | Context | GTT target |
|---|---:|---:|---:|
| Unsloth UD‑Q8_K_XL, llama.cpp | 40.5 GiB | 128K | 64 GiB |
| Unsloth UD‑Q6_K_XL, llama.cpp | 30.5 GiB | 128K–200K | 64 GiB |
| Shifter SHI4 + Q8 Engram | ~22.9 GiB resident | 128K–200K | 64 GiB |

If allocation still fails, lower context or `-ngl` first, then reduce the
model. Do not raise GTT to 90 GiB on a 96 GB machine; the host needs RAM.

---

## 6. Sources and evidence

- Linux kernel `amdgpu` parameter docs: `gttsize` is deprecated; default is
  TTM. <https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/drivers/gpu/drm/amd/amdgpu/amdgpu_drv.c>
- Linux kernel `ttm` parameters: `pages_limit`, `page_pool_size` are in pages.
- 780M TTM guide with worked page arithmetic:
  <https://github.com/vaskes/comfyui-rocm-780m/blob/main/docs/TTM_GPU_MEMORY.md>
- 96 GB / 7940HS + 780M host tuning with `ttm.pages_limit=20447232` (78 GiB):
  <https://github.com/vahpetr/llama.cpp-s1-fork/blob/main/docs/s1/HOST-TUNING.md>
- llama.cpp issue with a 780M regression and the same
  `Not enough memory for command submission` symptom:
  <https://github.com/ggml-org/llama.cpp/issues/31402>
- Jeff Geerling’s AMD APU VRAM/TTM guide:
  <https://www.jeffgeerling.com/blog/2025/increasing-vram-allocation-on-amd-ai-apus-under-linux>

The shared Google AI Mode link could not be fetched from this network (Google
returned an anti-bot page). Its query string resolves to Framework 13 / 7040
unified-memory advice; the claims above were checked against the kernel
documentation and the 780M sources rather than the AI Mode prose.
