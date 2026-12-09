#!/bin/bash
# tools/image-phone.sh's first step, as root in a container started from ALARM's root filesystem
# (docker import of the tarball): the phone's root filesystem. /conf/device.conf (the device's
# settings), /keys (arch-builds.asc), /in/password (the user's password), /in/authorized_keys;
# with LOCAL=1 the local repository out/<arch>/ as /repo (its packages win, as in tools/build.sh;
# only during the build: the image keeps [arch-builds] only).
set -euo pipefail
. /conf/device.conf
user=${IMAGE_USER:-user}

# pacman in a container: Landlock fails there (qemu-user doesn't implement it), so the download
# sandbox is off while the image is built (as in tools/lib.sh) and restored afterwards
cp /etc/pacman.conf /root/pacman.conf.orig
sed -i 's/^#\(DisableSandboxFilesystem\)/\1/' /etc/pacman.conf
[[ -z ${EMULATED:-} ]] || sed -i 's/^#\(DisableSandboxSyscalls\)/\1/' /etc/pacman.conf
add_repos() {	# FILE: [arch-builds] before [core], signed with the CI key
	sed -i '0,/^\[core\]/s||[arch-builds]\nServer = https://github.com/hjanetzek/arch-builds/releases/download/$arch\n\n[core]|' "$1"
}
add_repos /etc/pacman.conf
add_repos /root/pacman.conf.orig
if [[ ${LOCAL:-} == 1 && -f /repo/arch-builds.db ]]; then
	mkdir -p /localrepo
	ln -sf /repo/*.pkg.tar.zst /localrepo/
	ln -sf /repo/arch-builds.db /localrepo/arch-builds-local.db
	sed -i '0,/^\[arch-builds\]/s||[arch-builds-local]\nSigLevel = Optional TrustAll\nServer = file:///localrepo\n\n&|' /etc/pacman.conf
fi

pacman-key --init >/dev/null
pacman-key --populate archlinuxarm >/dev/null
pacman-key --add /keys/arch-builds.asc
pacman-key --lsign-key 42B659DCF79126CDDCA7F28A78B1BEB69719E799 >/dev/null

# ALARM's generic kernel, its firmware and mkinitcpio out (mkinitcpio's hook would make an
# initramfs for our kernel too); the device package brings its kernel and mkinitfs
pacman -Rdd --noconfirm $(pacman -Qq | grep -xE 'linux-aarch64|linux-armv7|linux-firmware.*|mkinitcpio') || true

# fstab before the kernel: boot-deploy reads it. LABEL=, not UUID=: boot-deploy would put
# pmos_*_uuid= on the boot image's command line (too long for LK on the Redmi Note 2); the init
# finds pmOS_boot and pmOS_root by their labels
cat > /etc/fstab <<'EOT'
# <file system>   <dir>  <type>  <options>  <dump> <pass>
LABEL=pmOS_root   /      ext4    defaults   0      0
LABEL=pmOS_boot   /boot  ext2    defaults   0      0
EOT

# the packages; mkinitfs once at the end (the hook would run it for each transaction)
export MKINITFS_SKIP=1
# shellcheck disable=SC2086 # a list
pacman -Syu --noconfirm --needed $PACKAGES
unset MKINITFS_SKIP

# the user (ALARM's alarm/alarm and root/root out: root locked, the user in wheel with sudo)
userdel -r alarm 2>/dev/null || true
passwd -l root >/dev/null
useradd -m -G wheel,audio,video,input -s /bin/bash "$user"
printf '%s:%s\n' "$user" "$(cat /in/password)" | chpasswd
printf '%s\n' 'Defaults lecture=never' '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
chmod 0440 /etc/sudoers.d/10-wheel
if [[ -s /in/authorized_keys ]]; then
	install -d -m700 -o "$user" -g "$user" /home/"$user"/.ssh
	install -m600 -o "$user" -g "$user" /in/authorized_keys /home/"$user"/.ssh/authorized_keys
fi

# the system's settings (hostname, hosts and resolv.conf are docker's bind mounts here: the
# assembly writes them)
echo "FONT=$FONT" > /etc/vconsole.conf
echo 'LANG=C.UTF-8' > /etc/locale.conf
ln -sf /usr/share/zoneinfo/UTC /etc/localtime
# shellcheck disable=SC2086 # a list
systemctl enable $SERVICES
# no questions on the console at the first boot (the settings above are made)
systemctl mask systemd-firstboot.service
# ALARM's DHCP client configurations for eth*/en* stay (USB Ethernet adapters)

# the initramfs and boot.img (the hooks of mkinitfs: boot-deploy with the device's deviceinfo)
mkinitfs

# pacman as on a phone: the sandbox back on, no local repository
cp /root/pacman.conf.orig /etc/pacman.conf
rm -f /root/pacman.conf.orig
rm -rf /localrepo /var/lib/pacman/sync/arch-builds-local.*
mkdir -p /var/lib/arch-builds-image
pacman -Q > /var/lib/arch-builds-image/packages.txt
ls -la /boot
