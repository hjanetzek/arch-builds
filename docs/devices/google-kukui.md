# Lenovo IdeaPad Duet (google-kukui, krane) on Arch Linux ARM

The Duet (MediaTek MT8183, 4x A73 + 4x A53, 4 GB, 64 GB eMMC, 10.1" 1200x1920 panel mounted
portrait, detachable keyboard) as arch-builds' ARM test device, with the same kernel tree and config
as Nura on it, and zynthian's Qt UI as a kiosk. The research behind it:
[../images-ecosystem.md](../images-ecosystem.md) ("Lenovo IdeaPad Duet").

Status (2026-12-27): steps 1-3 done (kernel, device package, USB stick image), **not booted yet**.
First image (duet-usb-image.yml run 52163115164): linux-google-kukui 7.3.7-2, device-google-kukui
1-1, zynthian-kiosk 1-3, zynthian-ui 2610_git20261222171150-1, 690 packages; 7.0 GiB raw (KERN-A,
KERN-B, root 7067 MiB: a stick of 8 GB or more), 1.38 GB zstd; the kpart 12.9 MB;
`arch-google-kukui-usb.img.zst` sha256 `8a45150928a9cd67875af265c1fcce8840941c38c28fb9464ae42073a670ae2d`.
Step 4 (booting the stick) is the user's; step 5 (the eMMC) became the dual boot below.

