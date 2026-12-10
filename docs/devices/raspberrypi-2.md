# Raspberry Pi 2: the SDIO bench host

An Arch Linux ARM (armv7h) SD card image for a Raspberry Pi 2 used as the **host** in SDIO driver
work: a Pico 2 (RP2350) acts as an SDIO *card* through PIO, the Pi's second SD controller (the
Arasan `&mmc`, driver `bcm2835-mmc`) drives it on GPIO 22-27 through the `sdio` overlay, and the
stock Linux MMC stack enumerates it; later an out-of-tree SDIO function driver is built on the Pi
against `linux-rpi-headers`. The user is the pico-sd-expander session (cynthian, branch
`expander`, `expander/PLAN.md`).

The image works on both Pi 2 revisions (v1.1 BCM2836, v1.2 BCM2837): ALARM's `rpi-armv7` root
filesystem carries both DTBs (`bcm2709-rpi-2-b.dtb`, `bcm2710-rpi-2-b.dtb`) and the firmware
picks the right one. No kernel of our own: ALARM's `linux-rpi` (Raspberry Pi tree).

## What's in the image

Built by `tools/image-rpi.sh raspberrypi-2` (settings: `tools/image-rpi/raspberrypi-2.conf`):

- ALARM's `ArchLinuxARM-rpi-armv7-latest.tar.gz` (md5 and signature checked, `tools/lib.sh`
  `fetch_alarm`), `pacman -Syu` at build time with ALARM's keyring initialised.
- `linux-rpi`, `linux-rpi-headers`, `raspberrypi-bootloader`, `base-devel`, `git`, `dtc`,
  `python`, `openssh` (enabled), `sudo`, `openocd`, `sigrok-cli`, `usbutils`, `picocom`, `nano`,
  `trace-cmd`; `picotool` from `pkgs/base/picotool` (below). Versions: `packages.txt` next to the
  image.
- The initramfs is made without `autodetect` (the build host's hardware says nothing about the
  Pi's).
- **Partitions**: MBR with a random disk identifier per build; 1: FAT32 `BOOT` (256 MiB, from
  sector 8192) as `/boot`, 2: ext4 `root`. `cmdline.txt` and `fstab` use `PARTUUID=<id>-01/-02`,
  not `/dev/mmcblk0pN`: the sdio overlay adds an MMC host, and the SD card's mmcblk number isn't
  guaranteed to stay the same (in QEMU the card did move to `mmcblk1` once the Arasan controller
  had it). `/boot` is `nofail`: a broken FAT partition still leaves SSH. The root partition
  grows to the card at the first boot (`rpi-grow-root.service`: `sfdisk`, `partx`, `resize2fs`; done once, marker
  `/var/lib/arch-builds-image/root-grown`).
- **User** `alarm` (ALARM's own) with a random password (`out/images/raspberrypi-2/user-password.txt`,
  made once, not in git) and the host user's public keys (`~/.ssh/id_ed25519.pub`, `id_rsa.pub`;
  only `*.pub` files are read) in `~alarm/.ssh/authorized_keys`; groups `wheel` (sudo; passwordless
  for `alarm`: `/etc/sudoers.d/20-alarm-nopasswd`, a bench device; SSH is key-only, `/etc/ssh/sshd_config.d/10-key-only.conf`), `uucp` (`/dev/ttyAMA0`, `/dev/ttyACM*`), `plugdev`. **root is locked** (as the
  hermes image; use `sudo`).
- **Network**: ALARM's systemd-networkd DHCP on `eth0`/`en*`, systemd-resolved with
  **mDNS** (`MulticastDNS=yes` in `resolved.conf.d` and on the links): the Pi answers as
  **`pi2-bench.local`**. systemd-timesyncd on.
