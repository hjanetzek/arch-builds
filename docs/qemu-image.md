# The zynthian QEMU image (Arch Linux, amd64)

A ready disk for trying zynthian's Qt UI in QEMU on a desktop: Arch Linux x86_64 with the
arch-builds packages, the kiosk of the [test VMs](test-vm.md) (greetd → cage → zynthian
full-screen), PipeWire with pipewire-jack, zynthian-webconf. For people outside this machine:
uniwidgets' `tools/vm/qt_vm.sh` and zynthian-ui's `tools/run_qemu.sh` download it. The Arch
counterpart of nura-builds' `zynthian-qemu-amd64.qcow2` (Nura, postmarketOS:
nura-builds `docs/zynthian-qemu.md`).

## Files

Release [`zynthian-latest`](https://github.com/hjanetzek/arch-builds/releases/tag/zynthian-latest):

| File | |
|---|---|
| `zynthian-arch-amd64.qcow2` | the disk: qcow2 with zstd-compressed clusters (QEMU 5.1 or newer), virtual size 8 GB; boots in place, no unpacking |
| `zynthian-arch-amd64.qcow2.sha256` | `sha256sum -c` line of it |
| `zynthian-arch-amd64.packages.txt` | the installed packages and versions (`pacman -Q`) |

URL: `https://github.com/hjanetzek/arch-builds/releases/download/zynthian-latest/zynthian-arch-amd64.qcow2`
(and the others with their names). Each build replaces the files in place
(`tools/ci-publish-image.sh`, as nura-builds' `scripts/publish.sh`): uploaded under a temporary
name (`uploading-<run>-<file>`), then the old file deleted and the new one renamed: the file is
missing for about a second only (a download running then breaks). Between the qcow2's rename and
the `.sha256`'s (a few seconds) the checksum is the previous image's. The release and its notes
stay.

## When it is built

[`.github/workflows/zynthian-image.yml`](../.github/workflows/zynthian-image.yml) on
ubuntu-24.04, from the published arch-builds repository and Arch's mirrors at that moment:

- weekly, Sundays 04:41 UTC (GitHub may start scheduled runs late);
- after each successful `zynthian-release.yml` run (a zynthian-ui release), when the repository's
  `zynthian-ui` or `uniwidgets` differs from the image's `packages.txt` (a release that built
  nothing, the recipe being past its commit, builds no image);
- by hand: `gh workflow run zynthian-image.yml` (`-f publish=false`: build and test only).

One run at a time (group `zynthian-image`, never cancelled). A run: the build (below), a boot test
with KVM (`tools/image-qemu/boot-test.sh`; its log, the kiosk's journal, the serial console and a
screenshot are the run's artifact `boot-test`), then the publication. A failed build or boot test
publishes nothing: the release keeps the previous image. Over 2 GiB (GitHub's limit per release
file) the build fails.

## How it is built

`tools/image-qemu.sh [--out DIR]` (default `out/images/zynthian-qemu/`), the same locally and in
CI; no VM, no loop devices. One privileged archlinux container (pacstrap and arch-chroot need
mounts) runs `tools/image-qemu/build.sh`:

1. **pacstrap** of `base linux mkinitcpio e2fsprogs dosfstools openssh sudo nano less
   bash-completion rsync` and the kiosk, the package **`zynthian-kiosk`** (`kiosk_packages` in
   `tools/zynthian-kiosk.sh`; it depends on greetd, cage, XWayland, grim, wlr-randr, qt6-wayland,
   Mesa, PipeWire with pipewire-alsa, pipewire-jack and WirePlumber, rtkit, realtime-privileges,
   zynthian-desktop, zynthian-webconf, uniwidgets, drivenbymoss, ...; see "The kiosk package"), with the container's pacman configuration minus docker's `NoExtract`
   (man pages, locales are in) plus `[arch-builds]` before `[core]`. No linux-firmware (a VM).
   Downloads cached in `cache/pkg/image-qemu/`.
2. **`tools/image-qemu/setup.sh` in arch-chroot** (no running systemd: units enabled offline):
   locale `en_US.UTF-8`, UTC, hostname `arch-zynthian`, `[arch-builds]` in the image's
   `/etc/pacman.conf`; the user `user` (wheel) and the kiosk's per-machine part (`kiosk_setup` of
   `tools/zynthian-kiosk.sh`, shared with the test VMs: `zynthian-kiosk-setup user` (autologin
   user, groups, linger, webconf, greetd enabled), the password, no sudo lecture, the ALSA
   sequencer timer); sudo for wheel with the password, root locked;
   sshd, systemd-networkd (DHCP on `en*`), resolved, timesyncd; `pacman-init.service`;
   systemd-repart's root growth; fstab; the initramfs without `autodetect` (only the `default`
   preset); systemd-boot.
