#!/bin/bash
# An Arch Linux ARM image for an ARM Chromebook's USB stick (depthcharge, developer mode, Ctrl+U):
#
#   tools/image-chromebook.sh DEVICE [--local] [--packages "extra packages"] [--out DIR]
#
# DEVICE: a file tools/image-chromebook/DEVICE.conf (google-kukui: the Lenovo IdeaPad Duet,
# docs/devices/google-kukui.md). Steps, all in containers (no loop devices, no privileges):
# 1. rootfs (tools/image-chromebook/rootfs.sh): ALARM's root filesystem tarball (cache/alarm/,
#    checked as in lib.sh) imported as arch-builds-phone-<arch>:<date> (shared with
#    image-phone.sh), in it [arch-builds] (--local: out/<arch>/ first), the device package and the
#    rest of PACKAGES, the user, the services, fstab with root=PARTUUID, and the signed kpart for
#    that PARTUUID (kukui-kpart build). Native on an arm64 machine (CI), qemu-user elsewhere (slow).
# 2. assembly (tools/image-chromebook/assemble.sh, in a container of the root filesystem itself:
#    it has cgpt, vbutil_kernel, mkfs.ext4, sfdisk): a GPT disk with KERN-A and KERN-B (the same
#    kpart in both: A priority 2, B priority 1, both successful) and the root partition (ext4, type
#    root-arm64, the PARTUUID of the kpart's command line), compressed with zstd.
# Output in --out (default out/images/DEVICE/): arch-DEVICE-usb.img.zst, vmlinux.kpart,
# arch-DEVICE-usb.packages.txt, SHA256SUMS. This script writes no disk.
#
# Environment: SSH_KEYS (files with public keys for the user; default ~/.ssh/id_ed25519.pub
# ~/.ssh/id_rsa.pub, those that exist; CI: the repository owner's GitHub keys), IMAGE_USER (default
# jeff), PASSWORD (the user's password, default raspberry as zynthian's images: console, sudo and
# webconf; SSH takes keys only).
set -euo pipefail
. "$(dirname "$0")/lib.sh"

device= local= extra= out=
while (($#)); do
	case $1 in
	--local) local=1 ;;
	--packages) extra=$2; shift ;;
	--out) out=$2; shift ;;
	-h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
	-*) die "unknown option $1" ;;
	*) [[ -z $device ]] || die "one DEVICE only"; device=$1 ;;
	esac
	shift
done
conf=$ROOT/tools/image-chromebook/$device.conf
[[ -n $device && -f $conf ]] || die "usage: $0 DEVICE (tools/image-chromebook/DEVICE.conf)"
. "$conf"
out=${out:-$ROOT/out/images/$device}
mkdir -p "$out" "$ROOT/cache/pkg/$ARCH" "$ROOT/cache/logs" "$ROOT/out/$ARCH"
out=$(cd "$out" && pwd)
in=$(mktemp -d "$ROOT/cache/image-in.XXXXXX")
c=arch-builds-image-$device-$$
trap 'docker rm -f "$c" "$c-assemble" >/dev/null 2>&1 || true; docker rmi "$c" >/dev/null 2>&1 || true; rm -rf "$in"' EXIT
printf '%s\n' "${PASSWORD:-raspberry}" > "$in/password"
# shellcheck disable=SC2086 # a list of files
cat ${SSH_KEYS:-$(ls ~/.ssh/id_ed25519.pub ~/.ssh/id_rsa.pub 2>/dev/null)} > "$in/authorized_keys" 2>/dev/null || true
[[ -s $in/authorized_keys ]] || echo ">> warning: no SSH keys for the image's user (SSH_KEYS)" >&2
root_partuuid=$(python3 -I -c 'import uuid; print(uuid.uuid4())')
{
	cat "$conf"
	echo "DEVICE=$device"
	echo "PACKAGES=\"\$PACKAGES $extra\""
	echo "IMAGE_USER=${IMAGE_USER:-jeff}"
	echo "ROOT_PARTUUID=$root_partuuid"
} > "$in/device.conf"

# the base: ALARM's root filesystem as it comes, once a day (the same image as image-phone.sh's)
set_docker_arch_opts "$ARCH"
base=arch-builds-phone-$ARCH:$(date +%Y%m%d)
if ! docker image inspect "$base" >/dev/null 2>&1; then
	tarball=$(fetch_alarm "$ARCH")
	echo ">> importing $tarball as $base" >&2
	docker import "${DOCKER_ARCH_OPTS[@]:0:2}" "$tarball" "$base" >/dev/null
	for old in $(docker images --format '{{.Repository}}:{{.Tag}}' "arch-builds-phone-$ARCH"); do
		[[ $old == "$base" ]] || docker rmi "$old" >/dev/null || true
	done
fi

log=$ROOT/cache/logs/image-$device.log
echo ">> 1. root filesystem in $c ($ARCH${EMULATED:+, qemu-user}); log: $log" >&2
docker run --name "$c" "${DOCKER_ARCH_OPTS[@]}" \
	-v "$ROOT/cache/pkg/$ARCH:/var/cache/pacman/pkg" \
	-v "$ROOT/out/$ARCH:/repo:ro" -v "$ROOT/keys:/keys:ro" \
	-v "$in:/in:ro" -v "$in/device.conf:/conf/device.conf:ro" \
	-v "$ROOT/tools/image-chromebook:/image:ro" \
	-e LOCAL="$local" -e EMULATED="$EMULATED" \
	"$base" /bin/bash /image/rootfs.sh 2>&1 | tee "$log"
[[ ${PIPESTATUS[0]} == 0 ]] || die "rootfs failed (log: $log)"

echo ">> 2. assembling the image in $out" >&2
# the root filesystem as a tar (the image's content) into a container of that same root filesystem
# (its tools: sfdisk, mkfs.ext4, cgpt, vbutil_kernel, zstd)
docker commit "$c" "$c" >/dev/null
docker export "$c" | docker run --rm -i --name "$c-assemble" "${DOCKER_ARCH_OPTS[@]}" \
	-v "$ROOT/tools/image-chromebook:/image:ro" -v "$in/device.conf:/conf/device.conf:ro" -v "$out:/out" \
	-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" "$c" /bin/bash /image/assemble.sh 2>&1 | tee -a "$log"
[[ ${PIPESTATUS[1]} == 0 ]] || die "assembly failed (log: $log)"
echo ">> done: $out" >&2
ls -la "$out" >&2
