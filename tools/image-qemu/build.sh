#!/bin/bash
# tools/image-qemu.sh's build, as root in a privileged archlinux container: /tools, /keys (the
# repository's, read-only), /out (output; the work directory /out/.work). docs/qemu-image.md.
set -euo pipefail
name=zynthian-arch-amd64
disk_gib=8 esp_mib=512
work=/out/.work
r=$work/root
t0=$(date +%s)
step() { echo ">> [$(( $(date +%s) - t0 )) s] $*"; }

. /tools/zynthian-kiosk.sh

step "build tools"
pacman -Sy --noconfirm --needed arch-install-scripts e2fsprogs dosfstools mtools util-linux qemu-img >/dev/null

# Left out of the image (GitHub's 2 GiB per release file; about 430 MB unpacked): man pages, info,
# docs, help, translations other than English. In the image's /etc/pacman.conf too, so that
# upgrades keep to it (remove the lines and reinstall a package to get them)
no_extract() {
	grep -q '^# arch-builds image-qemu' "$1" && return 0
	sed -i '/^#NoExtract/a\
# arch-builds image-qemu: no man pages, docs, translations (size; docs/qemu-image.md)\
NoExtract = usr/share/man/* usr/share/info/* usr/share/doc/* usr/share/gtk-doc/*\
NoExtract = usr/share/help/* !usr/share/help/C/* !usr/share/help/en*\
NoExtract = usr/share/locale/* !usr/share/locale/en* !usr/share/locale/locale.alias' "$1"
	grep -q '^# arch-builds image-qemu' "$1"
}

# pacman for the build: the container's configuration without docker's NoExtract block (it also
# leaves out the i18n sources locale-gen needs), ours instead, plus the arch-builds repository and
# its key
conf=$work/pacman.conf
awk '/^\[options\]/ { n++ } n < 2' /etc/pacman.conf >"$conf"
no_extract "$conf"
kiosk_repo_section "$conf"
pacman-key --init >/dev/null 2>&1
pacman-key --populate archlinux >/dev/null 2>&1
pacman-key --add /keys/arch-builds.asc >/dev/null 2>&1
pacman-key --lsign-key "$arch_builds_key" >/dev/null 2>&1

# The packages: Arch's base with the kernel (no linux-firmware: a VM), sshd, sudo, a few tools
# (rsync: zynthian-ui's sync_ui.sh), and the kiosk (the package zynthian-kiosk: tools/zynthian-kiosk.sh)
packages=(base linux mkinitcpio e2fsprogs dosfstools openssh sudo nano less bash-completion rsync
	"${kiosk_packages[@]}")
step "pacstrap (${#packages[@]} packages and their dependencies)"
mkdir -p "$r"
# -G: not the container's keyring (the image makes its own at the first boot); -c: the cache of
# the container (cache/pkg/image-qemu); the container's mirrorlist is copied
pacstrap -C "$conf" -G -c "$r" "${packages[@]}" >"$work/pacstrap.log" 2>&1 ||
	{ tail -n 40 "$work/pacstrap.log"; exit 1; }
grep -iE '^(error|warning)' "$work/pacstrap.log" | sort | uniq -c | sort -rn | head -n 20 || true

no_extract "$r/etc/pacman.conf"

# arch-builds' key as a pacman keyring (pacman-key --populate archlinux arch-builds at the first boot)
install -d "$r/usr/share/pacman/keyrings"
gpg --dearmor </keys/arch-builds.asc >"$r/usr/share/pacman/keyrings/arch-builds.gpg"
echo "$arch_builds_key:4:" >"$r/usr/share/pacman/keyrings/arch-builds-trusted"
: >"$r/usr/share/pacman/keyrings/arch-builds-revoked"