3. **First-boot state removed**: `/etc/machine-id` empty (systemd makes one at the first boot),
   no SSH host keys (`sshdgenkeys.service` makes them), no pacman keyring (`pacman-init.service`:
   `pacman-key --init`, `--populate archlinux arch-builds`; arch-builds' key is in
   `/usr/share/pacman/keyrings/arch-builds*`), no sync databases, caches, journal.
4. **The disk** from files: an ESP (FAT32, 512 MiB, mounted at `/boot`: systemd-boot as
   `EFI/BOOT/BOOTX64.EFI` and `EFI/systemd/`, the kernel and initramfs; `mtools`) and the root
   (ext4, `mkfs.ext4 -d`, GPT type "root x86-64") in a GPT of 8 GiB (`sfdisk`), converted with
   `qemu-img convert -c -O qcow2 -o compression_type=zstd`; `packages.txt`, `.sha256`.

The kiosk is the test VM's (the same package), so both behave alike; what only the test VMs have stays in
`tools/vm-zynthian-setup.sh` (passwordless sudo, SSH keys only, firewall units masked, the
websocket on all addresses, the test dependencies).

## The kiosk package

`zynthian-kiosk` (`pkgs/zynthian/zynthian-kiosk`, arch `any`, in both repositories) is the kiosk,
the Arch counterpart of Nura's postmarketos-ui-zynthian, so `pacman -Syu` brings kiosk fixes to
the image, the test VMs and any other Arch machine running it:

