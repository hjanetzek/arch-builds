#!/bin/bash
# Runs as root in a container, the exported root filesystem tar on stdin: boot (ext2) and root
# (ext4) filesystems, a pmOS-style image with both (msdos label, as pmbootstrap writes it), and
# the "phone": a GPT disk whose "userdata" partition holds that image. Output in /out.
set -euo pipefail
ROOT_UUID=8f6b1d2a-3c4e-4f5a-9b6c-7d8e9f0a1b2c
BOOT_UUID=1a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d
pacman -Sy --noconfirm --needed e2fsprogs util-linux >/dev/null
mkdir /r /b
tar -x -C /r --numeric-owner -f -
rm -f /r/.dockerenv
cp -a /r/boot/. /b/
find /r/boot -mindepth 1 -delete
cd /out
rm -f boot.ext2 root.ext4 pmos.img disk.img
mkfs.ext2 -q -d /b -U $BOOT_UUID -L pmOS_boot boot.ext2 128M
rootmb=$(( $(du -sm /r | cut -f1) * 13 / 10 + 256 ))
mkfs.ext4 -q -d /r -U $ROOT_UUID -L pmOS_root root.ext4 ${rootmb}M
# pmOS image: 1 MiB, boot, root
truncate -s $(( (1 + 128 + rootmb + 1) ))M pmos.img
sfdisk -q pmos.img <<EOT
label: dos
start=2048, size=128MiB, type=83, bootable
type=83
EOT
dd if=boot.ext2 of=pmos.img bs=1M seek=1 conv=notrunc,sparse status=none
dd if=root.ext4 of=pmos.img bs=1M seek=129 conv=notrunc,sparse status=none
# the phone: GPT with "misc" (8 MiB) and "userdata" (the pmOS image)
pmosmb=$(( $(stat -c %s pmos.img) / 1048576 ))
truncate -s $(( 1 + 8 + pmosmb + 1 ))M disk.img
sfdisk -q disk.img <<EOT
label: gpt
start=2048, size=8MiB, name=misc
start=18432, size=${pmosmb}MiB, name=userdata
EOT
dd if=pmos.img of=disk.img bs=1M seek=9 conv=notrunc,sparse status=none
rm -f boot.ext2 root.ext4 pmos.img
cp /b/boot.img /b/initramfs /b/initramfs-extra /b/vmlinuz-linux .
chown "$HOST_UID:$HOST_GID" /out/*
sfdisk -l disk.img
ls -la /out
