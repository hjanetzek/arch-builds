#!/bin/bash
# Runs as root in an arch-builds container (local repository set up): the test device's root
# filesystem, the way an image builder would make it: deviceinfo and fstab first, then the kernel
# and postmarketos-initramfs (the alpm hook runs mkinitfs and boot-deploy).
set -euo pipefail
T=/test
ROOT_UUID=8f6b1d2a-3c4e-4f5a-9b6c-7d8e9f0a1b2c
BOOT_UUID=1a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d
install -Dm644 $T/deviceinfo /usr/share/deviceinfo/deviceinfo
cat > /etc/fstab <<EOT
UUID=$ROOT_UUID / ext4 defaults 0 0
UUID=$BOOT_UUID /boot ext2 defaults 0 0
EOT
install -Dm644 $T/50-test.modules /etc/mkinitfs/modules/50-test.modules
install -Dm644 $T/50-test.files /etc/mkinitfs/files/50-test.files
install -Dm644 $T/initramfs.load /etc/mkinitfs/initramfs.load
install -Dm755 $T/50-usb-test.sh /etc/mkinitfs/hooks/50-usb-test.sh
[ "${KMOD_FIRST_STAGE:-0}" = 0 ] || install -Dm644 $T/60-kmod.files /etc/mkinitfs/files/60-kmod.files
pacman -S --noconfirm --needed postmarketos-initramfs android-tools linux 2>&1
install -Dm644 $T/report.service /etc/systemd/system/report.service
systemctl enable report.service
# no interactive first-boot questions on the serial console
systemctl mask systemd-firstboot.service
# root without a password on the serial console (test VM only)
passwd -d root
ls -la /boot
