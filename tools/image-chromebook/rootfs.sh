#!/bin/bash
# tools/image-chromebook.sh's first step, as root in a container started from ALARM's root
# filesystem (docker import of the tarball): the Chromebook's root filesystem. /conf/device.conf
# (the device's settings, ROOT_PARTUUID), /keys (arch-builds.asc), /in/password,
# /in/authorized_keys; with LOCAL=1 the local repository out/<arch>/ as /repo (its packages win, as
# in tools/build.sh; only during the build: the image keeps [arch-builds] only).
set -euo pipefail
. /conf/device.conf
user=${IMAGE_USER:-jeff}
t0=$(date +%s)
step() { echo ">> [$(( $(date +%s) - t0 )) s] $*"; }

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

# ALARM's generic kernel, its firmware and mkinitcpio out (the device package brings its kernel and
# the firmware it needs; no initramfs on this device)
pacman -Rdd --noconfirm $(pacman -Qq | grep -xE 'linux-aarch64|linux-armv7|linux-firmware.*|mkinitcpio') || true

# fstab: the root by the PARTUUID the kpart's command line names; grown to the stick at the first
# boot (systemd-repart grows the partition, x-systemd.growfs the file system)
cat > /etc/fstab <<EOT
# <file system>              <dir>  <type>  <options>                     <dump> <pass>
PARTUUID=$ROOT_PARTUUID  /      ext4    rw,relatime,x-systemd.growfs  0      1
EOT
install -d /etc/repart.d
cat > /etc/repart.d/50-root.conf <<'EOT'
# arch-builds tools/image-chromebook: the root partition grows to the end of the disk at the first
# boot (KERN-A and KERN-B before it aren't touched)
[Partition]
Type=root
EOT

step "pacman -Syu $PACKAGES"
# shellcheck disable=SC2086 # a list
pacman -Syu --noconfirm --needed $PACKAGES

step "the user $user, the services"
# the user (ALARM's alarm/alarm and root/root out: root locked, the user in wheel with sudo)
userdel -r alarm 2>/dev/null || true
passwd -l root >/dev/null
useradd -m -G wheel,audio,video,input -s /bin/bash "$user"
printf '%s:%s\n' "$user" "$(cat /in/password)" | chpasswd
printf '%s\n' '# arch-builds tools/image-chromebook' 'Defaults lecture=never' '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
chmod 0440 /etc/sudoers.d/10-wheel
visudo -cq
if [[ -s /in/authorized_keys ]]; then
	install -d -m700 -o "$user" -g "$user" /home/"$user"/.ssh
	install -m600 -o "$user" -g "$user" /in/authorized_keys /home/"$user"/.ssh/authorized_keys
fi
# SSH: keys only (the password is a known one: the console, sudo and zynthian's webconf)
cat > /etc/ssh/sshd_config.d/20-arch-builds-keys-only.conf <<'EOT'
# arch-builds tools/image-chromebook: the image's password is public (docs/devices/google-kukui.md)
PasswordAuthentication no
KbdInteractiveAuthentication no
EOT

# the kiosk: the user logged in by greetd into cage with zynthian's Qt UI (zynthian-kiosk)
if command -v zynthian-kiosk-setup >/dev/null; then
	zynthian-kiosk-setup "$user"
fi

echo 'LANG=C.UTF-8' > /etc/locale.conf
ln -sf /usr/share/zoneinfo/UTC /etc/localtime
# shellcheck disable=SC2086 # lists
systemctl enable $SERVICES
# shellcheck disable=SC2086
systemctl disable $DISABLE 2>/dev/null || true
# no questions on the console at the first boot (the settings above are made)
systemctl mask systemd-firstboot.service

# pacman's keyring at the first boot (the image has none: its private key would be everyone's), with
# the arch-builds key as a trusted keyring (as tools/image-qemu)
install -d /usr/share/pacman/keyrings
gpg --dearmor < /keys/arch-builds.asc > /usr/share/pacman/keyrings/arch-builds.gpg
echo "42B659DCF79126CDDCA7F28A78B1BEB69719E799:4:" > /usr/share/pacman/keyrings/arch-builds-trusted
: > /usr/share/pacman/keyrings/arch-builds-revoked
cat > /etc/systemd/system/pacman-init.service <<'EOT'
# arch-builds tools/image-chromebook: pacman's keyring at the first boot
[Unit]
Description=Initialize the pacman keyring (Arch Linux ARM and arch-builds keys)
ConditionDirectoryNotEmpty=!/etc/pacman.d/gnupg
Before=sshd.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/pacman-key --init
ExecStart=/usr/bin/pacman-key --populate archlinuxarm arch-builds

[Install]
WantedBy=multi-user.target
EOT
systemctl enable pacman-init.service

step "the kpart for PARTUUID $ROOT_PARTUUID"
kukui-kpart build /boot/vmlinux.kpart --root-partuuid "$ROOT_PARTUUID"

# pacman as on the device: the sandbox back on, no local repository, no cached packages
cp /root/pacman.conf.orig /etc/pacman.conf
rm -f /root/pacman.conf.orig
rm -rf /localrepo /var/lib/pacman/sync/arch-builds-local.*
mkdir -p /var/lib/arch-builds-image
pacman -Q > /var/lib/arch-builds-image/packages.txt
echo "$ROOT_PARTUUID" > /var/lib/arch-builds-image/root-partuuid
step "done: $(wc -l < /var/lib/arch-builds-image/packages.txt) packages"
ls -la /boot