The Duet runs Nura from its eMMC (`kick-duet`): GPT with `pmOS_kernel` (p1, ChromeOS kernel,
32 MiB, priority 10), `pmOS_boot` (p2, 512 MiB) and `pmOS_root` (p3). A backup of it is in
`/mnt/ssd860/duet-backup-20261227/` (don't touch). Developer mode and USB boot (`dev_boot_usb`)
are on.

## Packages (pkgs/devices/)

| Package | What |
|---|---|
| `linux-google-kukui` | kernel.org's 7.3.7 + the fork's series `linux-google-kukui-7.3.7` (4b45ba0d67ee: Nura's 7 patches + `nura_mt81_defconfig`), the same commit as nura-builds' `linux-nura-mediatek-mt81` 7.3.7-r100; config = Nura's + `kukui-arch.config` (`USB_STORAGE=y`, `USB_UAS=y`); clang, Rust. Release `7.3.7-<pkgrel>-mt81`. `/usr/lib/modules/<release>/kernel.itb`: the FIT for the kpart (lzma Image + all 27 `mt8183-kukui-*.dtb` (12.8 MB in 7.3.7-2)); DTBs also in `/boot/dtbs/mediatek/` |
| `device-google-kukui` | `kukui-kpart` + its alpm hook + `kukui-kpart-boot-ok.service`, the vboot developer keys, firmware dependencies, NetworkManager with `nura-wired`, the kiosk defaults (rotation, scale), the touch rotation, zram |
| `alsa-ucm-conf-cros` | 0.9 (WeirdTreeThing's ChromeOS UCM; pmOS packages 0.8, Nura's Duet has 0.9): `ucm2/` only, no file in common with Arch's alsa-ucm-conf 1.2.16.1. The Duet's card `mt8183_mt6358_ts3a227_max98357` (Speaker, Mic; krane has no headphone jack) |
| `nura-powerkey` | from nura-builds `aports/base/nura-powerkey` 1-r2: the power key switches the screen (bl_power 4, touch inhibited); logind ignores the key; enabled by its preset |
| `zynthian-kiosk` 1-3 | (pkgs/zynthian) now sources `/usr/lib/zynthian-kiosk/device.d/*.conf` before `/etc/default/zynthian` |

From ALARM: `vboot-utils` (`[alarm]`: `cgpt`, `vbutil_kernel`), `linux-firmware-mediatek` (SCP
`mediatek/mt8183/scp.img`, video), `linux-firmware-atheros` (ath10k QCA6174 SDIO Wi-Fi and the
`qca/` Bluetooth files), `networkmanager`, `zram-generator`, `uboot-tools`/`dtc` (build only).

**Why no initramfs:** ALARM's `linux-aarch64-chromebook` boots kukui with `noinitrd` and
`root=PARTUUID=` too; the kpart then is built once in the package (FIT) and only signed per root,
there's no initramfs generator to run on updates, and the kpart stays ~15 MB (limit 32 MiB). Nura's
initramfs loads usb-storage and UAS as modules; here they're built in (the only config change), the
eMMC driver (`MMC_MTK`) and xhci-mtk are built in already. Without an initramfs there's no USB
debug network and no rescue shell: if the root doesn't mount, the screen shows the kernel panic.

**Why lzma:** Nura's kpart on this Duet is lzma (pmOS' `deviceinfo_depthcharge_compression`), so
depthcharge's lzma path is known to work here; ALARM uses lz4 (larger, faster).

## The kernel partition: kukui-kpart

depthcharge boots a *kpart*: a vboot-signed blob (`vbutil_kernel`, the developer keys: in developer
mode depthcharge accepts them) with the command line and the FIT image inside, from a partition of
type ChromeOS kernel. It picks the kernel partition with the highest priority that has
`successful=1` or `tries>0`, decrements `tries` when it boots one, and puts the partition's GUID
into the command line where it says `%U`.

`kukui-kpart` (device-google-kukui):

- **`kukui-kpart update`** (the alpm hook `90-kukui-kpart.hook`, on every install/upgrade of
  `usr/lib/modules/*/kernel.itb` or of kukui-kpart itself): signs the installed `kernel.itb` with
  the command line `kern_guid=%U root=PARTUUID=<the running root's PARTUUID> rootwait rw noinitrd`
  + `CMDLINE` from `/etc/default/kukui-kpart` (default `console=tty0 loglevel=4`) into
  `/boot/vmlinux.kpart`, then writes it to a kernel partition **of the disk the running root is
  on**:
  - only partitions of the ChromeOS kernel type **labelled `KERN-A` or `KERN-B`**; another
    system's kernel partition on the same disk (Nura's `pmOS_kernel` in the dual boot) is never
    written.
  - both (the stick, the eMMC): the one that didn't boot this time (`kern_guid=` of
    /proc/cmdline), priority 3, tries 1, successful 0; the booted one priority 2, its flags kept.
    depthcharge tries the new kernel once.
  - only one of them: overwritten, priority 3, successful 1 (no fallback).
  - nothing is written when `/` isn't on a block device (container, chroot: the image build), the
    root's disk has no KERN-A/KERN-B, the kpart doesn't fit, or `KPART_UPDATE=no`.
    The partition is read back and compared after `dd ... conv=fsync`.
- **`kukui-kpart-boot-ok.service`** (enabled by the preset; after multi-user.target, only with
  `kern_guid` on the command line) runs **`kukui-kpart mark-good`**: the booted partition (if it
  is KERN-A/KERN-B) gets successful=1 and priority 3, the other good one 2. A partition with priority but tries 0 and successful 0 (a failed try) gets
  priority 0 and a warning in the journal (`journalctl -u kukui-kpart-boot-ok`).
- **`kukui-kpart status [--disk DISK]`**: root, PARTUUID, booted partition, each kernel
  partition's flags (others than KERN-A/KERN-B marked "not written by kukui-kpart"), and the
  default system (`default: arch (KERN-x)` or `default: nura (pmOS_kernel)`).
- **`kukui-kpart boot arch|nura [--disk DISK]`**: the dual boot's default (below).
- **`kukui-kpart build OUT --root-partuuid UUID`**: only the signed kpart (the image build; a
  manual `dd`).

So a kernel that doesn't come up costs one failed boot: the next power-on boots the old one
(depthcharge skips the partition with tries 0, successful 0). Upgrading twice without a reboot
overwrites the same inactive partition again.

