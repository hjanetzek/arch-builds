#!/bin/bash
# tools/image-phone.sh's second step, as root in an (x86_64) arch-builds container, the exported
# root filesystem tar on stdin: a pmOS-style image (msdos label: boot ext2 "pmOS_boot", root ext4
# "pmOS_root", as pmbootstrap writes it) for the phone's Android partition, the boot.img that
# mkinitfs/boot-deploy made in it, the image as an Android sparse image and in pieces for LK's
# fastboot (sparse-raw-split.py). /conf/device.conf, /tools (sparse-raw-split.py), output in /out.
set -euo pipefail
. /conf/device.conf
pacman -Sy --noconfirm --needed e2fsprogs util-linux android-tools python >/dev/null
mkdir /r /b
tar -x -C /r --numeric-owner -f -
rm -f /r/.dockerenv
# docker's bind mounts (empty in the export)
echo "$HOSTNAME" > /r/etc/hostname
printf '127.0.0.1\tlocalhost\n::1\t\tlocalhost\n127.0.1.1\t%s\n' "$HOSTNAME" > /r/etc/hosts
ln -sf ../run/systemd/resolve/stub-resolv.conf /r/etc/resolv.conf
# a machine id of its own at the first boot
rm -f /r/etc/machine-id
cp -a /r/boot/. /b/
find /r/boot -mindepth 1 -delete

name=$DEVICE
cd /out
rm -f "$name".img "$name"-sparse.img "$name"-raw.*.img boot.img boot.ext2 root.ext4
mkfs.ext2 -q -d /b -L pmOS_boot boot.ext2 "${BOOT_MB}M"
rootmb=$(( $(du -sm /r | cut -f1) * 13 / 10 + 256 ))
mkfs.ext4 -q -d /r -L pmOS_root root.ext4 "${rootmb}M"
truncate -s $(( 1 + BOOT_MB + rootmb ))M "$name".img
sfdisk -q "$name".img <<EOT
label: dos
start=2048, size=${BOOT_MB}MiB, type=83, bootable
type=83
EOT
dd if=boot.ext2 of="$name".img bs=1M seek=1 conv=notrunc,sparse status=none
dd if=root.ext4 of="$name".img bs=1M seek=$(( 1 + BOOT_MB )) conv=notrunc,sparse status=none
rm -f boot.ext2 root.ext4
cp /b/boot.img .
img2simg "$name".img "$name"-sparse.img
python3 -I /tools/sparse-raw-split.py "$name"-sparse.img "$name"-raw "$SPLIT_MB"
cp /r/var/lib/arch-builds-image/packages.txt packages.txt
sha256sum boot.img "$name".img "$name"-sparse.img "$name"-raw.*.img > SHA256SUMS
chown "$HOST_UID:$HOST_GID" /out/*
sfdisk -l "$name".img
ls -la /out