- **USB** (Pico, Debug Probe): `/etc/udev/rules.d/70-raspberrypi-usb.rules` gives every vendor
  0x2e8a device (BOOTSEL RP2040/RP2350, Debug Probe, the Pico's own firmware) to `plugdev`, also
  for SSH logins (the packages' `uaccess` rules only cover local seats); `openocd`'s and
  `picotool`'s own rules are installed too.
- **UART** (GPIO 14 TX / 15 RX, PL011 `/dev/ttyAMA0` = `/dev/serial0`): `enable_uart=1`, no
  `console=serial0` in `cmdline.txt`, `serial-getty@ttyAMA0/serial0/ttyS0` masked: it's free for
  the Pico. The console is tty1 (HDMI).
- **config.txt**: ALARM's, then after its `[all]`:

  ```
  dtoverlay=sdio,bus_width=1,gpios_22_25,poll_once=off
  dtoverlay=sdio-maxfreq,freq=1000000,pio
  enable_uart=1
  ```

  `sdio` is linux-rpi's overlay (`/boot/overlays/README`: selects bcm2835-sdhost for the SD card
  and puts the Arasan controller on GPIO 22-27; `gpios_22_25` = 1-bit on 22-25). `sdio-maxfreq`
  is the expander session's clock cap for `&mmc` (parameter `freq`, Hz, sets `max-frequency`;
  `pio` switches bcm2835-mmc from DMA to PIO: on the Pi 2 with linux-rpi 6.18 its DMA corrupted
  SDIO data in both directions, verified with a logic analyzer on the Pico):
  `tools/image-rpi/overlays/sdio-maxfreq-overlay.dts`, copied from cynthian's branch `expander`,
  `expander/bench/pi2/sdio-maxfreq-overlay.dts` at **fe1df51b** (their copy is the
  reference), compiled in the build with `dtc -@ -I dts -O dtb -o
  /boot/overlays/sdio-maxfreq.dtbo`; the source is also in
  `/usr/local/share/arch-builds/overlays/`. The expander session replaces the `.dtbo` with its
  own build as it changes; keep its line right after the `sdio` line.

  **Card detection:** the `sdio` overlay's `poll_once` is on by default (the host looks for a
  card once at boot); the bench sets `poll_once=off`, so the host polls every second and a Pico that
  comes up after the Pi is still found.

## Wiring (from the expander session)

**Do not connect the Pi's 5 V to the Pico's VSYS.** The Pico is powered from its own USB (a
powered hub); VSYS on the Pi's 5 V as well would tie the hub's and the Pi's supplies together
through the Pico's VBUS→VSYS Schottky diode. Power both from the same hub (or the Pico first).

| Pi 2 (header GPIO) | Pico 2 |
|---|---|
| GND | GND |
| GPIO 22 CLK | GPIO 7 |
| GPIO 23 CMD | GPIO 2 |
| GPIO 24 DAT0 | GPIO 3 |
| GPIO 25-27 DAT1-3 (4-bit, later) | GPIO 4-6 |
| GPIO 15 RX (optional UART, 921600 baud) | GPIO 0 (UART0 TX) |

Or a Debug Probe on the Pi's USB instead of the UART (`/dev/ttyACM0`, SWD with openocd).

## Building

```sh
tools/build.sh pkgs/base/picotool --arch armv7h   # once: out/armv7h/picotool-*.pkg.tar.zst
tools/image-rpi.sh raspberrypi-2                  # out/images/raspberrypi-2/
```

Both run under qemu-user on the x86_64 host (picotool ~10 min, the image ~8 min: `pacman -Syu`,
the initramfs, xz). Output: `raspberrypi-2.img` (raw), `raspberrypi-2.img.xz`,
`SHA256SUMS`, `packages.txt`, `kernel-config.txt` (below). Large files stay out of /tmp: the
tarball in `cache/alarm/`, packages in `cache/pkg/armv7h/`, the image in `out/images/`.

## Flashing (the user's job)

Check the checksum, find the card's device (`lsblk`; *not* a disk of the PC), then:

```sh
cd out/images/raspberrypi-2 && sha256sum -c SHA256SUMS
xz -dc raspberrypi-2.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
# or, with bmaptool (AUR bmap-tools; not in Arch's repositories, so the build makes no .bmap):
# it skips the empty parts of the raw image
bmaptool create raspberrypi-2.img > raspberrypi-2.bmap
sudo bmaptool copy --bmap raspberrypi-2.bmap raspberrypi-2.img /dev/sdX
```

## First boot

Ethernet to a network with DHCP, power on. The first boot grows the root partition and makes the
SSH host keys and the machine id. Then:

