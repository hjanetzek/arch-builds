# Device images on Arch: what the ecosystem offers

Research of 2026-12-09 for the question "if zynthian development moves to Arch, what is
postmarketOS still needed for?". It covers what exists for *building and running images* on our
devices; whether pmOS' mkinitfs runs on Arch is tested separately ([mkinitfs-on-arch.md](mkinitfs-on-arch.md):
it does, with small patches). Nothing here was built or booted
yet: "should work" means "the pieces exist", not "tested".

What nura-builds uses from pmOS today: pmbootstrap (build chroots, image installation with
per-device boot formats), mkinitfs + boot-deploy (initramfs that finds root inside an Android
partition, USB gadget networking with a DHCP server for debugging, Android boot.img with appended
DTB, re-flashing on kernel updates), deviceinfo, community kernels (google-kukui, sdm845, amlogic),
firmware packages, the base-ui/tinydm kiosk session, and Alpine's armv7.

## Short answer

| Device | Best Arch route | Missing compared to pmOS | Effort |
|---|---|---|---|
| QEMU (x86_64, aarch64) | mkosi (in Arch `extra`) or pacstrap into a GPT image, systemd-boot/UKI | nothing | 1-2 days |
| Raspberry Pi 4 | ALARM's `ArchLinuxARM-rpi-aarch64` tarball, `linux-rpi` 6.18 (updated weekly), `raspberrypi-bootloader` | our RT kernel (`linux-rpi-rt` recipe ports directly), image script | 2-4 days |
| ODROID N2 | ALARM aarch64 tarball, mainline `linux-aarch64` 7.3 (Meson DRM enabled), `uboot-odroid-n2` 2025.10 | image script (MBR, U-Boot at sector 1), RT kernel | 2-4 days |
| Lenovo IdeaPad Duet (kukui/krane) | ALARM's `linux-aarch64-chromebook` (a kpart with the kukui DTBs, built from `linux-aarch64` 7.3) and the `aarch64-chromebook` tarball | `alsa-ucm-conf-cros` (pmOS package), depthcharge-tools hooks, kpart with initramfs, a GPT image script | 4-7 days |
| Pixel 3 (sdm845) | none (no Arch/ALARM/AUR sdm845 kernel; qcom daemons only as fresh AUR packages) | kernel, firmware + dtbo packages, boot.img build/flash hook, initramfs, qcom userspace | 2-3 weeks |
| Galaxy S5 mini (Exynos 3470, armv7) | none | everything pmOS gives (boot.img via heimdall, initramfs, firmware, deviceinfo conventions) | 2-3 weeks after Pixel 3's tooling exists, 1 week |
| Galaxy S III Neo (MSM8226, armv7) | none | as S5 mini, plus QCDT/appended DTB | as S5 mini |
| Redmi Note 2 (MT6795) | none | bring-up itself; nothing on either side | n/a |

Summary: **Arch covers the boards and the Chromebook** (ALARM ships the kernels and boot
pieces, Arch has the image tools); **pmOS is still needed for the phones** (boot.img
generation/flashing, the initramfs with USB networking and root in an Android partition,
per-device firmware and quirks). The middle ground: Arch can *host* pmOS' tools (pmbootstrap 3.13
is in Arch `extra`), and our own phone kernels are plain build scripts that port to PKGBUILDs.

## The pieces Arch has

### Arch Linux ARM