Never touched: other disks (with root on the stick, the eMMC is never written; `boot` and
`status` take `--disk`), partitions that aren't KERN-A/KERN-B (`boot` changes only pmOS_kernel's
priority).

## The USB stick image

```sh
tools/image-chromebook.sh google-kukui            # packages from the releases (aarch64)
tools/image-chromebook.sh google-kukui --local    # out/aarch64/ first
```

CI: `.github/workflows/duet-usb-image.yml` (by hand: `gh workflow run duet-usb-image.yml`), on an
arm64 runner, published to the release
[`duet-usb-latest`](https://github.com/hjanetzek/arch-builds/releases/tag/duet-usb-latest):
`arch-google-kukui-usb.img.zst` (in parts `.00`, `.01`, ... if above GitHub's 2 GiB limit),
`arch-google-kukui-usb.packages.txt`, `vmlinux.kpart`, `SHA256SUMS`.

Steps ([tools/image-chromebook/](../../tools/image-chromebook/)): ALARM's aarch64 tarball in a
container, `[arch-builds]` (the CI key trusted), ALARM's linux-aarch64/linux-firmware/mkinitcpio
removed, `pacman -S device-google-kukui zynthian-kiosk openssh sudo nano less avahi`, fstab with
`PARTUUID=<a fresh UUID>` + `x-systemd.growfs`, `/etc/repart.d/50-root.conf` (the root partition
grows to the stick at the first boot), the user, `zynthian-kiosk-setup jeff`, services, then
`kukui-kpart build /boot/vmlinux.kpart --root-partuuid <it>`. Assembly in a container of that root
filesystem (its sfdisk, cgpt, vbutil_kernel, mkfs.ext4): GPT, p1 KERN-A and p2 KERN-B (32 MiB
each, from 4 MiB; the same kpart in both; A priority 2, B priority 1, both successful), p3
`arch_root` (type root-arm64, the PARTUUID, ext4 written into the partition with `mkfs.ext4 -d -E
offset=`); the kpart verified (`vbutil_kernel --verify`, root= in its command line) and read back.

In the image: hostname `duet-arch`; user **`jeff`** (wheel, audio, video, input, realtime), password
**`raspberry`** (zynthian's convention: console, sudo, zynthian's webconf login); SSH **keys only**
(`/etc/ssh/sshd_config.d/20-arch-builds-keys-only.conf`): CI puts in the repository owner's GitHub
keys (`https://github.com/hjanetzek.keys`, the same ed25519/RSA keys as `~/.ssh/*.pub`), a local
run the local `~/.ssh/id_ed25519.pub`/`id_rsa.pub`. The image is public: change the password
(`passwd`). Root locked, ALARM's `alarm` removed. Services: sshd, NetworkManager (systemd-networkd
and its wait-online off), systemd-resolved, timesyncd, avahi-daemon, greetd (the kiosk),
nura-powerkey, kukui-kpart-boot-ok. No machine-id, SSH host keys or pacman keyring in the image: made at the first boot
(`pacman-init.service`: `pacman-key --init`, `--populate archlinuxarm arch-builds`, the arch-builds
key from `/usr/share/pacman/keyrings/`, as the QEMU image).

## Testing (step 4, the user's)

```sh
# on the PC: the stick is /dev/sdX (check with lsblk: its size and model; everything on it is lost)
curl -LO https://github.com/hjanetzek/arch-builds/releases/download/duet-usb-latest/arch-google-kukui-usb.img.zst
curl -LO https://github.com/hjanetzek/arch-builds/releases/download/duet-usb-latest/SHA256SUMS
sha256sum -c --ignore-missing SHA256SUMS
zstd -dc arch-google-kukui-usb.img.zst | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
```

Then the stick into the Duet (USB-C: a hub or adapter, with the Ethernet adapter on the same hub
for SSH), power on, **Ctrl+U** at the developer-mode screen.

Expected: depthcharge loads KERN-A (priority 2) → the kernel's messages on the panel
(`console=tty0`, loglevel 4: few) → no initramfs, root `PARTUUID=<stick>` mounted by the kernel
(`rootwait`: it waits for the stick) → "Welcome to Arch Linux ARM" → systemd-repart grows the root
partition, systemd-growfs the file system (first boot) → greetd logs `jeff` into cage → zynthian's
Qt UI, landscape (`ZYNTHIAN_OUTPUT_TRANSFORM=90`, scale 1.5). Network: `nura-wired` on a r8152
adapter (DHCP from the LAN or 172.16.46.2/24 on the N2's cable, link-local); mDNS `duet-arch.local`.

First checks:

```sh
ssh jeff@duet-arch.fritz.box            # or the address from the router; keys only
uname -r                                # 7.3.7-1-mt81
cat /proc/cmdline                       # cros_secure kern_guid=<KERN-A's GUID> root=PARTUUID=... noinitrd ...
systemctl --failed; systemctl is-system-running
sudo kukui-kpart status                 # KERN-A booted, both successful
findmnt /; lsblk                        # root on sdX3, grown to the stick; mmcblk0 untouched
journalctl -b -u kukui-kpart-boot-ok -u systemd-repart -u systemd-growfs-root
aplay -l; alsaucm -c hw:0 list _verbs   # the card, UCM HiFi (Speaker, Mic)
wpctl status; pw-jack jack_lsp          # PipeWire, the JACK ports zynthian uses
dmesg | grep -iE 'scp|ath10k|panfrost|firmware'   # SCP up, Wi-Fi firmware, GPU
nmcli device; nmcli connection          # nura-wired on the adapter
```

The kernel update path, once the stick boots: `sudo pacman -Syu` with a newer linux-google-kukui
(or `sudo kukui-kpart update` to rewrite the same kernel) writes KERN-B (priority 2, tries 1);
reboot with Ctrl+U → KERN-B (priority 3, tries 1); `kukui-kpart status` shows it successful after the boot. If it
doesn't come up, the next Ctrl+U boots KERN-A again.

If nothing boots: Ctrl+U beeps/does nothing = depthcharge found no bootable kernel on the stick
(check `cgpt show /dev/sdX` on the PC). A kernel panic "VFS: Unable to mount root fs" = the stick
wasn't found (another USB port or adapter; the image's PARTUUID vs `cgpt show`).

## Known gaps

- **Not booted yet.** Everything above is built and checked in containers only.
- **Sound:** UCM from alsa-ucm-conf-cros 0.9 as on Nura; the kiosk uses PipeWire (with its JACK),
  not Nura's jack2 zynthian mode (`nura-zynthian.target`, `nura-jackd-alsa` on `hw:0` with UCM
  device Speaker, period 256). Since zynthian-kiosk 1-4 the kiosk takes either JACK: pipewire-jack
  (the image's, installed by name) or jack2 with a running jackd (the two conflict: switching means
  `pacman -S jack2`, which replaces pipewire-jack). The NetJACK2 box modes (nura-box*,
  nura-jackd-net@, the Raspberry Pi 4 or the N2 as master: nura-builds docs/odroid-n2-netjack2.md)
  aren't ported yet. Internal mic levels / headset mic are
  incomplete upstream (krane has no headphone jack: Speaker and Mic only).