step "setup in the chroot (tools/image-qemu/setup.sh)"
ROOT_UUID=$(cat /proc/sys/kernel/random/uuid)
esp_id=$(od -An -N4 -tx4 /dev/urandom | tr -d ' ' | tr a-f A-F)
ESP_UUID=${esp_id:0:4}-${esp_id:4:4}
cp /tools/zynthian-kiosk.sh /tools/image-qemu/setup.sh "$r/root/"
arch-chroot "$r" env ROOT_UUID="$ROOT_UUID" ESP_UUID="$ESP_UUID" bash /root/setup.sh
rm -f "$r/root/zynthian-kiosk.sh" "$r/root/setup.sh"

step "cleaning up"
pacman --root "$r" -Q >"/out/$name.packages.txt"
# made at the first boot: machine id (empty: systemd's first boot), SSH host keys (sshdgenkeys),
# the pacman keyring (pacman-init.service)
: >"$r/etc/machine-id"
rm -f "$r"/etc/ssh/ssh_host_* "$r/var/lib/systemd/random-seed" "$r/var/lib/systemd/credential.secret"
rm -rf "$r/etc/pacman.d/gnupg" "$r"/var/lib/pacman/sync/* "$r"/var/cache/pacman/pkg/* "$r"/var/log/journal/* \
	"$r"/root/.bash_history "$r"/root/.gnupg "$r"/tmp/* "$r"/var/tmp/*
# arch-chroot bind-mounted the container's resolv.conf over it: resolved's stub
ln -sfn ../run/systemd/resolve/stub-resolv.conf "$r/etc/resolv.conf"
du -sh "$r" "$r/boot"

step "the disk: GPT, ESP (FAT32, $esp_mib MiB, /boot) + root (ext4, the rest of ${disk_gib} GiB)"
cd "$work"
rm -f esp.vfat root.ext4 disk.raw
# sectors: ESP from 1 MiB; root after it up to the backup GPT (34 sectors), 1 MiB aligned
total=$(( disk_gib * 1024 * 1024 * 2 ))
esp_start=2048 esp_size=$(( esp_mib * 2048 ))
root_start=$(( esp_start + esp_size ))
root_size=$(( (total - 34 - root_start) / 2048 * 2048 ))
mkfs.vfat -F 32 -n ESP -i "$esp_id" -C esp.vfat $(( esp_mib * 1024 )) >/dev/null
(cd "$r/boot" && mcopy -s -p -m -i "$work/esp.vfat" ./* ::/)
find "$r/boot" -mindepth 1 -delete
# not lazy: the inode tables and journal are written now (zeros: nothing in the qcow2), the guest
# has no ext4lazyinit work at the first boot
mkfs.ext4 -q -d "$r" -L root -U "$ROOT_UUID" -E lazy_itable_init=0,lazy_journal_init=0 \
	root.ext4 $(( root_size / 2048 ))M
truncate -s "${disk_gib}G" disk.raw
sfdisk -q disk.raw <<EOF
label: gpt
first-lba: 2048
start=$esp_start, size=$esp_size, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="ESP"
start=$root_start, size=$root_size, type=4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709, name="root"
EOF
dd if=esp.vfat of=disk.raw bs=1M seek=1 conv=notrunc,sparse status=none
dd if=root.ext4 of=disk.raw bs=1M seek=$(( root_start / 2048 )) conv=notrunc,sparse status=none
rm -f esp.vfat root.ext4
sfdisk -l disk.raw

step "qcow2 (zstd-compressed clusters)"
rm -f "/out/$name.qcow2"
qemu-img convert -c -O qcow2 -o compression_type=zstd disk.raw "/out/$name.qcow2"
rm -f disk.raw
qemu-img info "/out/$name.qcow2" | grep -E 'virtual size|disk size|compression'
(cd /out && sha256sum "$name.qcow2" >"$name.qcow2.sha256")
chown "$HOST_UID:$HOST_GID" /out/"$name".*
size=$(stat -c %s "/out/$name.qcow2")
step "$name.qcow2: $size bytes"
# GitHub's limit per release file
[ "$size" -lt $(( 2 * 1024 * 1024 * 1024 )) ] || { echo "error: $name.qcow2 is 2 GiB or more" >&2; exit 1; }
rm -rf "$work"