| File | What |
|---|---|
| `/usr/lib/zynthian-kiosk/zynthian-cage` | greetd's session: cage's environment (software cursor under QEMU, then `/etc/default/zynthian-cage`), `cage -d -s` with the next one; logs to the journal (`zynthian-kiosk`) |
| `/usr/lib/zynthian-kiosk/zynthian-kiosk` | in cage: waits for a zynthian still ending (restart race), zynthian's first run, the audio wait, the output mode (SMBIOS SKU under QEMU), `/etc/default/zynthian` (`ZYNTHIAN_UI_WS_BIND`, ...), then `zynthian-desktop` (engine rescan, restart loop) |
| `/usr/lib/zynthian-kiosk/greetd-config` | makes `/run/zynthian-kiosk/greetd.toml` before each greetd start from `/etc/default/zynthian-kiosk` |
| `/usr/lib/systemd/system/greetd.service.d/60-zynthian-kiosk.conf` | greetd with `--config /run/zynthian-kiosk/greetd.toml`; removes greetd's run file before each start (a restart logs in again); real-time limits (as Nura's tinydm drop-in) |
| `/usr/lib/systemd/system/tinydm.service` | an alias of greetd.service (zynthian-ui's `sync_ui.sh -r`) |
| `/usr/lib/systemd/user/zynthian-firstrun.service` + webconf drop-in | the user's zynthian directories before zynthian-webconf starts (as Nura's) |
| `/usr/bin/zynthian-kiosk-setup [USER]` | once per machine, as root: `KIOSK_USER`, groups `realtime audio video input`, lingering, webconf enabled for all users, greetd enabled, graphical target |
| `/etc/default/zynthian` (backup) | the session's settings |
| `/etc/default/zynthian-kiosk` (backup) | `KIOSK_USER=user`: who greetd logs in by itself |
| `/usr/share/zynthian-kiosk/zynthian-cage.example` | template for `/etc/default/zynthian-cage` (not shipped in `/etc`: tools such as zynthian-ui's `qemu_setup.sh` write it) |

greetd's configuration: greetd has no drop-in directory and `/etc/greetd/config.toml` belongs to
the greetd package, so the kiosk doesn't edit it: its service drop-in points greetd at a file
made at each start. The autologin user is a setting (`KIOSK_USER`), not baked into the package;
not an existing user: greetd shows agreety only. Removing the package gives greetd its own
configuration back. Per-machine policy is not in the package: passwords, sudo, SSH, the firewall,
the ALSA sequencer timer (VMs), the test VM's settings.

**Existing installs** made by the script before the package (the image before 2026-12-17, test
VM bases up to arch-zynthian-20261217-2 and overlays of them), once, as root:

```sh
pacman -Syu zynthian-kiosk     # takes over (below)
systemctl restart greetd       # the packaged session (or reboot)
```

The package's `.install` removes what `tools/zynthian-kiosk.sh` wrote (only files carrying its
marker `arch-builds tools/zynthian-kiosk.sh`): `/usr/local/bin/zynthian-cage` and
`zynthian-kiosk` (stale copies, first in PATH), the drop-in
`/etc/systemd/system/greetd.service.d/50-zynthian-kiosk.conf`, the `/etc/systemd/system/tinydm.service`
symlink, and sets `/etc/greetd/config.toml` back to greetd's default (unused while the package is
installed). The existing `/etc/default/zynthian` is kept (no file conflict: pacman puts the
package's beside it as `/etc/default/zynthian.pacnew`); `KIOSK_USER` defaults to `user`, which is
the old kiosk's user, so `zynthian-kiosk-setup` isn't needed (it was done by the script).

## Logging in

- User **`user`**, password **`raspberry`** (as Nura's images). sudo asks for the password (wheel;
  no lecture: `/etc/sudoers.d/05-no-lecture`). root is locked.
- SSH: password login allowed, no keys in the image (`ssh-copy-id` your own). Host keys are made
  at the first boot. `PerSourcePenalties no` (under QEMU's user network every connection comes from
  10.0.2.2: a tool polling the port would lock the host out).
- Consoles: serial `ttyS0` (115200) and `tty1` (where the kiosk runs; `-serial mon:stdio` gives
  a login prompt in the terminal).
- Change the password (`passwd`) before you put the VM on a network others reach.

## Services and ports

| Port | Service | From the host |
|---|---|---|
| 22 | sshd | forward it (`hostfwd=tcp:127.0.0.1:2222-:22`) |
| 8080 | zynthian-webconf (user service, from boot), login `user`/`raspberry` | forward it (`hostfwd=tcp:127.0.0.1:8080-:8080`) |
| 8370 | zynthian-ui's websocket | listens on 127.0.0.1 in the guest (zynthian's default): from the host through webconf's bridge `ws://localhost:8080/zynws`; or `ZYNTHIAN_UI_WS_BIND=0.0.0.0` in `/etc/default/zynthian`, `sudo systemctl restart greetd`, and forward 8370 |

No firewall: Arch enables none, and the image leaves it so (no nftables rules, nothing masked).
QEMU's user network only lets in what you forward, bound to the host's 127.0.0.1 in the examples.

## What's in it

- Arch Linux (the state of the build day), the `linux` kernel, systemd-boot (UEFI only).
- The session: greetd logs `user` in by itself into cage, which runs zynthian-desktop (zynthian-ui's
  launcher) with the Qt UI full-screen; `sudo systemctl restart greetd` restarts the session
  (`tinydm` is an alias for zynthian-ui's `sync_ui.sh -r`). Settings in `/etc/default/zynthian`
  (`ZYNTHIAN_UI=qt|tk`, `ZYNTHIAN_OUTPUT_SCALE`, `ZYNTHIAN_OUTPUT_MODE`, `ZYNTHIAN_UI_WS_BIND`),
  read at each session start. Log: `journalctl -t zynthian-kiosk`. Details: [test-vm.md](test-vm.md),
  "The zynthian variant".
- Audio: PipeWire with pipewire-jack and WirePlumber (user services, lingering), rtkit; `user` in
  `realtime` and `audio`, greetd with Nura's real-time limits.
- The plugins and engines of Nura's kiosk (postmarketos-ui-zynthian's dependencies, in arch-builds'
  names): zynthian-desktop (zynthian-ui, uniwidgets, zynthian-jalv, the engines and LV2 plugins of
  the factory snapshots, zynthian's default engines), zynthian-lv2-plugins (the LV2 plugins
  zynthian enables by default), nura's engines (eDrumSynth, FM1Player, mdt-va-lv2), anton-ctrl,
  drivenbymoss, zynthian-webconf, zynthian-sys-config, zynthian-help, jq. Not packaged here:
  gigtools, jack_capture. No noto-fonts (size; zynthian-ui brings its fonts, DejaVu is in).
