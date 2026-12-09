#!/bin/bash
# Boot the test "phone" like its bootloader would: kernel, ramdisk and command line from boot.img,
# the disk with the pmOS image in "userdata". Serial console to serial.log; the root's report
# service powers the VM off; a timeout kills it otherwise. Extra kernel parameters: $1.
# NO_UUIDS=1: without boot-deploy's pmos_*_uuid=/pmos_rootfsopts= (as on the Redmi Note 2, whose
# kernel ignores the boot image's command line): the init finds pmOS_boot/pmOS_root by label.
# RAMDISK=FILE: this initramfs instead of boot.img's (variants: a tool removed, ...).
set -euo pipefail
D=/mnt/ssd860/qemu/arch-builds-mkinitfs
cd "$D"
cmdline=$(unpack_bootimg --boot_img boot.img --out unpacked | sed -n 's/^command line args: //p')
[[ ${NO_UUIDS:-} != 1 ]] || cmdline=$(echo "$cmdline" | sed -E 's/ ?pmos_(boot_uuid|root_uuid|rootfsopts)=[^ ]*//g')
cmdline="$cmdline ${1:-}"
[[ -z ${RAMDISK:-} ]] || cp "$RAMDISK" unpacked/ramdisk
echo "cmdline: $cmdline"
rm -f serial.log
timeout "${TIMEOUT:-300}" qemu-system-x86_64 -name arch-builds-mkinitfs -enable-kvm -cpu host -m 2048 -smp 2 \
	-kernel unpacked/kernel -initrd unpacked/ramdisk -append "$cmdline" \
	-drive file=disk.img,if=virtio,format=raw,discard=unmap \
	-nic none -display none -monitor none -serial file:serial.log -no-reboot -pidfile qemu.pid \
	|| echo "qemu exit: $?"
rm -f qemu.pid
