#!/bin/bash
# Runs as root in a container with the local repository: boot-deploy alone with the S5 mini's and
# the S III Neo's deviceinfo (nura-builds overlays), a dummy zImage and DTB, a dummy initramfs.
set -uo pipefail
pacman -S --noconfirm --needed boot-deploy android-tools mkbootimg-osm0sis >/dev/null 2>&1
for dev in kminilte s3ve3g; do
	echo "=== $dev"
	mkdir -p /w-$dev/in /w-$dev/boot/dtbs
	head -c 3000000 /dev/urandom > /w-$dev/boot/vmlinuz
	head -c 40000 /dev/urandom > /w-$dev/boot/dtbs/exynos3470-kminilte.dtb
	head -c 40000 /dev/urandom > /w-$dev/boot/dtbs/qcom-msm8226-samsung-s3ve3g.dtb
	head -c 1500000 /dev/urandom > /w-$dev/in/initramfs
	head -c 5000000 /dev/urandom > /w-$dev/in/initramfs-extra
	# find_dtb looks in /boot/dtbs*: the dummy DTBs there
	mkdir -p /boot/dtbs && cp /w-$dev/boot/dtbs/* /boot/dtbs/
	# the S III Neo: the QCDT table comes from the kernel package (/boot/dt.img)
	head -c 60000 /dev/urandom > /boot/dt.img
	boot-deploy -c /test/deviceinfo-$dev -i initramfs -d /w-$dev/in -o /w-$dev/boot initramfs-extra
	echo "exit: $?"
	ls -la /w-$dev/boot
	[ -f /w-$dev/boot/boot.img ] && unpack_bootimg --boot_img /w-$dev/boot/boot.img --out /tmp/u-$dev 2>&1 | grep -E 'kernel_size|ramdisk size|load address|page size|command line|header version'
	[ -f /w-$dev/boot/boot.img ] && echo "kernel = zImage + DTB: $(cat /w-$dev/boot/vmlinuz /w-$dev/boot/dtbs/exynos3470-kminilte.dtb | cmp - /tmp/u-$dev/kernel && echo yes)"
done