- **Activity:** very active. `archlinuxarm/PKGBUILDs` gets commits daily (2026-12-09:
  `linux-aarch64` 7.3.8-2, `linux-rpi` 6.18.67, `raspberrypi-bootloader` 20261207)
  ([commits](https://github.com/archlinuxarm/PKGBUILDs/commits/master)). The root filesystem
  tarballs at [os.archlinuxarm.org/os](http://os.archlinuxarm.org/os/) were rebuilt 2026-08-05.
- **Platforms** ([archlinuxarm.org/platforms](https://archlinuxarm.org/platforms)): 15 ARMv8
  (incl. Raspberry Pi 4, ODROID-N2, three Chromebooks: Acer R13 = oak, Samsung Chromebook Plus =
  gru, Asus C101PA = gru) and 45 ARMv7 boards. The platform list is old (no MT8183 Chromebook
  listed) and the device kernels `linux-oak` (3.18), `linux-gru` (4.4), `linux-odroid-n2` (4.9)
  are vendor kernels untouched since 2025-06. What's current is the multi-platform
  [`core/linux-aarch64`](https://github.com/archlinuxarm/PKGBUILDs/tree/master/core/linux-aarch64)
  (7.3.8) and [`core/linux-armv7`](https://github.com/archlinuxarm/PKGBUILDs/tree/master/core/linux-armv7).
- **`linux-aarch64-chromebook`** (split package of `linux-aarch64`): builds `/boot/vmlinux.kpart`
  with `mkimage` (FIT, lz4, all DTBs matching `elm gru kukui trogdor asurada`) and `vbutil_kernel`
  (dev keys shipped in the package), command line
  `root=PARTUUID=%U/PARTNROFF=1 rootwait rw noinitrd` (no initramfs). The config has what kukui
  needs: `ARCH_MEDIATEK`, `DRM_MEDIATEK`, `DRM_PANFROST`, `DRM_PANEL_BOE_TV101WUM_NL6=y` (krane's
  panel), `SND_SOC_MT8183*`, `MTK_SCP`, `MFD_CROS_EC_DEV`, `KEYBOARD_CROS_EC`, `HID_GOOGLE_HAMMER`
  (the Duet's keyboard). On install/upgrade, `linux-aarch64-chromebook.install` asks interactively
  whether to `dd` the kpart to the partition before the root partition (root on p2, kernel on p1). Source:
  [PKGBUILD](https://github.com/archlinuxarm/PKGBUILDs/blob/master/core/linux-aarch64/PKGBUILD),
  [config](https://github.com/archlinuxarm/PKGBUILDs/blob/master/core/linux-aarch64/config).
  `linux-aarch64` is `PREEMPT_DYNAMIC`, `PREEMPT_RT` not set (RT is mainline since 6.12, so an RT
  variant is a config change).
- **Boot pieces in ALARM's `alarm` repo:** `raspberrypi-bootloader`, `firmware-raspberrypi`,
  `uboot-raspberrypi` 2025.01, `uboot-odroid-n2` 2025.10, `vboot-utils` (r2729, 2023-02; old but
  only `vbutil_kernel`/`cgpt` are needed). Firmware: Arch's split `linux-firmware-*` packages
  (`linux-firmware-mediatek`, `-qcom`, `-atheros`, 20261124) are in ALARM too.
- **armv7h is not behind** (contrary to PLAN.md's assumption; compared from the repository
  databases 2026-12-09, `cache/alarm-db/`): 11,990 of 13,078 packages common to aarch64 and armv7h
  have the same version; glibc, gcc 16.1, python 3.14.10, systemd 262.2, Mesa 26.3.1, Qt 6.12.1,
  PipeWire 1.6.12, mkinitcpio 42.2, `linux-armv7` 7.3.8 are identical. Lagging on armv7h:
  PySide6 6.12.0 (aarch64 6.12.1), Firefox 157 (161), SuperCollider 3.13.1 (3.14.1), sfizz 1.1.1
  (1.2.3), Surge XT 1.2.3 (1.3.4); 494 packages exist only for aarch64 (e.g. chromium,
  android-tools). The baseline is still ARMv7-A + NEON without VFPv4 (iterations.md, 4).

### Image builders

- **[mkosi](https://github.com/systemd/mkosi)** 27.1 is in Arch `extra` (ALARM's copy is a stale
  mkosi 14 from 2023: run it on the x86_64 host or from Arch's `any` package). It supports
  `Distribution=arch` with `Architecture=arm64`/`arm` (mirror `mirror.archlinuxarm.org`), foreign
  architectures with a registered user-mode emulator (we have qemu-user binfmt), outputs `disk`
  (GPT), `tar`, `directory`, `uki`, `cpio`, bootloaders `systemd-boot`/`grub`/`uki`/`none`, and
  `Devicetrees=` for UKIs; it runs unprivileged by default
  ([man page](https://github.com/systemd/mkosi/blob/main/mkosi/resources/man/mkosi.1.md)).
  Not covered: MBR disks, raw bootloader blobs at fixed offsets (N2, Pi's firmware is fine on
  FAT), Android boot images. ChromeOS kernel partitions should be expressible through
  systemd-repart (`Type=` the ChromeOS kernel GUID, `Flags=` for the priority/tries/successful
  attribute bits, `CopyBlocks=` the kpart), untested.
- **pacstrap/arch-install-scripts** (Arch `extra`, 32) works in a privileged container; the
  common ARM pattern is simpler: extract ALARM's tarball, `arch-chroot`/`systemd-nspawn` under
  qemu-user, `pacman -S`, `mkinitcpio -P`, copy into a loop-mounted image. That is exactly what
  DanctNIX does (below). [archiso](https://gitlab.archlinux.org/archlinux/archiso) (Arch `extra`,
  92) builds x86_64 live ISOs only: not useful for device images.
- **ALARM publishes no image builder**, only tarballs plus manual install steps per platform.

### Phones on Arch: DanctNIX (Arch Linux ARM on Mobile)

- [dreemurrs-embedded/Pine64-Arch](https://github.com/dreemurrs-embedded/Pine64-Arch) (releases
  20251224, 20250728; mirror pushed 2026-09), packages in
  [danctnix-packages](https://github.com/dreemurrs-embedded/danctnix-packages) (pushed 2026-12-01),
  image builder [arch-pine64-build](https://github.com/dreemurrs-embedded/arch-pine64-build)
  (2025-12). Devices: PinePhone, PinePhone Pro, PineTab, PineTab2 only, all U-Boot devices with
  SD cards; nothing with an Android bootloader. (Their 2019
  [arch-linux-santoni](https://github.com/dreemurrs-embedded/arch-linux-santoni) attempt for a
  Redmi 4X is abandoned.)
- **How they build:** `build.sh` extracts the ALARM tarball, adds their repository, installs
  `device-*` and UI packages in a chroot, patches `HOOKS=` in `/etc/mkinitcpio.conf` (adds their
  `resizerootfs` / `osk-sdl` hooks), runs `mkinitcpio -P`, then `losetup` + `mkfs.vfat`/`mkfs.ext4`
  + `dd` of U-Boot at the device's offset. Initramfs = stock **mkinitcpio** with extra hooks.
- **USB networking:** `danctnix-usb-tethering` is a systemd service in the *root filesystem*
  (not the initramfs): a shell script that sets up a configfs RNDIS gadget ("ConfigFS script is
  taken from postmarketOS") plus `dhcpd` from the `dhcp` package. So no debug network when the
  root mount fails; pmOS' initramfs has that.
- Device packages (`device-pine64-*`) are udev rules, gschema overrides, machine-info: the
  equivalent of pmOS' device packages without deviceinfo.

### Android/phone tools available on Arch

| Tool | Arch / AUR |
|---|---|
| `mkbootimg`, `unpack_bootimg`, `repack_bootimg`, `mkdtboimg`, `avbtool`, `fastboot`, `adb`, `img2simg` | Arch `extra/android-tools` 37.0.1 (x86_64; ALARM aarch64 only) |
| `heimdall` (Samsung flashing) | Arch `extra/heimdall` 2.2.2 (ALARM both arches); AUR `heimdall-git` |
| `abootimg` | AUR (`abootimg` 0.6, 2021; `abootimg-git`, 2019) |
| `vboot-utils` (`vbutil_kernel`, `cgpt`) | ALARM `alarm/vboot-utils` (2023); AUR `vboot-utils` 154 (2026-10) for x86_64; AUR `cgpt-bin` |
| `depthcharge-tools` | AUR 0.6.2, flagged out of date, last change 2024-01 ([upstream](https://github.com/alpernebbi/depthcharge-tools) active, 2026-12; ships kernel/initramfs hooks only for Debian; the Alpine package has none) |
| qcom userspace `qrtr`, `rmtfs`, `pd-mapper`, `tqftpserv` | AUR only (one maintainer, 0 votes, 2026-01..05); `hexagonrpcd` AUR (2024-07); not in Arch or ALARM |
| `pmbootstrap` | Arch `extra/pmbootstrap` 3.13.0 (2026-12-03), also in ALARM |
| mkinitcpio network hooks | Arch `extra/mkinitcpio-netconf`, `-dropbear`, `-utils`: `ip=`-style networking and an SSH shell in the initramfs for remote unlock. No USB gadget hook in Arch or the AUR (`systemd-gadget`, `libusbgx`, `gt-git` are rootfs tools) |
| `tinydm` | AUR, orphaned, out of date (2024-08) |
| `greetd` 0.10.3, `cage` 0.3.1, `labwc`, `niri` | Arch `extra` (and ALARM) |

## Per device

### QEMU (x86_64, aarch64)

Exists: everything. mkosi `Format=disk` with systemd-boot/UKI, or pacstrap into a GPT image with
the Arch cloud image as a model (the desktop VM of iterations 6-9 already uses the cloud image).
aarch64 guests: ALARM tarball or mkosi `Architecture=arm64`, booted with UEFI (edk2 `aarch64`
firmware from Arch's `edk2-aarch64`). Missing: nothing; our session package and a qemu guest
package (nura-builds' `nura-qemu-guest`). **Effort: 1-2 days.**

### Raspberry Pi 4

Exists: ALARM `ArchLinuxARM-rpi-aarch64-latest.tar.gz`, `linux-rpi` 6.18.67 (Raspberry Pi
Foundation tree, aarch64 + armv7h, updated weekly), `raspberrypi-bootloader`, overlays, `uboot-
raspberrypi` ([platform page](https://archlinuxarm.org/platforms/armv8/broadcom/raspberry-pi-4):
FAT32 boot partition + ext4 root, MBR; its text still speaks of "mainline kernel and U-Boot" for
aarch64, the package repository has moved to `linux-rpi`). Missing compared to nura-builds: the
`linux-rpi-rt` recipe (a config fragment on top of the same Foundation tree, so a PKGBUILD derived
from ALARM's `linux-rpi`), the zynthian hardware bits (device-zynthian-rpi4: config.txt overlays,
journald/coredump drop-ins), an image script (tarball + `pacman -S` + `dd`, or mkosi with a
FAT ESP-less layout). **Effort: 2-4 days** (plus the RT kernel build, ~1 day).

### ODROID N2

Exists: ALARM aarch64 tarball, `linux-aarch64` 7.3 with `ARCH_MESON`, `DRM_MESON`, `DRM_MESON_DW_HDMI`;
`uboot-odroid-n2` 2025.10 ([PKGBUILD](https://github.com/archlinuxarm/PKGBUILDs/tree/master/alarm/uboot-odroid-n2));
install steps ([platform page](https://archlinuxarm.org/platforms/armv8/amlogic/odroid-n2)): MBR,
one ext4 partition from sector 4096, `extlinux.conf`, U-Boot `dd` to sector 1. The old
`linux-odroid-n2` 4.9 vendor kernel is still in the repository: avoid. Missing: the RT kernel
(nura-builds' `linux-postmarketos-amlogic-rt` is pmOS' amlogic kernel: 20 patches, mostly for TV
boxes and the MNT Reform; for the N2 alone mainline is enough, so an RT config of
`linux-aarch64` would do), an image script (mkosi can't place U-Boot at sector 1 of an MBR disk:
use the tarball + `dd` route). **Effort: 2-4 days.**

### Lenovo IdeaPad Duet (google-kukui, krane)

What exists:

- **ALARM** (above): `linux-aarch64-chromebook` builds a kukui kpart from the current mainline
  kernel, `ArchLinuxARM-aarch64-chromebook-latest.tar.gz` exists, `vboot-utils` in the `alarm`
  repository. No platform page for MT8183 devices, so untested by ALARM as far as the site says.
- **pmOS' kukui kernel is mainline now:** `linux-postmarketos-mediatek-mt81` 7.2.7 from kernel.org
  with 7 patches (one for MT8183 Bluetooth, one power-domain patch, five for MT8186); device
  package depends on `alsa-ucm-conf-cros`, `depthcharge-tools`, `linux-firmware-{mediatek,ath10k,qca}`,
  `soc-mediatek-mt8183`, `postmarketos-cros-common` (pmaports checkout 2026-10-27,
  `device/community/device-google-kukui`, `linux-postmarketos-mediatek-mt81`). deviceinfo:
  `cgpt_kpart`, `depthcharge_board=mt8183`, lzma compression.
- **hexdump0815 / velvet-os** ([linux-mainline-on-arm-chromebooks](https://github.com/hexdump0815/linux-mainline-on-arm-chromebooks),
  [kukui page](https://github.com/velvet-os/imagebuilder/blob/main/systems/chromebook_kukui/readme.md)):
  Debian 13 (older: Ubuntu) SD card images, not Arch; kukui is "high priority", latest image
  release 260130-01 (2026-01), test images spring 2026. The kernel recipe
  ([linux-mainline-mediatek-mt81xx-kernel](https://github.com/hexdump0815/linux-mainline-mediatek-mt81xx-kernel),
  `readme.cbm`, last release 6.18.34, 2026-06) is a useful reference: stable kernel + MT8183
  patches (Bluetooth fix, it6505/DPI, display resume hacks for kukui/jacuzzi) + merged config
  fragments, kpart = `lz4` + `mkimage -f auto` with all `mt8183-kukui-*` DTBs + `vbutil_kernel`
  with dev keys, two kernel partitions (second for test boots). Known issues listed there: krane
  USB bandwidth problems "especially with USB audio" (matters for zynthian), first-boot rotation
  reboot, sound setup incomplete (internal mic levels, headset mic).
- **The gist** the user remembered ([baldrailers](https://gist.github.com/baldrailers/09ba52a17219ca1e8fbf233dc8a4b375/),
  fork of rstacruz's) is Arch Linux ARM *inside ChromeOS' Crostini container* (LXC in the termina
  VM), not a native install; its image source (linuxcontainers.org) shut down in 2024 per the
  comments. Not useful for us.
- [depthcharge-tools](https://github.com/alpernebbi/depthcharge-tools): `mkdepthcharge` (wraps
  mkimage + vbutil_kernel, board defaults) and `depthchargectl` (writes images to kernel
  partitions, sets cgpt priorities, hooks on kernel updates: Debian only). AUR package stale.

Missing on Arch compared to pmOS: `alsa-ucm-conf-cros` (pmOS packages the ChromeOS UCM configs; not
in Arch or the AUR under that name), an initramfs inside the kpart (ALARM's is `noinitrd`; fine
for zynthian, but no USB debug networking and the kpart has a 32 MB limit for kernel + DTBs +
initramfs), a non-interactive update of the kernel partition (ALARM's `.install` asks `[y|N]` on a
terminal, so unattended upgrades skip it; depthcharge-tools or a small alpm hook would do it, and
could set cgpt priorities for test boots), the image script (GPT
with ChromeOS kernel partitions via `cgpt` or systemd-repart). **Effort: 4-7 days** (image +
UCM package + update hook; then a test round on the device). Risk: whether krane's USB audio
issues are any better or worse than with pmOS' kernel (same mainline base, so likely the same).

### Pixel 3 (google-blueline, sdm845)

Exists on Arch: `android-tools` (mkbootimg, mkdtboimg, fastboot), `linux-firmware-qcom`, AUR
packages of `qrtr`, `rmtfs`, `pd-mapper`, `tqftpserv` (needed for Wi-Fi), `hexagonrpcd`. No
sdm845 kernel in Arch, ALARM or the AUR; no Arch port for any sdm845 phone (a 2022
[Renegade forum guide](https://forum.renegade-project.tech/t/install-archlinux-on-your-oneplus-6t-oneplus-6-or-pocophone-f1/2530)
builds sdm845-mainline 5.18 by hand for OnePlus 6; Manjaro ARM had a
[WIP merge request](https://gitlab.manjaro.org/manjaro-arm/applications/arm-profiles/-/merge_requests/1)
for OnePlus 6 profiles). pmOS gives us: `linux-postmarketos-qcom-sdm845` (sdm845-mainline tag
`sdm845-7.1-rc1-r0`, 2 patches), `firmware-google-blueline` + `-dtbo`, `alsa-ucm-conf-sdm845`,
`soc-qcom` (the daemons and their services), `qbootctl`, deviceinfo for the boot.img (pagesize
4096, appended DTB, `flash_kernel_on_update`). Missing on Arch: all of that, plus an initramfs
that mounts root from the userdata partition and a hook that rebuilds and flashes boot.img on
kernel updates. Doable (kernel PKGBUILD from pmOS' APKBUILD, firmware PKGBUILDs, mkinitcpio +
`mkbootimg` + alpm hook), but it re-creates pmOS for one device, and USB host mode (what zynthian
needs) doesn't work on either side yet (`docs/google-blueline.md` in nura-builds).
**Effort: 2-3 weeks.**

### Galaxy S5 mini (kminilte) and S III Neo (s3ve3g), armv7

Exists on Arch: ALARM armv7h userspace (current, see above), `heimdall`, `mkbootimg`; our own
mainline kernels (hjanetzek/linux branches; the recipes are plain kernel builds with a config and
patches, so a PKGBUILD is a mechanical port). No Arch port of any Exynos or MSM8226 phone exists.
Missing: boot.img generation (S5 mini: appended DTB, `create_initfs_extra`; S III Neo: QCDT in pmOS'
archived deviceinfo, our recipe uses an appended DTB), heimdall flashing on kernel updates, the
initramfs (root in an Android partition, USB networking + DHCP for debugging, the
`initfs_extra` split), firmware packages (`firmware-samsung-kminilte`), and our own conventions
(power key/screen-off, charging). Once the Pixel 3 tooling (mkinitcpio hooks, boot.img hook)
exists, each phone is about **one week**; without it, 2-3 weeks for the first. The latency
measurements and tuning (MDT, 480/128 frames) would have to be redone on the new userspace.

### Redmi Note 2 (hermes, MT6795)

Nothing exists on either side beyond the bring-up research in nura-builds; mainline MT6795 support
is partial upstream. Not an Arch question yet.

## Kernels: tracking pmOS' recipes

pmOS kernel recipes are APKBUILDs that download a tarball or tag, apply `*.patch`, copy a config
and run `make`, then install the image, modules and dtbs.
Porting one to a PKGBUILD is the same work as our other conversions (`tools/apk2pkg.py` handles
sources and patches; the install part is ~20 lines, ALARM's `linux-aarch64` is the template).
Tracking upstream changes: a weekly check of the pmaports path (`device/*/linux-postmarketos-*`)
for new pkgver/patches, then copy patches + config: small per bump, but a recurring cost per
device. For the devices that matter:

| Kernel | pmOS | Arch alternative |
|---|---|---|
| kukui (MT8183) | mainline 7.2.7 + 7 patches | ALARM `linux-aarch64` 7.3.8 as is (kpart subpackage) |
| amlogic (N2) | mainline 7.2.10 + 20 patches (TV boxes, Reform) | ALARM `linux-aarch64` as is |
| sdm845 (Pixel 3) | sdm845-mainline 7.1-rc1 + 2 patches | port the recipe |
| RT variants (RPi 4, N2) | our own recipes in nura-builds | config fragment on ALARM's `linux-rpi` / `linux-aarch64` |
| kminilte, s3ve3g | our own (hjanetzek/linux) | port the recipe (we own it anyway) |

## Kiosk session

`greetd` with `initial_session` (autologin of a user into a command, e.g. `cage -- zynthian` or
`niri --session`) replaces pmOS' tinydm + base-ui: both in Arch `extra`
([greetd](https://sr.ht/~kennylevinsen/greetd/), [cage](https://github.com/cage-kiosk/cage)).
Alternatives: a systemd unit with `User=`, `PAMName=login`, `TTYPath=/dev/tty1` running cage
directly (no display manager at all), or `getty@tty1` autologin + a shell profile. tinydm itself
is in the AUR, orphaned. PLAN.md phase 2's session package (autologin + cage or niri, PipeWire,
realtime limits) fits this directly. **Effort: 1-2 days**, shared by all devices.

## What we still need pmOS for vs. what Arch covers

**Arch covers:**
- QEMU, Raspberry Pi 4, ODROID N2: ALARM kernels (current mainline / Foundation), bootloaders,
  tarballs; images by a small script (tarball + chroot + `dd`) or mkosi (QEMU, GPT devices).
- The Duet, with some work: ALARM already builds the kukui kpart from mainline 7.3; missing are
  the ChromeOS UCM package, an update hook and the image script.
- The kiosk session (greetd + cage/niri), armv7h userspace (on par with aarch64 except a few
  packages), the flashing tools (heimdall, fastboot, mkbootimg), and even pmbootstrap itself.

**Still pmOS (or rebuilding a piece of pmOS on Arch):**
- The phones (Pixel 3, S5 mini, S III Neo, later Redmi Note 2): boot.img generation and
  re-flashing on kernel updates (boot-deploy), the initramfs that mounts root from userdata with
  USB networking + DHCP for debugging (mkinitfs), deviceinfo as the per-device description,
  sdm845 kernel and firmware packages, the qcom daemons as maintained packages. Arch has the
  low-level tools but nobody has assembled them for Android-bootloader phones; DanctNIX only
  targets U-Boot devices and does USB networking in the root filesystem.
- Community maintenance of device kernels other than ALARM's: on Arch we'd own every
  non-multi-platform kernel ourselves (true for kminilte/s3ve3g already).

A plausible split: Arch images for QEMU, RPi 4, N2 and the Duet (phase 2 of PLAN.md, in that
order), the phones stay on nura-builds/pmOS (built with pmbootstrap, which runs on an Arch host),
sharing the zynthian recipes' logic and our kernel branches.
