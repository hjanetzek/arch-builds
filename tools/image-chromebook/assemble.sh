#!/bin/bash
# tools/image-chromebook.sh's second step, as root in a container of the image's own root
# filesystem, that root filesystem as a tar on stdin: the USB stick image. GPT (as cgpt and
# depthcharge expect it), 1: KERN-A and 2: KERN-B (ChromeOS kernel, KERN_MB each, the kpart that
# kukui-kpart built for ROOT_PARTUUID in both; A priority 2, B priority 1, both successful=1),
# 3: root (ext4, type root-arm64, PARTUUID ROOT_PARTUUID, label ROOT_LABEL). /conf/device.conf,
# output in /out: arch-<device>-usb.img.zst, vmlinux.kpart, arch-<device>-usb.packages.txt,
# SHA256SUMS.
set -euo pipefail
. /conf/device.conf
t0=$(date +%s)
step() { echo ">> [$(( $(date +%s) - t0 )) s] $*"; }
name=arch-$DEVICE-usb
# the work directory on the output volume, not the container's overlay (CI's disk)
w=/out/.work
rm -rf $w
mkdir -p $w/r
tar -x -C $w/r --numeric-owner -f -
step "root filesystem unpacked: $(du -sm $w/r | cut -f1) MiB"
# the build's mount points and docker's files (bind mounts: empty in the export)
rm -rf $w/r/.dockerenv $w/r/in $w/r/conf $w/r/image $w/r/repo $w/r/keys $w/r/localrepo
echo "$HOSTNAME" > $w/r/etc/hostname
printf '127.0.0.1\tlocalhost\n::1\t\tlocalhost\n127.0.1.1\t%s\n' "$HOSTNAME" > $w/r/etc/hosts
ln -sf ../run/systemd/resolve/stub-resolv.conf $w/r/etc/resolv.conf
# first boot: a machine id, SSH host keys and pacman's keyring of its own (pacman-init.service)
: > $w/r/etc/machine-id
rm -rf $w/r/etc/pacman.d/gnupg
rm -f $w/r/etc/ssh/ssh_host_* $w/r/var/lib/systemd/random-seed $w/r/var/lib/systemd/credential.secret
rm -rf $w/r/var/cache/pacman/pkg/* $w/r/var/lib/pacman/sync/* $w/r/var/log/journal/* $w/r/tmp/* \
	$w/r/var/tmp/* $w/r/root/.bash_history
[ "$(cat $w/r/var/lib/arch-builds-image/root-partuuid)" = "$ROOT_PARTUUID" ] ||
	{ echo "the root filesystem was made for another PARTUUID"; exit 1; }
cp $w/r/boot/vmlinux.kpart $w/kpart
cp $w/r/var/lib/arch-builds-image/packages.txt /out/$name.packages.txt

# the kpart: signed, its command line names the root
vbutil_kernel --verify $w/kpart --verbose > $w/kpart.txt
grep -iE 'config|root=' $w/kpart.txt | head -n 4
grep -q "root=PARTUUID=$ROOT_PARTUUID " $w/kpart.txt ||
	{ echo "kpart: root=PARTUUID=$ROOT_PARTUUID missing"; cat $w/kpart.txt; exit 1; }
kb=$(stat -c %s $w/kpart)
(( kb <= KERN_MB * 1024 * 1024 )) || { echo "kpart ($kb bytes) > $KERN_MB MiB"; exit 1; }

# sizes in 512-byte sectors; the first partition at 4 MiB as on ChromeOS/Nura disks
kern=$(( KERN_MB * 2048 ))
a=8192
b=$(( a + kern ))
rs=$(( b + kern ))
rootmb=$(( $(du -sm $w/r | cut -f1) * 12 / 10 + FREE_MB ))
rootsec=$(( rootmb * 2048 ))
total=$(( rs + rootsec + 2048 ))

step "the disk: KERN-A, KERN-B ($KERN_MB MiB each), root ($rootmb MiB)"
img=$w/$name.img
truncate -s $(( total * 512 )) $img
sfdisk -q $img <<EOT
label: gpt
first-lba: 2048
start=$a, size=$kern, type=FE3A2A5D-4F32-41A7-B725-ACCC3285A309, name="KERN-A"
start=$b, size=$kern, type=FE3A2A5D-4F32-41A7-B725-ACCC3285A309, name="KERN-B"
start=$rs, size=$rootsec, type=B921B045-1DF0-41C3-AF44-4C6F280D3FAE, name="$ROOT_LABEL", uuid=$ROOT_PARTUUID
EOT
cgpt add -i 1 -P 2 -T 0 -S 1 $img
cgpt add -i 2 -P 1 -T 0 -S 1 $img
dd if=$w/kpart of=$img bs=512 seek=$a conv=notrunc status=none
dd if=$w/kpart of=$img bs=512 seek=$b conv=notrunc status=none
# the root file system written straight into its partition (no separate file: CI's disk)
mkfs.ext4 -q -d $w/r -L "$ROOT_LABEL" -U "$(cat /proc/sys/kernel/random/uuid)" \
	-E offset=$(( rs * 512 )),lazy_itable_init=0,lazy_journal_init=0 $img "${rootmb}M"
rm -rf $w/r
cgpt show $img
sfdisk -l $img
# the kernel partitions and the root's PARTUUID read back
for s in $a $b; do
	cmp -n "$kb" $w/kpart <(dd if=$img bs=512 skip=$s count=$(( (kb + 511) / 512 )) status=none)
done
grep -qix "$ROOT_PARTUUID" <<<"$(sfdisk --part-uuid $img 3)"

step "zstd"
zstd -q -T0 -19 --long=27 -f $img -o /out/$name.img.zst
cp $w/kpart /out/vmlinux.kpart
rm -rf $w
cd /out
sha256sum $name.img.zst vmlinux.kpart $name.packages.txt > SHA256SUMS
echo "image: $(( total * 512 )) bytes raw ($(( total / 2048 )) MiB), $(stat -c %s $name.img.zst) bytes zstd"
chown "$HOST_UID:$HOST_GID" /out/*
