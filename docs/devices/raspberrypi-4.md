# Raspberry Pi 4 (zynthian V4 kit): the nura box master

An Arch Linux ARM (aarch64) SD card image for a Raspberry Pi 4 with the zynthian V4 kit, in the
role the ODROID N2 has in the nura box: the NetJACK2 master with the audio (here the kit's
HifiBerry DAC+ ADC Pro), its slaves (the Lenovo Duet with zynthian or MDT) on an Ethernet cable.
The box services and their docs are nura-builds' (`tools/odroid-n2/box`, `docs/odroid-n2-netjack2.md`).
Later the Pi is to netboot from the Duet (no SD card); this SD image is the development step.
The kernel is ALARM's `linux-rpi` (not RT; the RT kernel: [rpi4.md](rpi4.md)).

## What's in the image

Built by `tools/image-rpi.sh raspberrypi-4` (settings: `tools/image-rpi/raspberrypi-4.conf`, the
device part of the root filesystem: `tools/image-rpi/raspberrypi-4-rootfs.sh`):

- ALARM's `ArchLinuxARM-rpi-aarch64-latest.tar.gz`. That tarball boots the generic `linux-aarch64`
  through U-Boot (`uboot-raspberrypi`, `boot.scr`); both are removed (`REMOVE_PACKAGES`), and
  `linux-rpi` with the Foundation's bootloader (`raspberrypi-bootloader`) boot directly, as on the
  armv7h image.
- `config.txt`: I2C, I2S, SPI, `i2s-mmap`, `dtoverlay=hifiberry-dacplusadcpro` (the V4 kit's
  sound card as zynthian-sys sets it, ALSA card `sndrpihifiberry`; nura-builds' docs/zynthian-rpi.md
  says the user's board is a DAC+ ADC non-Pro: capture still to check) and the panel's overlays.
- `jack2`, `a2jmidid`, `python-cffi`, `alsa-utils`, `i2c-tools`, `linux-rpi-headers`, `dtc`.
- zynthian with the V4 kit (2026-12-29): arch-builds' repository (also in the image's pacman.conf),
  `zynthian-hw` (zyncoder-hw: the kits' libzyncore builds; udev rules and groups for GPIO, I2C, SPI;
  zynthian-kit), `zynthian-desktop`, `zynthian-ui`, `zynthian-sys-config`, `zynthian-data`, and
  `zynthian-kit --user jeff V4` at build time (the kit's hardware settings in jeff's
  `~/.config/zynthian/zynthian_envars.sh`, the groups). The ZynScreen: zynthian-sys'
  `piscreen2r-notouch` (fbtft; rotate=270) and `piscreen2r-backlight` (overlays compiled from
  nura-builds' device-zynthian-rpi4 sources), the `ads7846` touch, `fbcon=map:22
  vt.global_cursor_default=0` (no console or cursor on the panel), udev rules for the backlight
  (powered down at boot) and the touch (libinput calibration: both axes flipped). zynthian isn't
  started at boot: `QT_QPA_PLATFORM=linuxfb:fb=/dev/fb0 zynthian-desktop --ui qt` as jeff.
  Checked on the kit by the user: panel, touch, encoders and switches right.
- Ethernet (systemd-networkd, `10-box-wired.network`, matched by the driver `bcmgenet`): DHCP when a
  router answers, always `172.16.46.1/24` (the box cable's master address; the slave is `.2`) and
  IPv4 link-local. mDNS: `pi4-box.local`.
- The user `jeff` (the box units run as jeff), in `audio` and `i2c`; ALARM's `alarm` removed; root
  locked; SSH by key only, passwordless sudo (a tinkering device on the LAN, as the Pi 2 bench); the
  console password in `out/images/raspberrypi-4/user-password.txt`. The root partition grows to the
  card at the first boot.

## device-zynthian-rpi4

`pkgs/devices/device-zynthian-rpi4` (2026-12-30; replaces nura-builds' device-zynthian-rpi4, which
is no longer built): the ZynScreen's overlays compiled into `/boot/overlays/`, the backlight and
touch udev rules, `rpi-bootmode net|sd` (the EEPROM's BOOT_ORDER: 0xf12 network first, 0xf21 SD
first, staged with rpi-eeprom-config --apply, taken at the next reboot; the user's Pi: 0xf21, so it
doesn't wait for the netboot timeout without mdt's netboot server), a polkit rule letting wheel
users power off and reboot without a logind session (zynthian runs as a system service on the
kit; its Admin/Power menu with ZYNTHIAN_POWER_METHOD=logind). The image installs it; config.txt
and cmdline.txt stay the image's.

The kit's UI (1-2): `rpi-kit-zynthian.service` (zynthian, Qt linuxfb, ZYNTHIAN_POWER_METHOD=logind)
or `rpi-kit-mdt.service` (MicroDexed-touch with rebase-mdt's kit support, mdt >= testing-ports
ee05ead3: `--display fb --touch /dev/input/zynscreen-touch:flip-x:flip-y --input zynthian
--audio-driver jack`, restarted with nura-jackd (PartOf); MIDI through ALSA, not --jack-midi-connect auto: a2j would double the notes; MDT_KIT_OPTS in /etc/default/rpi-kit-mdt). Both are JACK clients of the
running jackd (the box master's nura-jackd) as jeff and conflict: one owns the panel, encoders and
touch. `rpi-kit-ui zynthian|mdt` switches, now and at boot; without an argument it shows the state.

## The box master on it

```sh
# on the Pi: the box files from nura-builds (tools/odroid-n2/box) to ~/nura-box/box, jack.py /
# _jack.py (JACK-Client) to /usr/lib/nura-box, then:
printf '%s\n' NURA_BOX_PLAYBACK=hw:sndrpihifiberry NURA_BOX_CAPTURE=hw:sndrpihifiberry \
	NURA_BOX_OUTCH=2 NURA_BOX_INCH=2 NURA_BOX_PERIOD=64 | sudo tee /etc/default/nura-box
cd ~/nura-box/box && sh install.sh && sudo systemctl start nura-jackd
```

First run (2026-12-29): jackd on the HifiBerry at 48 kHz, 64 frames x 2, the netmanager listening;
no xrun in a minute without a slave. With a slave: to test (the Duet on the cable).

Note: the N2's box profile has `172.16.46.1` too; with both on the same LAN the address clashes.
Only one box master on a network at a time.