```sh
ssh alarm@pi2-bench.local      # key from ~/.ssh/id_ed25519.pub; password: user-password.txt
sudo pacman -Syu               # ALARM's repositories; picotool is a local package (pacman -U)
```

If `.local` doesn't resolve on the PC: its resolver needs mDNS (nss-mdns, or systemd-resolved
with `MulticastDNS=resolve`); otherwise the DHCP server's lease list has the address.

## The SDIO host

```sh
dmesg | grep -i mmc                 # mmc1 (or another index): the Arasan host on GPIO 22-27
cat /sys/kernel/debug/mmc*/ios      # clock, bus width (debugfs is mounted)
ls /sys/bus/sdio/devices/           # the Pico, once it answers CMD5
hexdump -C /proc/device-tree/soc/mmc@7e300000/max-frequency   # the overlay's cap
```

Changing the clock cap: edit `freq=` in `/boot/config.txt` and reboot. A new overlay build:

```sh
dtc -@ -I dts -O dtb -o sdio-maxfreq.dtbo sdio-maxfreq-overlay.dts
sudo cp sdio-maxfreq.dtbo /boot/overlays/
```

Tracing the MMC core (see "Kernel options" for what the kernel has):

```sh
sudo trace-cmd record -e mmc -e sdio ...   # or: echo 1 > /sys/kernel/tracing/events/mmc/enable
# dynamic debug isn't in linux-rpi (see "Kernel options"); kprobes are:
echo 'p:cmd52 mmc_io_rw_direct write=%r1 fn=%r2 addr=%r3' | sudo tee -a /sys/kernel/tracing/kprobe_events
```

## An out-of-tree SDIO function driver

`linux-rpi-headers` matches the running `linux-rpi` (keep them updated together: `pacman -Syu`
updates both; reboot after a kernel update before building):

```make
# Makefile
obj-m += pico_sdio.o
KDIR ?= /lib/modules/$(shell uname -r)/build
all:
	$(MAKE) -C $(KDIR) M=$(CURDIR) modules
clean:
	$(MAKE) -C $(KDIR) M=$(CURDIR) clean
```

```sh
make && sudo insmod pico_sdio.ko && dmesg | tail
```

The driver registers a `struct sdio_driver` with an `sdio_device_id` table for the Pico's
vendor/device IDs (from its CIS); `/sys/bus/sdio/devices/*/{vendor,device,class}` shows them.

## Kernel options

From `linux-rpi-headers`' `.config` at build time (`kernel-config.txt` next to the image lists
them):

linux-rpi 6.18.67-1 (`6.18.67-1-rpi`), checked 2026-12-09:

| Option | State | For the bench |
|---|---|---|
| `MODULES`, `MODULE_UNLOAD` | y | out-of-tree modules load and unload; `MODVERSIONS` and `MODULE_SIG` off (no signing, but the headers must match the running kernel exactly) |
| `FTRACE`, `TRACING`, `EVENT_TRACING`, `FUNCTION_TRACER`, `FUNCTION_GRAPH_TRACER`, `DYNAMIC_FTRACE` | y | the `mmc` trace events (`include/trace/events/mmc.h`: `mmc_request_start/done`) and function tracing of `mmc_core`/`sdhci`/`bcm2835-mmc` work with trace-cmd |
| `KPROBES`, `KPROBE_EVENTS` | y | kprobes on MMC/SDIO functions (e.g. `mmc_io_rw_direct`, `sdio_read_cis`) to see arguments without a rebuild |
| `DEBUG_FS` | y | `/sys/kernel/debug/mmcN/ios`, `clock` |
| `IKCONFIG_PROC` | y | `/proc/config.gz` on the Pi |
| `OF_OVERLAY`, `CONFIGFS_FS` | y | overlays at runtime too (`dtoverlay` command not packaged; configfs `device-tree/overlays`) |
| `MMC`, `MMC_BLOCK`, `MMC_BCM2835` (Arasan), `MMC_SDHCI`, `MMC_SDHCI_PLTFM` | y (built in) | the host drivers can't be reloaded as modules; the SDIO host comes up at boot |
| **`DYNAMIC_DEBUG`, `DYNAMIC_DEBUG_CORE`** | **not set** | **missing**: the MMC core's `pr_debug`/`dev_dbg` (`mmc_core`: CMD5/CMD52/CIS parsing messages) can't be switched on at runtime. Our own module can still print its `pr_debug` by building it with `ccflags-y += -DDEBUG` |
| `MMC_DEBUG` | not set | no verbose host-driver logging (sdhci register dumps on errors still happen) |
| `MMC_TEST`, `SDIO_UART` | not set | not needed for an SDIO function driver |
| `PREEMPT_VOLUNTARY`, `HZ=100` | | stock desktop-ish settings |

