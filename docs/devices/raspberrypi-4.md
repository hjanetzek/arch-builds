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
- `config.txt`: I2C, I2S, SPI, `i2s-mmap` and `dtoverlay=hifiberry-dacplusadcpro` (the V4 kit's
  sound card, ALSA card `sndrpihifiberry`; from nura-builds' device-zynthian-rpi4 and zynthian-sys'
  V4 settings). Panel and encoders: not yet.
- `jack2`, `a2jmidid`, `python-cffi`, `alsa-utils`, `i2c-tools`, `linux-rpi-headers`.
- Ethernet (systemd-networkd, `10-box-wired.network`, matched by the driver `bcmgenet`): DHCP when a
  router answers, always `172.16.46.1/24` (the box cable's master address; the slave is `.2`) and
  IPv4 link-local. mDNS: `pi4-box.local`.
- The user `jeff` (the box units run as jeff), in `audio` and `i2c`; ALARM's `alarm` removed; root
  locked; SSH by key only, passwordless sudo (a tinkering device on the LAN, as the Pi 2 bench); the
  console password in `out/images/raspberrypi-4/user-password.txt`. The root partition grows to the
  card at the first boot.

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
