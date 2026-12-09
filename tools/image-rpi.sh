#!/bin/bash
# An Arch Linux ARM SD card image for a Raspberry Pi, from ALARM's Raspberry Pi root filesystem:
#
#   tools/image-rpi.sh DEVICE [--out DIR]
#
# DEVICE: a file tools/image-rpi/DEVICE.conf (raspberrypi-2). As tools/image-phone.sh, all in
# containers (no loop devices, no privileges):
# 1. rootfs (tools/image-rpi/rootfs.sh): ALARM's tarball for the board (cache/alarm/, md5 and
#    signature checked as in lib.sh) imported as arch-builds-rpi-<arch>:<date>; in it pacman -Syu
#    plus the image's packages (ALARM's linux-rpi kernel), LOCAL_PACKAGES from out/<arch>/
#    (pacman -U), the user with password and SSH keys, config.txt/cmdline.txt, overlays compiled
#    with dtc, services. Under qemu-user on an x86_64 host (slow: 20-40 min for armv7h).
# 2. assembly (tools/image-rpi/assemble.sh, x86_64 container): MBR, FAT32 boot + ext4 root
#    (mtools, mkfs.ext4 -d), xz.
# Output in --out (default out/images/DEVICE/): DEVICE.img, DEVICE.img.xz, packages.txt,
# kernel-config.txt (the kernel's debugging/tracing/module options), SHA256SUMS. Flashing: see
# docs/devices/DEVICE.md; this script flashes nothing.
#
# Environment: PASSWORD_FILE (the image user's password; default out/images/DEVICE/user-password.txt,
# made once: a random one), SSH_KEYS (public keys for the user; default ~/.ssh/id_ed25519.pub
# ~/.ssh/id_rsa.pub, those that exist).
set -euo pipefail
. "$(dirname "$0")/lib.sh"

device= out=
while (($#)); do
	case $1 in
	--out) out=$2; shift ;;
	-h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
	-*) die "unknown option $1" ;;
	*) [[ -z $device ]] || die "one DEVICE only"; device=$1 ;;
	esac
	shift
done
conf=$ROOT/tools/image-rpi/$device.conf
[[ -n $device && -f $conf ]] || die "usage: $0 DEVICE (tools/image-rpi/DEVICE.conf)"
. "$conf"
out=${out:-$ROOT/out/images/$device}
mkdir -p "$out" "$ROOT/cache/pkg/$ARCH" "$ROOT/cache/logs" "$ROOT/out/$ARCH"
out=$(cd "$out" && pwd)
PASSWORD_FILE=${PASSWORD_FILE:-$out/user-password.txt}
if [[ ! -s $PASSWORD_FILE ]]; then
	(umask 077; python3 -I -c 'import secrets; print(secrets.token_urlsafe(12))' > "$PASSWORD_FILE")
	echo ">> new password for the image's user: $PASSWORD_FILE" >&2
fi
in=$(mktemp -d "$ROOT/cache/image-in.XXXXXX")
c=arch-builds-image-$device-$$
trap 'docker rm -f "$c" >/dev/null 2>&1 || true; rm -rf "$in"' EXIT
cp "$PASSWORD_FILE" "$in/password"
cat ${SSH_KEYS:-$(ls ~/.ssh/id_ed25519.pub ~/.ssh/id_rsa.pub 2>/dev/null)} > "$in/authorized_keys" 2>/dev/null || true
# the MBR's disk identifier: root=PARTUUID=<id>-02 in cmdline.txt, fstab
disk_id=$(python3 -I -c 'import secrets; print("%08x" % secrets.randbits(32))')
{ cat "$conf"; echo "DEVICE=$device"; echo "DISK_ID=$disk_id"; } > "$in/device.conf"

# the base: ALARM's root filesystem as it comes, once a day
set_docker_arch_opts "$ARCH"
base=arch-builds-rpi-$ARCH:$(date +%Y%m%d)
if ! docker image inspect "$base" >/dev/null 2>&1; then
	tarball=$(fetch_alarm "$ARCH" "$TARBALL")
	echo ">> importing $tarball as $base" >&2
	docker import "${DOCKER_ARCH_OPTS[@]:0:2}" "$tarball" "$base" >/dev/null
	for old in $(docker images --format '{{.Repository}}:{{.Tag}}' "arch-builds-rpi-$ARCH"); do
		[[ $old == "$base" ]] || docker rmi "$old" >/dev/null || true
	done
fi

log=$ROOT/cache/logs/image-$device.log
echo ">> 1. root filesystem in $c ($ARCH${EMULATED:+, qemu-user}); log: $log" >&2
docker run --name "$c" "${DOCKER_ARCH_OPTS[@]}" \
	-v "$ROOT/cache/pkg/$ARCH:/var/cache/pacman/pkg" \
	-v "$ROOT/out/$ARCH:/repo:ro" \
	-v "$in:/in:ro" -v "$in/device.conf:/conf/device.conf:ro" \
	-v "$ROOT/tools/image-rpi:/image:ro" \
	-e EMULATED="$EMULATED" \
	"$base" /bin/bash /image/rootfs.sh 2>&1 | tee "$log"
[[ ${PIPESTATUS[0]} == 0 ]] || die "rootfs failed (log: $log)"

echo ">> 2. assembling the image in $out" >&2
ensure_image x86_64
docker export "$c" | docker run --rm -i --name "$c-assemble" \
	-v "$ROOT/cache/pkg/x86_64:/var/cache/pacman/pkg" \
	-v "$in/device.conf:/conf/device.conf:ro" -v "$ROOT/tools/image-rpi:/image:ro" -v "$out:/out" \
	-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" "$IMAGE" /image/assemble.sh 2>&1 | tee -a "$log"
[[ ${PIPESTATUS[1]} == 0 ]] || die "assembly failed (log: $log)"
echo ">> done: $out (disk identifier $disk_id)" >&2
