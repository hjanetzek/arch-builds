# ODROID N2/N2+ on Arch Linux ARM: the RT kernel

ALARM supports the ODROID N2 with its multi-platform `linux-aarch64` and mainline U-Boot
(`uboot-odroid-n2`, written to the card from sector 1; one ext4 partition; ALARM's
`extlinux.conf`; [../images-ecosystem.md](../images-ecosystem.md)). What arch-builds adds is
zynthian's kernel: mainline with PREEMPT_RT and the CS42448 on the N2's TDM-B header, the one
nura-builds packages as `linux-postmarketos-amlogic-rt`. Images for the board are a later step.

The kernel: <https://github.com/hjanetzek/linux>, branch `linux-hardkernel-odroid-n2-7.2.14`
(draft PR #4), 26 commits on `upstream-7.2.14` (= v7.2.14): pmaports' linux-postmarketos-amlogic
patches, the TDM-B/CS42448 device tree and ASoC fixes (nura-builds' docs/odroid-n2-cs42448.md),
`arch/arm64/configs/odroid_n2_rt_defconfig` (pmaports' amlogic config with PREEMPT_RT, 1000 Hz,
the ALSA sequencer, the CS42448 codec) and an upstream 7.3 fix ("tools: linux/types.h: Add 128-bit
integer types for arm64 UAPI structures", for resolve_btfids with current kernel headers). The
fork's CI and the branch are run-zynthian-qt-cage's.

## linux-odroid-n2-rt (pkgs/devices/linux-odroid-n2-rt)

- kernel.org's `linux-7.2.14.tar.xz` plus the fork CI's series tarball pinned in `source=()` by
  its sha512, its `patches/` applied in `prepare()` (series mode, as [rpi4.md](rpi4.md)).
- `make odroid_n2_rt_defconfig` (checked: `PREEMPT_RT=y`, `HZ=1000`), clang (`LLVM=1`, as
  pmaports and the fork's CI build it), BTF (pahole). `Image modules`, the DTBs with symbols
  (`DTC_FLAGS=-@`, as linux-aarch64, for U-Boot overlays). Release `7.2.14-<pkgrel>-odroid-n2-rt`.
- **ALARM's `linux-aarch64` layout**, which uboot-odroid-n2's distro boot and ALARM's
  extlinux.conf expect: `/boot/Image`, `/boot/dtbs/amlogic/*.dtb` (U-Boot's `fdtfile` picks
  `meson-g12b-odroid-n2.dtb` or `-n2-plus.dtb` in `fdtdir`), `/boot/initramfs-linux.img` and
  `-fallback.img` from mkinitcpio (the preset is linux-aarch64's: `ALL_kver` the release, kernel
  not copied).
- `/usr/share/linux-odroid-n2-rt/extlinux.conf`: ALARM's N2 extlinux.conf (root=/dev/mmcblk0p1,
  ttyAML0) to copy to `/boot/extlinux/extlinux.conf`; the package doesn't own that file (the
  image's or the user's). post_install says so when neither it nor a boot.scr exists.
- Arch conventions: `/usr/lib/modules/<release>/vmlinuz` (a second copy of the Image; it
  triggers mkinitcpio's hook), `pkgbase`, `config`, `System.map`, modules stripped (zstd
  compressed by the defconfig), depmod by kmod's hook.
- `depends=(coreutils initramfs kmod)`, `optdepends` uboot-odroid-n2, linux-firmware,
  wireless-regdb; `provides=(linux=7.2.14 WIREGUARD-MODULE)`, `conflicts=(linux linux-aarch64
  linux-odroid-n2)` (linux-odroid-n2 is ALARM's old 4.9 vendor kernel).
- No `-headers` package yet.

## Kernel config for Arch userspace

Checked on the generated `.config` as for the Pi: systemd's requirements, `RD_ZSTD`, no
`RT_GROUP_SCHED`, `CONFIG_LSM` already starts with landlock. **Missing (for the fork's
maintainer)**:

- `CONFIG_SECURITY_LANDLOCK=y` (now not set; `CONFIG_LSM="landlock,lockdown,yama,loadpin,
  safesetid,selinux,smack,tomoyo,ipe,bpf"` lists it already): pacman 7's sandbox.

Until then: `DisableSandbox` (or `DisableSandboxFilesystem`) in `/etc/pacman.conf`.

## Kernel updates from the fork's CI

As the Pi's ([rpi4.md](rpi4.md)): `"recipe": "pkgs/devices/linux-odroid-n2-rt"`
(`ARCH_RECIPE=pkgs/devices/linux-odroid-n2-rt` in the fork's config).

## Open points

- Not booted on an N2 yet (no image; next step: ALARM's aarch64 tarball, linux-aarch64 swapped,
  extlinux.conf, uboot-odroid-n2 written to sector 1, the CS42448 UCM/config from nura-builds).
- Landlock (above).
- No `-headers` package.
