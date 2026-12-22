# Xiaomi Redmi Note 2 (hermes) on Arch Linux ARM

The first phone of arch-builds: the Redmi Note 2 ("hermes", MediaTek MT6795T, 8x Cortex-A53,
aarch64, 2 GB, 32 GB eMMC) with its mainline kernel, Arch Linux ARM in userdata, booted by
postmarketOS' initramfs (mkinitfs) from an Android boot image made by boot-deploy
([../mkinitfs-on-arch.md](../mkinitfs-on-arch.md)).

The device belongs to the **redmi-note2** session (nura-builds-hermes, the kernel's bring-up):
arch-builds builds packages and images; flashing is redmi-note2's call. The phone runs Nura in
userdata as the bring-up device, so **flashing userdata wipes it**: only with the user's agreement
and timing. A boot-only test (boot.img over SSH) is the cheap first step.

Bring-up facts, the bootloader, the partitions and what never to write: nura-builds-hermes'
`docs/xiaomi-hermes.md` (branch hermes). The kernel: <https://github.com/hjanetzek/linux>, branch
`linux-xiaomi-hermes-7.3.6` (draft PR #1: what works).

## What's built

| Package (pkgs/devices/) | What |
|---|---|
| `linux-xiaomi-hermes` | kernel.org's v7.3.6 + the fork's series (45 patches at 3eeaf4f63700), `xiaomi_hermes_defconfig`, clang. `/usr/lib/modules/7.3.6-<pkgrel>-hermes/vmlinuz` = the boot image's kernel: 4 KiB boot shim + Image, gzip, the DTB appended (the fork CI's `post.sh`); modules uncompressed; `/boot/dtbs/mediatek/mt6795-xiaomi-hermes.dtb` |
| `device-xiaomi-hermes` | the deviceinfo, the USB network, the power key service, UCM, the MDT session's hooks (below) |
| `mdt-kiosk` | MicroDexed-touch as the session the phone boots into (`mdt-kiosk-setup USER`; docs/engines.md) |

Plus the boot path from `pkgs/base` (set `boot`): `postmarketos-mkinitfs`, `postmarketos-initramfs`,
`busybox-initramfs`, `unudhcpd`, `boot-deploy`, `generate-kernel-cmdline` (and
`mkbootimg-osm0sis`, not needed here). All published to the release `aarch64` by build.yml (the
boot set on x86_64 too).

**The kernel recipe** comes from the fork's series: `tools/kernel-fork-pkgbuild.py
pkgs/devices/linux-xiaomi-hermes --bump` takes the branch's tip (or `--commit SHA`), downloads
`series/<branch>`'s asset `<branch>-<sha12>.tar.gz` (the fork CI publishes one per pushed commit),
rewrites the numbered patches, `source=()`, `sha512sums=()`, `_fork_branch`, `_fork_commit`,
pkgver (from the branch name) and pkgrel. Automatically: `kernel-fork.yml` (below).

### device-xiaomi-hermes

From nura-builds' device-xiaomi-hermes r7 (its mainline subpackage), OpenRC → systemd:

- `/usr/share/deviceinfo/deviceinfo`: Android boot.img v0, base 0x40000000, kernel +0x80000,
  ramdisk +0x4000000, second +0xf00000, tags +0xe000000, page 2048; gzip initramfs plus
  initramfs-extra; rootfs to userdata. **Command line**: `deviceinfo_kernel_cmdline=
  "bootopt=64S3,32N2,64N2"` (LK's 64-bit switch, read from the header; the kernel's own command
  line is built in with CMDLINE_FORCE and ignores the header). LK puts ~420 characters in front
  and crashes above ~73 of ours (then TWRP fails too, since LK reads boot's header on every start).
  So no `/usr/lib/kernel-cmdline.d` (another package's drop-in would end up in the header), and
  `/etc/fstab` names `/` and `/boot` by `LABEL=pmOS_root`/`LABEL=pmOS_boot`: with `UUID=`
  boot-deploy would add `pmos_boot_uuid=`/`pmos_root_uuid=`. It still adds
  `pmos_rootfsopts=defaults`: 47 characters. The boot-deploy hook
  `/usr/share/boot-deploy/hooks/50-xiaomi-hermes-cmdline` prints the line at every boot.img and a
  loud warning above 73 ("don't flash this boot.img").
- The initramfs can't get `pmos_*_uuid` anyway (CMDLINE_FORCE): it finds userdata's two
  subpartitions and `pmOS_boot`/`pmOS_root` by their labels. Tested in QEMU without them
  (`NO_UUIDS=1 tools/mkinitfs-test/run-vm.sh`): "Mount subpartitions of /dev/vda2", boot and
  root by label, switch_root into systemd.
- **USB network** as nura-builds' scheme: the phone 172.16.45.1, the PC 172.16.45.2, the
  gadget's host-side MAC 02:4e:52:48:45:01 (the PC's interface `enx024e52484501` through its .link
  file), serial `xiaomi-hermes` (deviceinfo `usb_network_host_addr`, `usb_serialnumber`;
  `/etc/unudhcpd.conf` for the initramfs' DHCP server). After the initramfs systemd-networkd
  (`/usr/lib/systemd/network/50-xiaomi-hermes-usb0.network`): the same address on usb0, a DHCP
  server handing out .2, the PC as default route (metric 1000) and 1.1.1.1 as DNS through
  systemd-resolved (the PC's NAT is the way out: mainline has no Wi-Fi). NetworkManager, if
  installed, leaves usb0 alone. This differs from pmOS' default 172.16.42.1 on purpose: the PC's
  ufw/NAT rules for the .45 network apply unchanged.
- `hermes-powerkey.service` (enabled by the preset, `systemctl preset` in post_install): the power
  key toggles the screen (backlight `bl_power` 4 + fb blank = display pipeline off, touchscreen
  inhibited), the screen goes off 5 minutes after it was switched on (**burn-in protection**),
  held 3 s: reboot, 8 s: power off. Settings in `/etc/default/hermes-powerkey`; logind ignores the
  key (`/usr/lib/systemd/logind.conf.d/50-hermes-powerkey.conf`).
- The MicroDexed-touch session is `mdt-kiosk`'s (docs/engines.md): `pacman -S mdt-kiosk`, then
  `mdt-kiosk-setup user` and the phone boots into MDT (`mdt-kiosk@user.service`, started about
  10 s after the kernel). This package adds the phone's hooks:
  - `/usr/lib/mdt-kiosk/conf.d/50-xiaomi-hermes.conf`: rotation 90 (the portrait panel), the
    ondemand governor (up at 50 % load, down after ~1 s: `MDT_UP_THRESHOLD`, `MDT_DOWN_FACTOR`),
    backlight 64;
  - `setup.d/50-xiaomi-hermes` (root): the governor and the backlight, the governor restored on
    stop;
  - `session.d/50-xiaomi-hermes-keys`: the keys relayed to MDT's control port (`hermes-mdt-keys`).
  `/etc/default/mdt-kiosk` overrides the defaults. hermes-powerkey's idle timeout (`IDLE`, 30 min
  without a press of the power key) stops the session and the next press starts it again.
  Before 1-9 the session was `hermes-mdt@<user>.service` (with `/etc/default/hermes-mdt`); an
  enabled instance is dropped on the upgrade with a hint.
- UCM for the card `mt6795-mt6331` (r7's jack-aware HiFi.conf: headphones when plugged in),
  `kernel.printk = 4 4 1 7` (the built-in loglevel=8 buries the console), Terminus 16x32 (the image
  writes `FONT=ter-132b` to `/etc/vconsole.conf`).
- Not ported: the downstream kernel (3.10), hermes-mainline-log (bring-up only), unudhcpd's OpenRC
  service (networkd does it).

No firmware: mainline uses none on this phone (no Wi-Fi, no GPU driver).

## The image

```sh
tools/image-phone.sh xiaomi-hermes            # packages from the releases
tools/image-phone.sh xiaomi-hermes --local    # out/aarch64/ first (packages not published yet)
tools/image-phone.sh xiaomi-hermes --packages "zynthian-ui"   # more packages
```

Steps (containers only, no loop devices, no sudo; [tools/image-phone/](../../tools/image-phone/)):
ALARM's aarch64 root filesystem (cache/alarm/, md5 and signature checked) imported as
`arch-builds-phone-aarch64:<date>`; in it `[arch-builds]` (the CI key trusted), ALARM's
linux-aarch64/linux-firmware/mkinitcpio removed, `/etc/fstab` with the labels, `pacman -S
device-xiaomi-hermes openssh sudo nano` with `MKINITFS_SKIP=1`, the user `user` (groups wheel,
audio, video, input; password from `out/images/xiaomi-hermes/user-password.txt`, made once;
`~/.ssh/id_ed25519.pub`/`id_rsa.pub` as authorized keys), ALARM's `alarm` user removed and root
locked, sshd + systemd-networkd + systemd-resolved + hermes-powerkey enabled,
systemd-firstboot masked, then `mkinitfs` once (boot-deploy makes `/boot/boot.img`). Then, in an
x86_64 container: `pmOS_boot` (ext2, 256 MiB) and `pmOS_root` (ext4) in a msdos-labelled image
as pmbootstrap writes it, `img2simg`, `tools/sparse-raw-split.py` (copied from nura-builds-hermes:
LK takes only RAW/DONT_CARE chunks below 128 MB). The script refuses a boot.img whose command line
is longer than 73 characters.

Output in `out/images/xiaomi-hermes/`: `boot.img`, `xiaomi-hermes.img` (raw, for dd or
tools/hermes-netflash.py), `xiaomi-hermes-sparse.img`, `xiaomi-hermes-raw.NN.img` (the pieces for
LK's fastboot), `packages.txt`, `SHA256SUMS`, `user-password.txt`. First image (2026-12-09,
device-xiaomi-hermes 1-3, linux-xiaomi-hermes 7.3.6-1, 115 packages): xiaomi-hermes.img 2.0 GB
(boot 256 MiB, root 1.7 GB, grown to all of userdata at the first boot), sparse 1.1 GB, 16
pieces of 120 MB; about 5 minutes on this machine with the downloads cached (rootfs under
qemu-user). Checked in the image: fstab by label, hostname, resolv.conf → systemd-resolved,
sshd/networkd/resolved/hermes-powerkey enabled, `alarm` gone, root locked, the user's
authorized_keys, no machine-id, pacman.conf with `[arch-builds]` and the sandbox back on.

`tools/bootimg-info.py A.img B.img` prints and compares boot image layouts.

## Flashing and testing (for the redmi-note2 session)

Never write preloader, lk, tee1/2, nvram, proinfo, protect1/2, seccfg, secro, expdb or the GPT.
Only `boot` (mmcblk0p7) and, with the user's OK, `userdata` (mmcblk0p17). TWRP stays in recovery
as the way back; the original boot.img: nura-builds `out/hermes/backup-20261207/boot.img`.

**1. Boot only (optional, keeps Nura):** Arch's boot.img (our kernel, our glibc initramfs) with
Nura's root in userdata. The initramfs finds Nura's pmOS_boot/pmOS_root by label and switches
into Nura's OpenRC; but it extracts *Nura's* initramfs-extra (musl) from pmOS_boot over its own
first stage, and the kernel release (7.3.6-1-hermes) has no module directory in Nura's root (the
hardware drivers are built in, so this mostly matters for loadable extras). So it tests LK + boot
shim + kernel + our first stage + the USB network, not Arch. Flash it the way redmi-note2 flashes
kernels (from Nura over SSH, `tools/hermes-mainline.sh sshflash`-style: copy, `dd` to
mmcblk0p7, compare MD5, reboot); back with Nura's own `/boot/boot.img` or the backup.

First boot-only test (redmi-note2, 2026-12-09, user-approved, the image's first boot.img): LK
accepted it (second-stage address 0 is fine), shim, kernel 7.3.6-1 and our initramfs ran, the USB
network came up as intended (serial xiaomi-hermes, host MAC 02:4e:52:48:45:01, the PC got
172.16.45.2, .1 answered pings); then the init looped on "iskey: not found": e2fsck from Nura's
initramfs-extra exited 127, the init took that for a broken root and waited for iskey forever.
Fixed in postmarketos-initramfs 3.12.5-2 (127 skips the check; without iskey the prompt goes on
after 10 s) and iskey 3.6.0-1 (now in the first stage); details in
[../mkinitfs-on-arch.md](../mkinitfs-on-arch.md). The boot.img after the fix: sha256
`4f5395381a352ab36b47e5ff2b639f88b998ecf1a67e988478c065ce308dbd0d` (15034368 bytes, the same
kernel, ramdisk 2707465 bytes). The second stage of a boot-only test runs Nura's init_2nd.sh
from Nura's initramfs-extra with our first stage's init_functions.sh.

Second boot-only test (2026-12-09, boot.img 4f539538…): the fsck fix worked ("check skipped"),
root mounted, "Switching root", then "switch_root: not found" and a kernel panic (reboot loop;
log from pstore/ramoops in nura-builds `out/hermes/arch-test2-pstore/`): Nura's musl
initramfs-extra, unpacked over our first stage, had replaced switch_root, modprobe and the other
tools with binaries that can't run under glibc. Fixed in postmarketos-initramfs 3.12.5-3 (after
unpacking, the essential tools that can't run are linked to busybox again; QEMU-tested with an
unusable extra). The user chose the full image as the next test (no third boot-only test).

Image for that test (2026-12-09 16:11, postmarketos-initramfs 3.12.5-3, iskey 3.6.0-1,
device-xiaomi-hermes 1-3, linux-xiaomi-hermes 7.3.6-1): boot.img sha256
`8672e7d5ee4a87b375ca1de78cfd98d2ed4edea882f8d824e1ba7d780f3a088b`, xiaomi-hermes.img
`82364ede6a4e85cc6cf7a99eae1b90b92dd830f92d6f88f7562c1ff96d8ceec0`, the rest in `SHA256SUMS`.
Checked in it: fstab by label, our initramfs-extra (aarch64 glibc) on pmOS_boot next to the same
boot.img, sshd/networkd/resolved/hermes-powerkey enabled, `user` in wheel/audio/video/input
with two authorized keys (0600), no `alarm`, root locked, usb0 network file and
`/etc/unudhcpd.conf` (172.16.45.1/.2), resolv.conf → resolved, hostname xiaomi-hermes, deviceinfo
with the USB serial and host MAC, no machine-id.

**2. The whole image (wipes Nura in userdata; only with the user's agreement):** userdata can't be
rewritten from the system living in it: LK's fastboot (or TWRP/the initramfs debug shell with
nura-builds-hermes' `tools/hermes-netflash.py xiaomi-hermes.img /dev/mmcblk0p17`, 25 MB/s, no
sparse limits).

```sh
cd ~/bastel/github/arch-builds/out/images/xiaomi-hermes
sha256sum -c SHA256SUMS
adb reboot bootloader            # from TWRP; or Power + Volume Down
fastboot oem off-mode-charge 0   # a kernel that doesn't come up must not boot-loop on the charger
fastboot flash boot boot.img
for f in xiaomi-hermes-raw.*.img; do fastboot flash userdata "$f"; done
fastboot reboot
```

Flashed for the first full test from TWRP (redmi-note2): `xiaomi-hermes.img` streamed with
`adb exec-in dd of=/dev/block/mmcblk0p17 bs=1048576` and boot.img to mmcblk0p7 the same way, then
`sync`, both compared by MD5. TWRP's dd rejects `conv=fsync`: plain dd, then sync.

**First boot of the full image (2026-12-09, boot.img 8672e7d5…): it works.** USB network after
7 s, SSH at ~20 s, Arch Linux ARM, `uname -r` 7.3.6-1-hermes, 8 CPUs, root grown to 26 GB on
loop0p2, networkd/sshd/hermes-powerkey active, the charger online and charging (CDP, 4147 mV),
the sound card with its UCM (JackControl "Headphones Jack"), no failed units. Kernel-only
journal errors (fhctl_parse_dt clocks, mtk-socinfo -ENOENT) are the same as on Nura. Fixed after
it (device-xiaomi-hermes 1-4, the image script): networkd-wait-online's 2-minute timeout (the
system stayed "starting"), usb0 with the initramfs' /16 next to networkd's /24, no clock floor
after the RTC reset, sudo's lecture.

**Updating the phone** (no reflash needed for these): the PC's NAT for the phone's network exists
(ufw: route `enx024e52484501` → the uplink, MASQUERADE 172.16.40.0/21), so on the phone

```sh
ip route                     # default via 172.16.45.2 dev usb0 (networkd)
resolvectl query archlinuxarm.org     # DNS 1.1.1.1 through the NAT
sudo pacman -Syu             # device-xiaomi-hermes 1-4 and whatever else is new
echo 'Defaults lecture=never' | sudo tee /etc/sudoers.d/20-lecture   # the image script's change
timedatectl timesync-status  # timesyncd (NTP, UDP 123) through the same NAT
```

If the clock is far off, TLS (pacman's mirrors, GitHub) fails first: `sudo date -s "<the PC's
date -u>"` once, then timesyncd keeps it (and stores it in /var/lib/systemd/timesync/clock).

**Expected first boot:** LK → the boot shim (a red band, then green, at the top of the screen) →
the kernel's messages on the screen (loglevel=8) → the initramfs ("pmOS-rd" lines): USB gadget
up (NCM, serial xiaomi-hermes, host MAC 02:4e:52:48:45:01), DHCP on 172.16.45.1 → the PC's
`enx024e52484501` gets 172.16.45.2; "Mount subpartitions of /dev/mmcblk0p17", pmOS_boot,
initramfs-extra, the root resized to fill userdata (first boot only, some seconds), switch root
→ "Welcome to Arch Linux ARM" → systemd: networkd on usb0 (172.16.45.1 again, DHCP server),
sshd, hermes-powerkey (the screen goes off after 5 minutes; power key toggles) → login prompt
on tty1 (Terminus 16x32).

```sh
ssh user@172.16.45.1                    # the key from the image, or the password file
systemctl --failed; uname -r            # 7.3.6-1-hermes
ls /boot                                # boot.img initramfs initramfs-extra vmlinuz-linux-xiaomi-hermes dtbs
```

When the initramfs doesn't find its root: its debug shell on `telnet 172.16.45.1 23` (as Nura's).