- **Rotation:** cage gets `--transform 90` from the kiosk (wlr-randr) and the touch a libinput
  calibration matrix (udev). Nura's niri session rotates by the panel orientation instead; if the
  picture comes out upside down, set `ZYNTHIAN_OUTPUT_TRANSFORM=270` in `/etc/default/zynthian` and
  the matrix `0 1 0 -1 0 1` in a copy of the udev rule in `/etc/udev/rules.d/`. The console
  (fbcon) follows the panel orientation by itself.
- **krane's USB bandwidth:** hexdump0815's notes list problems "especially with USB audio" on
  krane; same mainline base as Nura, so expect what Nura shows. The stick, the Ethernet adapter and
  an audio interface share the one USB-C port (a hub).
- **Keyboard:** the Duet keyboard (hammer) works as a plain keyboard; Nura's keyd top-row mapping
  (postmarketos-cros-common/keyd) isn't ported.
- Not ported either: Nura's plymouth splash, `zrythm-quirks-google-kukui` (CPU tuning for the Zrythm
  session), postmarketos' machine-info.
- No `-headers` package (out-of-tree modules).
- The fork's CI (nura-ci `google-kukui.conf`: `ARCH_RECIPE=pkgs/devices/linux-google-kukui`, pushed
  2026-12-27) dispatches kernel-fork.yml here on the next push of the branch.