So: tracing and kprobes cover most of what's needed; if the MMC core's debug messages turn out to
be needed, that's the reason for a kernel of our own (linux-rpi's config plus `DYNAMIC_DEBUG=y`
and maybe `MMC_DEBUG=y`; nura-builds/arch-builds' `linux-rpi4-rt` is the pattern, for armv7h a
`bcm2709_defconfig` build). Not done now.

## picotool

Not in ALARM (nor in Arch's x86_64 repositories; the AUR has it). `pkgs/base/picotool`: picotool
2.3.1 built against the pico-sdk 2.3.1 sources and the SDK's mbedtls submodule as build-time
sources (no ARM cross compiler: the embedded RP2350 binaries are the precompiled ones), upstream's
udev rules unchanged plus a sysusers.d `plugdev` group. Built locally for armv7h under qemu-user
(`tools/build.sh ... --arch armv7h`) and installed into the image with `pacman -U`; there's no
armv7h CI or release in arch-builds yet, so `pacman -Syu` on the Pi doesn't update it. To rebuild
on the Pi itself: copy `pkgs/base/picotool` over and `makepkg -si` (base-devel is installed).

GitHub's arm64 runners (Neoverse-N2) run armv7h containers natively (PLAN.md, checked
2026-12-03), so an armv7h CI job is possible later.

## Testing without hardware

- `tools/image-rpi/qemu-test.sh out/images/raspberrypi-2/raspberrypi-2.img`: an x86_64
  container with `qemu-system-arm -M raspi2b` (TCG, ~10 min). It takes the kernel, the v1.1 DTB
  and the initramfs from the image's FAT partition (mtools), applies `sdio.dtbo` +
  `sdio-maxfreq.dtbo` to the DTB with `fdtoverlay` (checks they apply: `mmc@7e300000` okay,
  `max-frequency` 1000000, sdhost still okay) and boots a copy of the image with the image's
  command line plus a serial console. Test-only changes: qemu's `bcm2835-sdhost` model loses
  interrupts (corrupt reads, `/sbin/init` fails), so the test DTB moves the card to the Arasan
  controller (linux-rpi's `mmc` overlay); `maxcpus=1` (four emulated cores ran into RCU stalls
  and bcm2835-mmc DMA warnings); a long device timeout (udev is slow under TCG).
- The image's partitions: `fsck.vfat -n`, `e2fsck -fn`, and the files (`cmdline.txt`,
  `config.txt`, `fstab`, groups, keys, udev rules, enabled units) read with mtools/debugfs in a
  container.

## What's untested

Tested in QEMU (2026-12-10, the image with disk identifier a57a4f30): linux-rpi 6.18.67 boots
from the initramfs, finds root by PARTUUID (on `mmcblk1`), switches root, sets the hostname
`pi2-bench`, mounts `/boot`, grows the root partition and ext4 (888320 → 982016 blocks on the
4 GiB test card), generates the SSH host keys, starts sshd, networkd, resolved and timesyncd
and reaches multi-user without failed units (~9 min under TCG). Not tested there:

- Real hardware: neither Pi 2 revision has booted the image (the firmware, `config.txt`, the
  overlays applied by the firmware with their parameters `bus_width=1,gpios_22_25`, the
  v1.2/BCM2837 DTB `bcm2710-rpi-2-b.dtb`).
- Ethernet (the Pi 2's LAN9514 USB Ethernet isn't in QEMU's raspi2b), DHCP, `pi2-bench.local`
  over mDNS, SSH logins with the key.
- The SDIO host on GPIO 22-27 with a card, the clock cap in effect, the UART on GPIO 14/15,
  picotool/openocd with a Pico or Debug Probe over USB (the udev rules and groups are only
  inspected), building a module against the headers on the Pi.
