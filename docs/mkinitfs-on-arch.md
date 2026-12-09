# postmarketOS' mkinitfs and boot-deploy on Arch Linux

Research of 2026-12-09: can arch-builds reuse postmarketOS' initramfs generator
([postmarketos-mkinitfs](https://gitlab.postmarketos.org/postmarketOS/postmarketos-mkinitfs), Go)
and [boot-deploy](https://gitlab.postmarketos.org/postmarketOS/boot-deploy) (shell) for phone and
Chromebook images, instead of writing mkinitcpio hooks? What we rely on from them: root inside a
disk image written into one Android partition (found via `pmos_root_uuid`/`pmos_boot_uuid`), USB
gadget networking with its own DHCP server (172.16.42.1) and a debug shell, a small initramfs plus
initramfs-extra for tight boot partitions, deviceinfo-driven boot files (Android boot.img with an
appended DTB or QCDT).
Context: [images-ecosystem.md](images-ecosystem.md) (what Arch offers per device).

Versions: mkinitfs 2.12.2, boot-deploy 0.25.0, pmaports `eaa75f6d` (postmarketos-initramfs
3.12.5), Arch's `linux` 7.3.7-arch1-1, ALARM's `linux-aarch64` 7.3.8-1.

## Short answer

**Yes, with small patches.** Built in arch-builds containers, the initramfs generated in an Arch
root filesystem by the alpm hook, a boot.img made by boot-deploy, and booted in QEMU/KVM the way an
Android bootloader would boot it: the init found the boot and root partitions *inside* the
"userdata" partition (loop device, `pmos_root_uuid`), set up the USB gadget on dummy_hcd, its DHCP
server gave the host side 172.16.42.2, and it switched root into Arch's systemd. boot-deploy made
correct boot.imgs for the S5 mini's (appended DTB) and the S III Neo's (QCDT) deviceinfo.

What it took (all small, details below): our own static busybox (Arch's runs its own applets
before PATH), 2 lines in the init scripts, Arch paths in the two file lists, one Go patch (kernel
version), one C patch in unudhcpd (glibc), one in boot-deploy (systemd-boot), an alpm hook instead
of the apk trigger. **Recommendation: reuse mkinitfs + boot-deploy for the phones**; for the Duet
it works too (aarch64 tested in a container), but it gains little there.

## What was built and tested

PKGBUILDs in `pkgs/base/`, all built with `tools/build.sh` (x86_64, clean container; namcap
clean apart from empty-directory warnings):

| Package | What | Notes |
|---|---|---|
| `postmarketos-mkinitfs` 2.12.2 | the Go generator | patch: kernel version; alpm hooks; `provides=(initramfs)` (Arch's kernels depend on it) |
| `boot-deploy` 0.25.0 | boot files from deviceinfo | patch: systemd-boot only where wanted; `os-customization` with `distro_prefix=pmos`; check() runs (needs `bc`) |
| `postmarketos-initramfs` 3.12.5 | pmaports' init scripts + our file lists | 2 small init patches; Arch paths |
| `busybox-initramfs` 1.36.1 | static busybox for the first stage | Arch's config minus standalone shell, full modprobe; patch: zstd modules |
| `unudhcpd` 0.5.0 | the initramfs' DHCP server | patch: glibc; the AUR has 0.2.1 |
| `generate-kernel-cmdline` 1.0 | `/usr/lib/kernel-cmdline.d` → command line (Rust) | boot-deploy uses it when deviceinfo has no `kernel_cmdline` |
| `mkbootimg-osm0sis` 2021.08.06 | mkbootimg with `--dt` (QCDT) | the S III Neo's boot.img; android-tools' mkbootimg can't |

Sources come from the git tags: gitlab.postmarketos.org now redirects to gitlab.nura.eco, whose
archive tarballs and raw files need a login (`/users/sign_in`), git clones don't. The init scripts
are therefore copied into `pkgs/base/postmarketos-initramfs/` (with the pmaports commit noted).

Tests (scripts in `tools/mkinitfs-test/`, host side `run-*.sh`, container side the rest):

1. **Root filesystem** (`run-rootfs.sh` → `build-rootfs.sh`): a fresh Arch container gets
   `/usr/share/deviceinfo/deviceinfo` (a QEMU x86_64 test device with
   `deviceinfo_create_initfs_extra="true"`, `generate_bootimg="true"` and the S5 mini's flash
   offsets), `/etc/fstab` with fixed UUIDs, then `pacman -S linux postmarketos-initramfs
   android-tools`. The alpm hook copied the kernel to `/boot/vmlinuz-linux`, ran mkinitfs (1.3 s)
   and boot-deploy: `/boot/{initramfs,initramfs-extra,boot.img}`. boot-deploy took
   `pmos_boot_uuid`/`pmos_root_uuid`/`pmos_rootfsopts` from fstab into the boot.img's command line.
2. **Disk image** (`run-assemble.sh` → `assemble.sh`, no loop devices, no privileges): the
   exported container as an ext4 root and the `/boot` contents as an ext2 boot filesystem
   (`mkfs -d`), both in a msdos-labelled image as pmbootstrap writes it, that image inside the
   "userdata" partition of a GPT disk (after an 8 MiB "misc").
3. **Boot** (`run-vm.sh`, `/mnt/ssd860/qemu/arch-builds-mkinitfs/`, KVM, no network): kernel,
   ramdisk and command line taken out of boot.img with `unpack_bootimg`, the disk as virtio.
   Serial log (with `ignore_loglevel`):

   ```
   [pmOS-rd]: Setup usb network
   [pmOS-rd]:   Setting up USB gadget through configfs
   [pmOS-rd]: Starting unudhcpd with server ip 172.16.42.1, client ip: 172.16.42.2
   [pmOS-rd]: Mount subpartitions of /dev/vda2
   [pmOS-rd]: Mount boot partition (/dev/loop0p1) to /boot (read-only)
   [pmOS-rd]: Extract /boot/initramfs-extra
   [pmOS-rd]:   ❬❬ PMOS STAGE 2 ❭❭
   [pmOS-rd]: Starting systemd-udevd version 262.2-1-arch
   [pmOS-rd]: USBTEST: UDC: dummy_udc.0
   [pmOS-rd]: USBTEST: udhcpc: lease of 172.16.42.2 obtained from 172.16.42.1, lease time 3628800
   [pmOS-rd]: Resize 'ext4' root filesystem (/dev/loop0p2)
   [pmOS-rd]: Mount root partition (/dev/loop0p2) to /sysroot (read-write) with options defaults
   [pmOS-rd]: Switching root
   Welcome to Arch Linux!
   REPORT: mount: / /dev/loop0p2 ext4 8f6b1d2a-3c4e-4f5a-9b6c-7d8e9f0a1b2c
   REPORT: mount: /boot /dev/loop0p1 ext2 1a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d
   ```

   **USB gadget in QEMU:** works without a UDC from QEMU: `dummy_hcd` (a module in Arch's
   kernel) is a UDC and a host controller in one kernel. It's loaded in the first stage
   (`/usr/lib/modules/initramfs.load`, as pmaports' device packages do with `modules-initfs`),
   the init's configfs gadget (NCM) binds to `dummy_udc.0`, `usb0` gets 172.16.42.1 and unudhcpd
   runs; a test hook (`50-usb-test.sh`) loads `cdc_ncm` for the host side (`usb1`) and asks for a
   lease with busybox' udhcpc: granted. Both ends are in one network namespace, so this tests the
   gadget, unudhcpd and the DHCP exchange over the USB link, not routing to a PC. The telnet debug
   shell wasn't exercised (it needs `pmos.debug-shell`, which stops the boot).
4. **boot-deploy alone** (`run-bootdeploy-test.sh`): nura-builds' S5 mini deviceinfo (overlay,
   `_mainline` variables as plain ones) with a dummy zImage and DTB: header v0 boot.img, kernel =
   zImage + DTB (byte-identical), the S5 mini's offsets and page size. The S III Neo's
   (`bootimg_qcdt="true"`, dt.img from the kernel package in `/boot/dt.img`): needs
   `mkbootimg-osm0sis`; with it, a boot.img whose size includes the 60000-byte dt.img
   (2048 + 3000320 + 1501184 + 61440 bytes, page-aligned kernel, ramdisk, dt).
5. **Arch Linux ARM** (`run-alarm-test.sh`, aarch64 under qemu-user; mkinitfs cross-built with
   `GOARCH=arm64`, unudhcpd compiled in the container, ALARM's busybox standing in for ours): with
   `linux-aarch64` installed, mkinitfs found the kernel (`7.3.8-1-aarch64-ARCH`, through the
   patch's `modules.order` fallback), the aarch64 interpreter (`/lib/ld-linux-aarch64.so.1`
   resolves through the archive's `lib -> usr/lib`), and boot-deploy copied initramfs (3.5 MB) and
   initramfs-extra (11.7 MB). Not booted; the aarch64 packages weren't built (Go and Rust under
   qemu-user are slow: CI's arm64 runners are the place).

## What needed changing, and why

### mkinitfs (Go)

- **Kernel version:** mkinitfs reads it from `/usr/share/kernel/<flavor>/kernel.release`, an
  Alpine convention. `0001-kernel-version-modules-dir.patch` (+20 lines) falls back to the one
  `/usr/lib/modules/<version>` with a `pkgbase` (Arch) or `modules.order` (ALARM's
  `linux-aarch64`, which has no pkgbase). Only one kernel is supported, as on pmOS.
- **The apk trigger** becomes an alpm hook (`90-mkinitfs-install.hook`, same paths as pmaports'
  trigger plus `usr/lib/modules/*/vmlinuz`): it copies the kernel to `/boot/vmlinuz-<pkgbase>`
  (what mkinitcpio's hook does on Arch; boot-deploy looks for `/boot/vmlinuz*`), then runs
  mkinitfs if there's a deviceinfo (`MKINITFS_SKIP=1` for image builds that run it once at the
  end, like pmbootstrap's `/in-pmbootstrap`). ALARM's `linux-aarch64` installs `/boot/Image`
  instead of `usr/lib/modules/*/vmlinuz`: the hook doesn't see it (our own kernel packages install
  Arch-style; for linux-aarch64 a line in the hook or the image script).
- Found on the way, upstream issues, not patched: module list entries that name a directory
  (`kernel/crypto/` in pmaports' `00-default.modules`) add nothing (`getModulesInDir` has
  `strings.Contains(".ko", path)` with the arguments swapped); a `src:dest` file entry ignores the
  destination when the source is an ELF with libraries (so `udevadm:/usr/bin/udevd` doesn't
  work); `-no-bootdeploy` writes nothing (the archives stay in the temporary directory).

### The initramfs (pmaports' postmarketos-initramfs)

- **busybox:** Arch's busybox is built with `FEATURE_SH_STANDALONE`/`PREFER_APPLETS`: its `ash`
  runs busybox' own `losetup`, `modprobe`, `blkid` before PATH. The init got busybox' losetup (no
  `--show`) and modprobe-small (no `-a`, no aliases) instead of util-linux' and kmod's: no loop
  device, no root. `busybox-initramfs` is Arch's config without those two, with the full modprobe
  (aliases, symbols, blacklist), without `tc` (doesn't build with current kernel headers), static
  (musl), installed to `/usr/lib/postmarketos-initramfs/busybox` (beside Arch's busybox) and put
  into the initramfs as `/usr/bin/busybox`.
- **zstd modules:** Arch's kernels compress modules with zstd; busybox only unpacks gzip/xz/bzip2,
  and calls `finit_module()` without `MODULE_INIT_COMPRESSED_FILE` ("Invalid ELF header magic").
  `0001-modutils-kernel-decompression.patch` (busybox, +8 lines) passes that flag for `*.zst`, so
  the kernel decompresses (`CONFIG_MODULE_DECOMPRESS`, Linux 5.17+, set in Arch's kernels). The
  alternative, kmod's modprobe in the first stage, was measured: initramfs 4.4 → 8.5 MB (kmod
  pulls libcrypto, libzstd, liblzma, brotli). Our own phone kernels can simply use
  uncompressed or xz modules; ALARM's `linux-aarch64` ships them uncompressed.
- **Init scripts:** `0001-init-busybox-extras-optional.patch` (Alpine splits telnetd etc. into
  busybox-extras; ours has them) and `0002-init-systemd-udevd.patch` (systemd's udevd is
  `/usr/lib/systemd/systemd-udevd`, a link to udevadm, not in PATH). Otherwise pmaports' scripts
  as they are: the init only needs busybox, util-linux' blkid/losetup, unudhcpd; the second stage
  udev, kmod, the filesystem tools, all in Arch.
- **File lists** (`00-initramfs-base.files`, `00-initramfs-extra-base.files`): Arch paths;
  `/lib64/ld-linux-x86-64.so.2` (x86_64's glibc interpreter: mkinitfs' library scan adds
  `/usr/lib/ld-linux-x86-64.so.2`, and the archive has no `lib64` link; optional, so the list is
  the same on aarch64/armv7h, whose interpreter is in `/lib`); `libkmod`/`libblkid` for udev's
  `dlopen()`; the terminus font from `/usr/share/kbd/consolefonts`; `iskey`, `beebzzr`,
  `buffyboard` optional (not packaged / AUR).
- **unudhcpd:** `getprotobyname("udp")` reads `/etc/protocols` on glibc (musl has it built in);
  the initramfs has none: "getprotobyname failed", no DHCP server. Patched to `IPPROTO_UDP`
  (upstreamable).
- Missing compared to pmOS: the FDE unlocker (unl0kr, AUR), the splash (plymouth hook), `beebzzr`
  (vibration), buffyboard (iskey: packaged since, see below). Harmless messages: mdev's
  `/lib/mdev/persistent-storage` (not in pmaports' lists either), the firmware path
  `/lib/firmware/postmarketos`.

- **Missing tools must not hang the boot** (found 2026-12-09 in the Redmi Note 2's boot-only test:
  our initramfs with Nura's musl initramfs-extra on pmOS_boot; candidates to report upstream,
  `0003-init-fsck-unavailable-no-iskey.patch`): `check_filesystem` counted e2fsck's exit code
  127 (not runnable: it comes from initramfs-extra, here a mismatched one) as a broken
  filesystem, and then waited for `iskey KEY_LEFTSHIFT KEY_VOLUMEUP` in a busy loop, forever,
  since iskey wasn't in the initramfs ("iskey: not found" endlessly). Now 126/127 skip the check
  with a warning, and without iskey the "boot anyway" prompt continues after 10 s (with iskey
  the loop sleeps 0.1 s between checks). Also upstream: the f2fs branch tests `$?` of
  `status=$?` (always 0, so f2fs never fails the check). iskey is packaged now (`pkgs/base/iskey`,
  buffybox 3.6.0's iskey subproject, libevdev only) and in the first stage, so the
  debug-shell/halt keys at boot and the prompt work (on the Redmi Note 2 Volume Up/Down are
  gpio-keys / keypad on mainline). Tested in QEMU (`tools/mkinitfs-test/run-vm.sh` with
  `RAMDISK=` and a modified initramfs-extra in the disk image): e2fsck missing → "fsck not
  available (exit code 127), check skipped", boot; a failing fsck without iskey → "iskey not
  available: booting anyway in 10 s", boot 10 s later; the normal image with iskey: no change.
  e2fsck stays in initramfs-extra: the checks only run in the second stage, after the extra is
  unpacked.

- **A mismatched initramfs-extra must not take switch_root away** (the boot-only test's second
  run, 2026-12-09; candidate for upstream, `0004-init-repair-essential-tools-after-extra.patch`):
  the init unpacks initramfs-extra over the first stage with `cpio -iu`, replacing busybox'
  applet links with the extra's binaries. Nura's musl extra under our glibc first stage left
  `switch_root`, `modprobe`, udev, parted, e2fsck and resize2fs unrunnable ("not found"), and
  `exec switch_root` killed init: kernel panic, reboot loop (log from pstore/ramoops). Now, after
  unpacking, switch_root, mount, umount, modprobe, insmod, losetup and blkid are checked without
  running them (executable, an ELF for this machine with its program interpreter present; a
  first attempt ran `--help` and found that a wrong-architecture ELF is run as a shell script by
  ash, and that probing arbitrary tools is risky) and linked to the static busybox again when
  they can't run. The rest of the second stage fails soft already (udev, resize, fsck: messages).
  Tested in QEMU with an initramfs-extra whose ELF binaries name a missing interpreter and whose
  kmod isn't executable: "WARNING: switch_root (/usr/bin/switch_root) can't run here: busybox'
  instead", the same for modprobe, then switch root into Arch's systemd.

### boot-deploy

Plain POSIX shell; runs as is on Arch with `bc` and `gawk` (Alpine has those in busybox) and
`generate-kernel-cmdline`. One change: Arch's `systemd` package always ships systemd-boot (pmOS
splits it off), and boot-deploy installs systemd-boot into `/boot` whenever it finds it.
`0001-systemd-boot-only-where-wanted.patch` skips it for Android boot.img and depthcharge
devices; `deviceinfo_generate_systemd_boot="true"/"false"` overrides. Kept: `distro_prefix=pmos`
in `os-customization`, because the init parses `pmos_root_uuid` etc. boot-deploy also works with
any other initramfs (`boot-deploy -i initramfs-linux.img -d DIR -o /boot`): the boot.img part
doesn't depend on mkinitfs.

### Sizes (x86_64 test, Arch's generic kernel)

| | Size | Of which |
|---|---|---|
| initramfs (zstd) | 4.4 MB | 13.5 MB unpacked: 8.6 MB is Arch's `modules.*` index for 6000+ modules (a phone kernel's is tiny); the rest 2.4 MB zstd (busybox 1.3 MB, glibc 2.2 MB, blkid/losetup, unudhcpd) |
| initramfs-extra (gzip) | 13.3 MB | udev with libsystemd-shared (6 MB), kmod with libcrypto, btrfs/xfs/f2fs/e2fs tools |
| boot.img | 21.9 MB | 17.5 MB kernel |

pmOS' S III Neo first stage is 1.6 MB (zstd, musl); on glibc expect ~0.8 MB more. That matters
for the first stage only (in boot.img); initramfs-extra lives on the boot partition of the rootfs
image. Trimming (drop btrfs/xfs from the extra lists when unused, our own lists per device) is
possible through `/etc/mkinitfs/files-extra` or a device list.

## Dependencies

| Needed for | Arch (x86_64) | ALARM (aarch64) | AUR | Here |
|---|---|---|---|---|
| mkinitfs build | `go`, `scdoc` | same | | |
| busybox (initramfs) | `busybox` (unsuitable, above) | same | | `busybox-initramfs` (`musl`, `kernel-headers-musl` in both) |
| blkid, losetup, switch_root | `util-linux` | same | | |
| modprobe, udev | `kmod`, `systemd` | same | | |
| fs tools | `e2fsprogs`, `btrfs-progs`, `xfsprogs`, `f2fs-tools`, `dosfstools`, `parted`, `device-mapper` (lvm2) | same | | |
| font, input quirks | `terminus-font`, `libinput` | same | | |
| DHCP server | | | `unudhcpd` 0.2.1 (old) | `unudhcpd` 0.5.0 (patched) |
| `generate-kernel-cmdline` | | | | ours (Rust, `cargo`, `go-md2man`) |
| boot-deploy | `bc`, `gawk`, coreutils | same | | `boot-deploy` |
| Android boot.img | `android-tools` (mkbootimg, unpack_bootimg) | same | | |
| QCDT boot.img (S III Neo) | | | | `mkbootimg-osm0sis` |
| QCDT tables made by boot-deploy (`bootimg_qcdt_type`) | `dtc` | same | | dtbTool / dtbTool-exynos (pmaports) not packaged; nura-builds' s3ve3g kernel makes its dt.img itself |
| U-Boot images | `uboot-tools` | same | | |
| depthcharge kpart (Duet) | | | `depthcharge-tools` 0.6.2 (out of date) | not packaged; `vboot-utils` is in ALARM's `[alarm]` (AUR on x86_64) |
| keys/vibration/OSK/FDE in the initramfs | | | `buffyboard`, `unl0kr` 3.6.0 | `iskey`, `beebzzr` not packaged (optional) |
| heimdall (flashing) | `heimdall` | same | | (not part of this) |

## Effort for our devices

Done here (about a day): the packages above for x86_64, the patches, a working boot in QEMU.

**S5 mini and S III Neo** (armv7h, Android boot.img, root in USERDATA): what's left —

- the packages for armv7h (ALARM; PLAN.md puts armv7h last): the PKGBUILDs are arch-neutral, Go
  and Rust build on armv7h; CI or qemu-user: **0.5-1 day**;
- the kernels as Arch packages (our hjanetzek/linux branches, as in nura-builds): install
  `zImage` as `/usr/lib/modules/<ver>/vmlinuz` with `pkgbase`, DTBs to `/boot/dtbs/`, the S III
  Neo's dt.img to `/boot/dt.img`, modules uncompressed or xz: **1 day per kernel** (the recipes
  are plain builds);
- device packages (deviceinfo, `modules-initfs` → `/usr/lib/modules/initramfs.load`,
  `unudhcpd.conf` with nura-builds' per-phone addresses, `kernel-cmdline.conf`, firmware for the
  S5 mini, the power key/screen scripts): **1-2 days per phone**, mostly porting nura-builds'
  overlay packages from OpenRC to systemd;
- the image script (pmbootstrap install's part): ALARM armv7h root filesystem in a container,
  fstab with fixed UUIDs, mkinitfs once, boot + root in a msdos-labelled image, `img2simg` for
  heimdall's sparse flashing: **2-3 days** (`tools/mkinitfs-test/assemble.sh` is the prototype);
- testing on the phones (USB networking from the PC, kernel updates through the hook, the
  BOOT partition size of each): **1-2 days per phone**.

Together **about 2 weeks for both phones**, less than images-ecosystem.md's 2-3 weeks for the
first phone alone, because the initramfs and boot.img part (the unknown there) exists now. Ongoing: syncing the copied init scripts
when pmaports changes them (a diff against pmaports, a few times a year), and our 6 patches
(the mkinitfs, unudhcpd and busybox ones could go upstream).

**Lenovo IdeaPad Duet** (aarch64, depthcharge kpart): mkinitfs runs on ALARM (test 5), and
boot-deploy makes the kpart through `depthchargectl`, which needs `depthcharge-tools` packaged
(Python, AUR out of date): **1 day** on top of images-ecosystem.md's 4-7 days. But the Duet needs
none of what makes mkinitfs worth it: normal GPT partitions (no subpartitions), pmOS disables its
DHCP server there (`deviceinfo_disable_dhcpd="true"`), no tight boot partition. ALARM's
`linux-aarch64-chromebook` kpart (no initramfs) or mkinitcpio + a kpart hook is as good; using
mkinitfs there only buys one tool for all devices.

## Recommendation

**Reuse mkinitfs + boot-deploy for the phones; don't write mkinitcpio hooks.** Replicating what
we need with mkinitcpio means: subpartition discovery (loop + partition scan inside an Android
partition), USB gadget setup via configfs with a DHCP server and a telnet debug shell, a
two-stage initramfs (mkinitcpio has no initramfs-extra), deviceinfo semantics, and boot.img
generation on kernel updates. That's 1-2 weeks of new code that only we would maintain, against
pmOS' code that already handles dozens of Android quirks and is maintained upstream. The port cost
6 small patches (each under ~20 lines), an alpm hook and two file lists, and it boots.

Risks: pmOS rebranding/moving infrastructure (gitlab.nura.eco, login walls on archives: our
PKGBUILDs use git tags); the init scripts are a copy to keep in sync; glibc makes the first stage
somewhat larger than pmOS' musl one; busybox-initramfs is ours to maintain (Arch's busybox
is still 1.36.1 from 2023). For the Duet, decide with its image work; mkinitfs is optional there.

Not done: aarch64/armv7h package builds, a real-device boot, the telnet debug shell, FDE,
netboot (`postmarketos-mkinitfs-hook-netboot`: busybox' `nbd-client` is in busybox-initramfs, the
hook itself would be a copy).
