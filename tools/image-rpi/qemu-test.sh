#!/bin/bash
# A boot test of a Raspberry Pi 2 image in qemu-system-arm -M raspi2b, in an x86_64 arch-builds
# container (TCG: slow, 3-6 min to multi-user):
#
#   tools/image-rpi/qemu-test.sh out/images/raspberrypi-2/raspberrypi-2.img [SECONDS]
#
# The kernel, DTB (bcm2709-rpi-2-b.dtb: v1.1) and initramfs come from the image's boot partition
# (mtools), the image is copied and grown to a power of two (qemu's SD card wants that) and
# booted with the image's own command line plus a serial console (qemu doesn't run the
# firmware: config.txt and its overlays aren't applied; instead fdtoverlay checks that the
# overlays apply to the DTB). Prints the console log; passes when systemd reaches multi-user.
set -euo pipefail
. "$(dirname "$0")/../lib.sh"
img=$(realpath "$1") secs=${2:-900}
[[ -f $img ]] || die "usage: $0 IMAGE [SECONDS]"
work=$(mktemp -d "$ROOT/cache/qemu-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
ensure_image x86_64
docker run --rm --name "arch-builds-qemu-test-$$" \
	-v "$ROOT/cache/pkg/x86_64:/var/cache/pacman/pkg" -v "$img:/img/sd.img:ro" -v "$work:/work" \
	-e SECS="$secs" "$IMAGE" bash -euc '
	pacman -Sy --noconfirm --needed qemu-system-arm mtools dtc util-linux >/dev/null
	cd /work
	off=$(( $(sfdisk -d /img/sd.img | sed -n "s/.*1 : start= *\([0-9]*\).*/\1/p") * 512 ))
	for f in kernel7.img bcm2709-rpi-2-b.dtb initramfs-linux.img cmdline.txt config.txt; do
		mcopy -i /img/sd.img@@$off ::/$f .
	done
	mcopy -i /img/sd.img@@$off ::/overlays/sdio.dtbo ::/overlays/sdio-maxfreq.dtbo .
	echo ">> overlays on bcm2709-rpi-2-b.dtb (fdtoverlay)"
	fdtoverlay -i bcm2709-rpi-2-b.dtb -o merged.dtb sdio.dtbo sdio-maxfreq.dtbo
	echo "mmc@7e300000 status: $(fdtget merged.dtb /soc/mmc@7e300000 status)," \
		"max-frequency: $(fdtget merged.dtb /soc/mmc@7e300000 max-frequency)," \
		"sdhost: $(fdtget merged.dtb /soc/mmc@7e202000 status)"
	# qemu'"'"'s bcm2835-sdhost model loses interrupts ("timeout waiting for hardware interrupt",
	# then corrupt reads, with DMA and PIO): the test DTB puts the card on the Arasan controller
	# (linux-rpi'"'"'s mmc overlay; qemu routes the card by GPIO 48-53'"'"'s function)
	mcopy -i /img/sd.img@@$off ::/overlays/mmc.dtbo .
	fdtoverlay -i bcm2709-rpi-2-b.dtb -o test.dtb mmc.dtbo
	cp /img/sd.img sd.img
	size=$(stat -c %s sd.img); p=1; while (( p < size )); do p=$(( p * 2 )); done
	truncate -s $p sd.img
	cmd="$(cat cmdline.txt) console=ttyAMA0,115200 systemd.log_target=console maxcpus=1 systemd.default_device_timeout_sec=900"
	echo ">> qemu-system-arm -M raspi2b, append: $cmd"
	timeout "$SECS" qemu-system-arm -M raspi2b -m 1G -smp 4 -nographic -no-reboot \
		-kernel kernel7.img -dtb test.dtb -initrd initramfs-linux.img \
		-append "$cmd" -drive if=sd,format=raw,file=sd.img \
		< /dev/null > console.log 2>&1 &
	q=$!
	until grep -qE "Reached target .*Multi-User|Kernel panic|emergency mode|Freezing execution" console.log 2>/dev/null; do
		kill -0 $q 2>/dev/null || break
		sleep 5
	done
	sleep 20
	kill $q 2>/dev/null || true
	cat console.log
	grep -q "Reached target .*Multi-User" console.log
'
