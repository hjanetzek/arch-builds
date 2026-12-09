#!/bin/bash
# tools/image-rpi.sh's second step, as root in an (x86_64) arch-builds container, the exported
# root filesystem tar on stdin: the SD card image as the Raspberry Pi firmware wants it (MBR with
# the disk identifier DISK_ID; 1: FAT32 /boot from sector 8192, 2: ext4 /), no loop devices
# (mkfs.ext4 -d, mtools for the FAT). /conf/device.conf, output in /out.
set -euo pipefail
. /conf/device.conf
pacman -Sy --noconfirm --needed e2fsprogs dosfstools mtools util-linux xz >/dev/null
mkdir /r
tar -x -C /r --numeric-owner -f -
rm -f /r/.dockerenv
# docker's bind mounts (empty in the export)
echo "$HOSTNAME" > /r/etc/hostname
printf '127.0.0.1\tlocalhost\n::1\t\tlocalhost\n127.0.1.1\t%s.localdomain %s\n' "$HOSTNAME" "$HOSTNAME" > /r/etc/hosts
ln -sf ../run/systemd/resolve/stub-resolv.conf /r/etc/resolv.conf
# a machine id and SSH host keys of its own at the first boot
rm -f /r/etc/machine-id /r/etc/ssh/ssh_host_*

name=$DEVICE
cd /out
rm -f "$name".img "$name".img.xz boot.vfat root.ext4
mkfs.vfat -F 32 -n BOOT -C boot.vfat $(( BOOT_MB * 1024 )) >/dev/null
(cd /r/boot && mcopy -s -p -m -i /out/boot.vfat ./* ::/)
find /r/boot -mindepth 1 -delete
rootmb=$(( $(du -sm /r | cut -f1) * 12 / 10 + 512 ))
mkfs.ext4 -q -d /r -L root root.ext4 "${rootmb}M"
# 4 MiB in front (sector 8192, as the Raspberry Pi images)
truncate -s $(( 4 + BOOT_MB + rootmb ))M "$name".img
sfdisk -q "$name".img <<EOT
label: dos
label-id: 0x$DISK_ID
start=8192, size=${BOOT_MB}MiB, type=c, bootable
start=$(( 8192 + BOOT_MB * 2048 )), type=83
EOT
dd if=boot.vfat of="$name".img bs=1M seek=4 conv=notrunc,sparse status=none
dd if=root.ext4 of="$name".img bs=1M seek=$(( 4 + BOOT_MB )) conv=notrunc,sparse status=none
rm -f boot.vfat root.ext4
cp /r/var/lib/arch-builds-image/packages.txt packages.txt
cp /r/var/lib/arch-builds-image/kernel-config.txt kernel-config.txt
xz -T0 -6 -k "$name".img
sha256sum "$name".img "$name".img.xz > SHA256SUMS
chown "$HOST_UID:$HOST_GID" /out/*
sfdisk -l "$name".img
ls -la /out