**Kernel updates on the phone** (`pacman -Syu`): mkinitfs' hook rebuilds `/boot/boot.img`
(the hook prints its command line); nothing writes the boot partition by itself
(`deviceinfo_flash_kernel_on_update` is off): `sudo dd if=/boot/boot.img of=/dev/mmcblk0p7 bs=1M
conv=fsync` (check the printed command line first), then reboot.

## boot.img compared with nura-builds' working one

`tools/bootimg-info.py out/images/xiaomi-hermes/boot.img
~/bastel/github/nura-builds/out/hermes/mainline/boot-mainline-106.img` (106: the redmi-note2
session's boot image of the same fork state, with the ramdisk of the phone's Nura mkinitfs):

| | arch-builds (image of 2026-12-09) | nura-builds boot-mainline-106 |
|---|---|---|
| header | v0, page 2048 | v0, page 2048 |
| kernel | 0x40080000, 12321671 bytes | 0x40080000, 12321936 bytes |
| kernel content | gzip → 28826112 bytes: boot shim (4096) + arm64 Image; DTB appended (30581 bytes, `xiaomi,hermes`, `mediatek,mt6795`) | the same sizes and form |
| ramdisk | 0x44000000, 2663776 bytes, gzip (glibc first stage) | 0x44000000, 1763955 bytes, gzip (musl) |
| second | size 0, address 0x0 | size 0, address 0x40f00000 |
| tags | 0x4e000000 | 0x4e000000 |
| command line | `bootopt=64S3,32N2,64N2  pmos_rootfsopts=defaults` (48) | `bootopt=64S3,32N2,64N2` (22) |

