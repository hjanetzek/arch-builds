# Raspberry Pi 4 on Arch Linux ARM: the RT kernel

ALARM supports the Raspberry Pi 4 itself (`ArchLinuxARM-rpi-aarch64-latest.tar.gz`, `linux-rpi`,
`raspberrypi-bootloader`, `firmware-raspberrypi`; [../images-ecosystem.md](../images-ecosystem.md)).
What arch-builds adds is zynthian's kernel: the Raspberry Pi tree with PREEMPT_RT, the one
nura-builds packages as `linux-rpi-rt`. An SD image with ALARM's linux-rpi for the zynthian V4 kit as
the nura box master: [raspberrypi-4.md](raspberrypi-4.md).

The kernel: <https://github.com/hjanetzek/linux>, branch `linux-raspberrypi-rpi4-6.18.64` (draft
PR #5), 2 commits on `upstream-6.18.64` (= v6.18.64): Alpine's rpi patch (the Raspberry Pi tree's
difference to the stable release, 8.7 MB) as one commit, and
`arch/arm64/configs/bcm2711_rt_defconfig` (bcm2711_defconfig with Alpine's config changes,
PREEMPT_RT, 1000 Hz). The fork's CI and the branch are run-zynthian-qt-cage's.

## linux-rpi4-rt (pkgs/devices/linux-rpi4-rt)

- kernel.org's `linux-6.18.64.tar.xz` plus the fork CI's **series tarball** (release
  `series/<branch>`, asset `<branch>-<sha12>.tar.gz`) pinned in `source=()` by its sha512, its
  `patches/` applied in `prepare()` (series mode of `tools/kernel-fork-pkgbuild.py`; prepare()
  also checks the tarball's `series.env` names `_fork_commit`). The assets are byte-reproducible
  and never replaced, so the sum stays valid.
- `make bcm2711_rt_defconfig` (prepare() fails without `PREEMPT_RT=y`, `HZ=1000`), gcc, `Image
  modules dtbs`. Release `6.18.64-<pkgrel>-rpi4-rt`.
- **ALARM's `linux-rpi` layout**, for `raspberrypi-bootloader`'s firmware on the FAT partition
  mounted at `/boot`: `/boot/kernel8.img`, the DTBs flattened into `/boot` (the firmware loads
  `bcm2711-rpi-4-b.dtb` etc. by board), `/boot/overlays/*.dtbo` + README, `config.txt` and
  `cmdline.txt` (ALARM's aarch64 files, `backup=`), `/boot/initramfs-linux.img` from mkinitcpio
  (preset `/etc/mkinitcpio.d/linux-rpi4-rt.preset` = linux-rpi's: `ALL_kver` the release, so the
  kernel isn't copied, only the initramfs is made; config.txt loads it with `initramfs
  initramfs-linux.img followkernel`).
- Arch conventions: `/usr/lib/modules/<release>/vmlinuz` (the Image; it triggers mkinitcpio's
  alpm hook), `pkgbase`, `config`, `System.map`, modules stripped, depmod by kmod's hook.
- `depends=(coreutils firmware-raspberrypi initramfs kmod raspberrypi-bootloader)` (`initramfs`:
  mkinitcpio provides it), `provides=(linux=6.18.64 KSMBD-MODULE WIREGUARD-MODULE
  raspberrypi-overlays)`, `conflicts=(linux linux-rpi linux-rpi-16k uboot-raspberrypi)`: it
  replaces ALARM's linux-rpi (`pacman -S linux-rpi4-rt` asks to remove it), the same files.
- Install script: ALARM's linux-rpi.install without the armv7h parts (CMA off, the /boot mount
  warning, the initramfs removed with the package).
- No `-headers` package yet.

What differs from ALARM's linux-rpi: the tree (kernel.org stable + Alpine's rpi patch instead of
the Foundation's git snapshot), the config (Alpine's, RT), no ALARM `archarm.diffconfig` and no
`/proc/cpuinfo` patch (ALARM's 0001: lscpu consistency on arm64).

## Kernel config for Arch userspace

Checked on the generated `.config` (systemd's README requirements, mkinitcpio, pacman). Present:
devtmpfs, cgroups v2 with BPF, namespaces (incl. user), seccomp, fhandle, tmpfs ACL/xattr,
autofs, PSI, `RD_ZSTD` (mkinitcpio's default compression), no `RT_GROUP_SCHED`. **Missing (for
the fork's maintainer)**:

- `CONFIG_SECURITY_LANDLOCK=y` and `CONFIG_LSM="landlock"` (the defconfig has `CONFIG_LSM=""`, so
  no LSM is active at all; ALARM's linux-rpi sets exactly these two in its archarm.diffconfig):
  pacman 7's download sandbox uses Landlock and fails without it (hermes needed the same).
- Nice to have: `CONFIG_UEVENT_HELPER_PATH=""` (now `/sbin/hotplug`; systemd's README asks for it
  empty, ALARM's linux-rpi has the same value), `CONFIG_IPV6=y` (now `m`, loaded on demand).

Until Landlock is in, a system on this kernel needs `DisableSandbox` (or
`DisableSandboxFilesystem`) in `/etc/pacman.conf`.

## Kernel updates from the fork's CI

As hermes' ([xiaomi-hermes.md](xiaomi-hermes.md), [../ci.md](../ci.md) "Kernel updates from the
kernel fork"): the fork's CI publishes the branch's series and dispatches `kernel-fork` with
`"recipe": "pkgs/devices/linux-rpi4-rt"` (the fork's config: `ARCH_RECIPE=pkgs/devices/linux-rpi4-rt`).
`tools/kernel-fork-recipe.sh` moves `_fork_commit`, `_fork_series` and the tarball's sha512
(pkgrel +1, or 1 for a new release), commits, build.yml builds and publishes. By hand:
`tools/kernel-fork-pkgbuild.py pkgs/devices/linux-rpi4-rt --bump` and a commit.

## Open points

- Not booted on a Pi yet (no image; images are the next step: ALARM's rpi-aarch64 tarball,
  linux-rpi swapped for linux-rpi4-rt, zynthian's config.txt overlays in a device package).
- Landlock (above).
- No `-headers` package.