## Dual boot on the eMMC: Nura + Arch, shared /home

Since 2026-12-27 the eMMC holds both (set up from the stick's Arch; Nura's partitions p1-p3 kept
with their PARTUUIDs and filesystem UUIDs, Nura's root shrunk; backup of the old state:
`/mnt/ssd860/duet-backup-20261227/`):

| # | Label | Type | Size | What |
|---|---|---|---|---|
| 1 | `pmOS_kernel` | ChromeOS kernel | 32 MiB | Nura's kpart (pmOS' boot-deploy writes it) |
| 2 | `pmOS_boot` | EFI | 512 MiB | Nura's /boot |
| 3 | `pmOS_root` | basic data | 20 GiB | Nura's root (ext4; 12 GB used after dropping the apk cache, the abuild dirs and /home) |
| 4 | `KERN-A` | ChromeOS kernel | 32 MiB | Arch's kpart (kukui-kpart) |
| 5 | `KERN-B` | ChromeOS kernel | 32 MiB | Arch's kpart (kukui-kpart) |
| 6 | `arch_root` | Linux root (arm64) | 14 GiB | Arch's root (ext4), a copy of the stick's; no repart/growfs |
| 7 | `home` | Linux filesystem | the rest (~23.6 GiB) | /home of both (ext4, fstab by PARTUUID, `nofail`) |

jeff has uid/gid 10000 on both (Nura's; the stick's Arch keeps 1000). Arch's versions of files
that both homes had (zynthian config, authorized_keys, ...) are in `~/.arch-home-conflicts/`;
Nura's were kept (authorized_keys: the union).

The first eMMC boot: KERN-A priority 3 and KERN-B 2, both tries 1 (the same kernel), pmOS_kernel 1:
if neither Arch kernel comes up, depthcharge ends at Nura.

**Which one boots** (Ctrl+D or the default boot): depthcharge takes the highest priority.
Arch's kernels: 3 (newest good) and 2 (fallback), kept so by kukui-kpart update/mark-good. Nura's
`pmOS_kernel`: **1** when Arch is the default (the last fallback, if both Arch kernels fail),
**4** when Nura is.

- From Arch: `sudo kukui-kpart boot nura` / `sudo kukui-kpart boot arch`, `sudo kukui-kpart status`
  (shows `default: ...`).
- From Nura: `sudo boot-arch` / `sudo boot-nura` (`/usr/local/bin/`, shell scripts with Nura's
  cgpt; same priorities).
- Nura's kernel updates don't change priorities: pmOS' boot-deploy `dd`s the new kpart to the
  partition it booted from (`kern_guid=`), nothing else. Don't run `depthchargectl write` on
  Nura: depthcharge-tools picks a kernel partition by itself and might take KERN-A/KERN-B.
- Nura's apk keeps a download cache in /var/cache/apk (12 GB before the dual boot): `apk cache
  clean` now and then, the root has ~7 GiB free.
- After restoring Nura's old priority by hand (`cgpt add -i 1 -P 10`) Nura is the default again.

The stick stays the way back (Ctrl+U, its own KERN-A/B); the backup restores the old eMMC
(`zstd -dc mmcblk0.img.zst | dd of=/dev/mmcblk0`, from the stick).