Same layout. Differences: the second stage's address (android-tools' mkbootimg writes 0 without
a second image; LK loads no second stage at size 0), `pmos_rootfsopts=` on the command line
(boot-deploy adds it from fstab; under LK's limit, ignored by the kernel), the larger glibc
initramfs (busybox static, util-linux, unudhcpd with glibc: all aarch64, run under qemu-user as a
check). The ramdisk has `/etc/unudhcpd.conf` (172.16.45.1/.2) and the deviceinfo with the USB
serial and host MAC.

## Kernel updates from the fork's CI (kernel-fork.yml)

The fork's CI (`kernel.yml` on its nura-ci strand) builds each pushed device branch, publishes the
series and dispatches nura-builds' `kernel-fork.yml`. The same dispatch to arch-builds (user's OK
2026-12-09; the sender's side is the fork CI maintainer's):

The payload, token and what makes the run red: [../ci.md](../ci.md) ("Kernel updates from the
kernel fork"). For hermes the fork's `xiaomi-hermes.conf` names `ARCH_RECIPE=pkgs/devices/linux-xiaomi-hermes`.
The run writes the series into the recipe, commits `linux-xiaomi-hermes <ver>: fork <branch>
<sha12> (kernel-fork)` to main, runs build.yml (aarch64, publish) and checks the release
`aarch64` for the version. By hand: `tools/kernel-fork-pkgbuild.py pkgs/devices/linux-xiaomi-hermes
--bump` and a commit (a push to main builds it).

## Open points

- NTP through the PC's NAT not confirmed yet on the phone (the NAT rules exist).
- `systemd-networkd-wait-online` is enabled (ALARM's default): services ordered after
  network-online.target wait up to 2 minutes at boot when no link is online; sshd doesn't.
- boot.img's second-stage address is 0 (android-tools' mkbootimg) where the stock image has
  0x40f00000; harmless with size 0, but the first thing to look at if LK refuses the image.
- No `-headers` package (out-of-tree modules would need LLVM=1 and the tree).
- The charger: mainline charges slowly (see the bring-up notes); keep the battery in mind for long
  tests.
- `deviceinfo_flash_kernel_on_update` stays off: kernel updates need the manual dd above.
- armv7h phones (S5 mini, S III Neo): the same scheme; the boot set builds for armv7h once that
  architecture is in CI.
