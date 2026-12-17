#!/bin/bash
# tools/image-qemu/build.sh's setup, as root in arch-chroot of the image's root filesystem (no
# running systemd: units enabled offline). ROOT_UUID, ESP_UUID: the file systems build.sh makes.
# The public image (docs/qemu-image.md): none of the test VM's settings (tools/vm-zynthian-setup.sh):
# no SSH keys, sudo with the password, no firewall changes (Arch enables none), the websocket on
# localhost (zynthian's default).
set -euo pipefail
: "${ROOT_UUID:?}" "${ESP_UUID:?}"
. /root/zynthian-kiosk.sh
user=user

kiosk_locale arch-zynthian
ln -sfn /usr/share/zoneinfo/UTC /etc/localtime
printf '127.0.0.1\tlocalhost\n::1\t\tlocalhost\n127.0.1.1\tarch-zynthian.localdomain arch-zynthian\n' >/etc/hosts
kiosk_repo_section

# The user: wheel (sudo with the password), the kiosk's user with its password (kiosk_setup: zynthian-kiosk-setup); root
# locked
id "$user" >/dev/null 2>&1 || useradd -m -s /bin/bash -G wheel "$user"
passwd -l root >/dev/null
printf '%s\n' '# arch-builds tools/image-qemu/setup.sh: sudo for wheel, with the password' \
	'%wheel ALL=(ALL:ALL) ALL' >/etc/sudoers.d/10-wheel
chmod 440 /etc/sudoers.d/10-wheel
visudo -cq

kiosk_setup "$user" "the zynthian QEMU image"

# sshd: Arch's defaults (password login allowed); host keys made at the first boot
# (sshdgenkeys.service). QEMU's user network: every connection comes from its NAT gateway
# (10.0.2.2), so OpenSSH's per-source penalties (e.g. for a tool polling the port during the boot)
# would lock the host out
cat >/etc/ssh/sshd_config.d/10-arch-builds-qemu.conf <<'EOF'
# arch-builds tools/image-qemu/setup.sh: under QEMU's user network all connections come from its
# NAT gateway: no per-source penalties
PerSourcePenalties no
EOF
systemctl enable -q sshd.service

# Network: DHCP on the wired interfaces (networkd), resolved, time
cat >/etc/systemd/network/20-wired.network <<'EOF'
# arch-builds tools/image-qemu/setup.sh: DHCP on the VM's network card
[Match]
Name=en* eth*

[Network]
DHCP=yes
EOF
systemctl enable -q systemd-networkd.service systemd-resolved.service systemd-timesyncd.service

# The pacman keyring at the first boot (its own local key, not one shared by every download of the
# image): Arch's and arch-builds' keys (/usr/share/pacman/keyrings/arch-builds*, build.sh)
cat >/etc/systemd/system/pacman-init.service <<'EOF'
# arch-builds tools/image-qemu/setup.sh: the pacman keyring at the first boot
[Unit]
Description=Initialize the pacman keyring (Arch and arch-builds keys)
ConditionDirectoryNotEmpty=!/etc/pacman.d/gnupg
Before=sshd.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/pacman-key --init
ExecStart=/usr/bin/pacman-key --populate archlinux arch-builds

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q pacman-init.service

# A larger disk (qemu-img resize): the root partition and its file system grow at the boot
# (systemd-repart grows the partition, x-systemd.growfs in fstab the file system; the ESP is not
# described: left alone)
install -d /etc/repart.d
cat >/etc/repart.d/50-root.conf <<'EOF'
# arch-builds tools/image-qemu/setup.sh: grow the root partition and file system to the disk
[Partition]
Type=root
GrowFileSystem=yes
EOF

cat >/etc/fstab <<EOF
# arch-builds tools/image-qemu/setup.sh
UUID=$ROOT_UUID  /      ext4  rw,relatime,x-systemd.growfs  0 1
UUID=$ESP_UUID   /boot  vfat  rw,relatime,fmask=0077,dmask=0077  0 2
EOF

# The initramfs: without autodetect now (it would look at the build host's hardware), only the
# default preset (no fallback image); kernel updates in the VM run mkinitcpio there (autodetect then
# sees the VM)
kver=$(ls /usr/lib/modules | grep -v extramodules | head -n 1)
sed -i "s/^PRESETS=.*/PRESETS=('default')/" /etc/mkinitcpio.d/linux.preset
rm -f /boot/initramfs-linux-fallback.img
mkinitcpio -k "$kver" -S autodetect -g /boot/initramfs-linux.img >/dev/null

# systemd-boot on the ESP (/boot), at the removable-media path too (OVMF without saved variables
# boots that); updated with systemd by systemd-boot-update.service
install -d /boot/EFI/BOOT /boot/EFI/systemd /boot/loader/entries
install -m644 /usr/lib/systemd/boot/efi/systemd-bootx64.efi /boot/EFI/BOOT/BOOTX64.EFI
install -m644 /usr/lib/systemd/boot/efi/systemd-bootx64.efi /boot/EFI/systemd/systemd-bootx64.efi
printf 'default arch.conf\ntimeout 0\neditor no\n' >/boot/loader/loader.conf
cat >/boot/loader/entries/arch.conf <<EOF
title   Arch Linux (zynthian)
linux   /vmlinuz-linux
initrd  /initramfs-linux.img
options root=UUID=$ROOT_UUID rw console=tty1 console=ttyS0,115200
EOF
systemctl enable -q systemd-boot-update.service

pacman -Scc --noconfirm >/dev/null 2>&1 || true
echo "image setup done"