- The engine list: at the first start zynthian-desktop (1-7 and newer) rescans the engines
  (`zynthian_lv2.py engines`), which enables zynthian-sys-config's defaults (about 300 engines,
  40 synths: KR-106, eDrumSynth, FM1Player, Dexed, ...); zynthian's own first scan would leave
  every LV2 engine off.
- Not in it (size): zynthian's factory content packs (about 2.1 GB: the SFZ chains of the factory
  snapshots 001, 009, 010, 012, 014 stay silent without them; `sudo zynthian-factory-content`
  downloads them, [desktop.md](desktop.md)), the optional plugin sets, zynthian-ui's test
  dependencies. No man pages, docs or translations other than English (`NoExtract` in
  `/etc/pacman.conf`: remove those lines and reinstall a package to get its files).
- Updates: `sudo pacman -Syu` (Arch and the arch-builds repository; the keyring is made at the
  first boot; checked on the first published image: sync, signed downloads from both).
- A larger disk: `qemu-img resize zynthian-arch-amd64.qcow2 +12G` before a boot; systemd-repart
  grows the root partition and its file system at the boot.

## Host requirements

- QEMU 5.1 or newer (zstd qcow2), KVM (`/dev/kvm` writable) for a usable speed.
- UEFI firmware (OVMF): Arch `edk2-ovmf` (`/usr/share/edk2/x64/OVMF.4m.fd`), Debian/Ubuntu `ovmf`
  (`/usr/share/ovmf/OVMF.fd`).
- Display: `virtio-vga-gl` with `-display gtk,gl=on` (virgl: the guest's Mesa renders on the host's
  GPU, needs a DRM render node `/dev/dri/renderD*`); without host OpenGL plain `virtio-vga`, the
  guest renders with llvmpipe (slower, works).
- Packages: Arch `qemu-desktop edk2-ovmf` (or `qemu-base qemu-ui-gtk qemu-ui-opengl
  qemu-hw-display-virtio-vga-gl qemu-audio-pipewire edk2-ovmf`); Debian/Ubuntu
  `qemu-system-x86 qemu-system-gui qemu-system-modules-opengl qemu-utils ovmf` (Ubuntu 24.04:
  QEMU 8.2).

## Running it

```sh
curl -LO https://github.com/hjanetzek/arch-builds/releases/download/zynthian-latest/zynthian-arch-amd64.qcow2
curl -LO https://github.com/hjanetzek/arch-builds/releases/download/zynthian-latest/zynthian-arch-amd64.qcow2.sha256
sha256sum -c zynthian-arch-amd64.qcow2.sha256
# keep the download pristine: run an overlay of it
qemu-img create -f qcow2 -b zynthian-arch-amd64.qcow2 -F qcow2 vm.qcow2

OVMF=/usr/share/edk2/x64/OVMF.4m.fd    # Debian/Ubuntu: /usr/share/ovmf/OVMF.fd
qemu-system-x86_64 -nodefaults -machine q35 -enable-kvm -cpu host -smp 4 -m 4G \
  -drive if=pflash,format=raw,readonly=on,file=$OVMF \
  -drive file=vm.qcow2,format=qcow2,if=none,id=disk,discard=unmap \
  -device virtio-blk-pci,drive=disk,bootindex=0 \
  -device virtio-tablet-pci -device virtio-keyboard-pci \
  -netdev user,id=net,hostfwd=tcp:127.0.0.1:2222-:22,hostfwd=tcp:127.0.0.1:8080-:8080 \
  -device virtio-net-pci,netdev=net,romfile= \
  -smbios type=1,sku=nura-screen=1280x800 \
  -device virtio-vga-gl,xres=1280,yres=800 -display gtk,gl=on,show-cursor=on \
  -audiodev pipewire,id=snd -device virtio-sound-pci,audiodev=snd \
  -serial mon:stdio
```

- No host OpenGL: `-device virtio-vga,xres=1280,yres=800 -display gtk,show-cursor=on`.
- Headless: `-display egl-headless` with virtio-vga-gl (Arch: `qemu-ui-egl-headless`), or
  `-display none` with plain virtio-vga.
- QEMU older than 8.2 (Debian 12: 7.2) or no PipeWire: `-audiodev pa,id=snd -device intel-hda
  -device hda-duplex,audiodev=snd`.
