#!/bin/bash
# Runs as root in an ALARM aarch64 container (qemu-user): mkinitfs (cross-built, /research) with
# ALARM's linux-aarch64 and our "any" packages (boot-deploy copies the result to /tmp/out): does
# it find the kernel, its modules, the aarch64 glibc interpreter?
set -uo pipefail
pacman -S --noconfirm --needed linux-aarch64 busybox kmod util-linux android-tools systemd device-mapper e2fsprogs btrfs-progs xfsprogs f2fs-tools dosfstools parted zlib terminus-font libinput >/dev/null 2>&1
pacman -Udd --noconfirm /repo-x86_64/postmarketos-initramfs-*.pkg.tar.zst /repo-x86_64/boot-deploy-*.pkg.tar.zst >/dev/null 2>&1
# unudhcpd isn't built for aarch64 here: compile it (only its presence matters for this test)
pacman -S --noconfirm --needed gcc >/dev/null 2>&1
gcc -O2 -DVERSION='"0.5.0"' -o /usr/bin/unudhcpd /research/unudhcpd/main.c /research/unudhcpd/server.c
# ALARM's busybox stands in for busybox-initramfs (not built for aarch64 here)
install -Dm755 /usr/bin/busybox /usr/lib/postmarketos-initramfs/busybox
install -Dm644 /test/deviceinfo-alarm /usr/share/deviceinfo/deviceinfo
install -Dm755 /research/mkinitfs-arm64 /usr/local/bin/mkinitfs
ls /usr/lib/modules/
# boot-deploy wants the kernel as <output dir>/vmlinuz*; ALARM's linux-aarch64 has /boot/Image
mkdir -p /tmp/out
cp /boot/Image /tmp/out/vmlinuz
pacman -S --noconfirm --needed bc >/dev/null 2>&1
mkinitfs -d /tmp/out 2>&1 | grep -vE 'Searching|Including|optional'
ls -la /tmp/out
cd /tmp && zstd -dc /tmp/out/initramfs | cpio -t 2>/dev/null | grep -E "^(lib|usr/lib)/ld-|^usr/bin/|initramfs.load|^lib64" | tr "\n" " "; echo
echo "initramfs-extra: $(gzip -dc /tmp/out/initramfs-extra | cpio -t 2>/dev/null | wc -l) entries"