- The screen size: QEMU's GTK window first reports the firmware's 640x480 as the preferred mode,
  so the session sets the mode itself (`wlr-randr --custom-mode` in cage, as Nura's kiosk):
  `ZYNTHIAN_OUTPUT_MODE` in `/etc/default/zynthian` if set, else under QEMU (DMI vendor `QEMU`)
  the SMBIOS SKU `nura-screen=WxH` or `zynthian-screen=WxH`
  (`-smbios type=1,sku=nura-screen=1280x800`: zynthian-ui's `run_qemu.sh -R WxH` passes it), else
  1280x800. On real hardware: its preferred mode. Output scale 1 (`ZYNTHIAN_OUTPUT_SCALE`).
  Changed settings: `sudo systemctl restart greetd`.
- The cursor: under QEMU (DMI vendor `QEMU`) cage draws a software cursor
  (`WLR_NO_HARDWARE_CURSORS=1`, set in `/usr/lib/zynthian-kiosk/zynthian-cage` before cage starts): with
  virtio-gpu's hardware cursor plane the pointer showed upside down or not at all in QEMU's GTK
  window (`gl=on`) on some hosts.
- cage's environment: `/etc/default/zynthian` is read inside cage, too late for cage itself;
  `/etc/default/zynthian-cage` (absent by default, template
  `/usr/share/zynthian-kiosk/zynthian-cage.example`; shell `VAR=value` lines, all exported) is
  sourced by `zynthian-cage` after the QEMU default, so its values win
  (`WLR_NO_HARDWARE_CURSORS=0` brings the hardware cursor back; `WLR_RENDERER=pixman`, ...). A
  file with a syntax error (`sh -n`) is skipped with a message in the journal (`zynthian-kiosk`).
  Tools like zynthian-ui's `run_qemu.sh` can write it; then `sudo systemctl restart greetd`.
- Then `ssh -p 2222 user@localhost`, webconf at `http://localhost:8080`, the UI's websocket
  through `ws://localhost:8080/zynws`.
- Screenshots: QEMU's `screendump` has no surface with virgl; `grim` in the guest works
  (`XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-0 grim shot.png`).

## Testing a build locally

```sh
tools/image-qemu.sh                                     # out/images/zynthian-qemu/
tools/image-qemu/boot-test.sh [-g] out/images/zynthian-qemu/zynthian-arch-amd64.qcow2 DIR
```

`boot-test.sh` boots an overlay (KVM, OVMF, 4 vCPUs, 4G, headless; `-g` virgl through
egl-headless, else plain virtio-vga as in CI; `-S nura-screen=WxH` an SMBIOS SKU; `-s SIZE` a
larger disk) and checks: SSH with the password only, the boot
without failed units, greetd + cage + `zynthian_qt_main.py`, cage's environment
(`WLR_NO_HARDWARE_CURSORS=1`), the websocket on localhost only,
webconf through the forward, PipeWire, sudo asking for the password, no `authorized_keys` and no
`NOPASSWD`, the first-boot state (machine id, host keys, pacman keyring with arch-builds' key), no
firewall, the engine list (KR-106, eDrumSynth, FM1Player enabled), the root's size; then a
screenshot of the size the session must have set (the SKU's, else 1280x800). Results in `DIR/test.log`; the VM is powered off at the end.

## Measured

2026-12-15, the first build ([iterations.md](iterations.md) 21): 1 749 680 128 bytes (1.63 GiB,
608 packages, 3.8 GB root file system); the CI run 5 min (build 2 min, boot test 1.5 min, upload
1.5 min); locally 1 min 54 s with cached packages. Boot to SSH 13-23 s, the UI's websocket up at
22-30 s. The published file: `sha256sum -c` OK, `boot-test.sh` passed.

2026-12-15, with Nura's plugin set (zynthian-lv2-plugins and nura's engines, 675 packages): 1.98 GB;
without noto-fonts 1 927 413 760 bytes (1.80 GiB, about 220 MB below GitHub's limit). If it gets
tighter: qcow2 clusters of 1 MiB (`-o cluster_size=1M`, measured 150 MB less, but a write in a
directly booted image then copies 1 MiB), then the largest plugins of zynthian-lv2-plugins
(vaporizer2 75 MB, dusk-audio 85 MB, surge-xt 62 MB unpacked; that means leaving out the
metapackage and listing the rest).
