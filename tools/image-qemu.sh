#!/bin/bash
# The public zynthian QEMU image (docs/qemu-image.md): Arch Linux x86_64 with zynthian's Qt UI in a
# cage kiosk, as a UEFI disk (GPT: ESP with systemd-boot + ext4 root), zstd-compressed qcow2 of 8G
# virtual size, from the published arch-builds repository and Arch's. No VM: built in one
# privileged archlinux container (pacstrap and arch-chroot need mounts), the disk assembled from
# files (mkfs.ext4 -d, mtools, sfdisk), no loop devices.
#
#   tools/image-qemu.sh [--out DIR]
#
# 1. tools/image-qemu/build.sh in the container: pacstrap (base, linux, openssh, sudo and the kiosk's
#    packages: tools/zynthian-kiosk.sh), tools/image-qemu/setup.sh in arch-chroot (the user, the
#    kiosk, network, the first-boot units), the initramfs without autodetect, the disk, the qcow2
# 2. output in --out (default out/images/zynthian-qemu/): zynthian-arch-amd64.qcow2,
#    zynthian-arch-amd64.packages.txt (pacman -Q), zynthian-arch-amd64.qcow2.sha256
#
# CI: .github/workflows/zynthian-image.yml (weekly and after zynthian-release.yml). Pacman's
# downloads go to cache/pkg/image-qemu (its own: the
# builds' cache/pkg/x86_64 may hold local rebuilds under the published file names).
set -euo pipefail
. "$(dirname "$0")/lib.sh"

out=
while (($#)); do
	case $1 in
	--out) out=$2; shift ;;
	-h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
	*) die "unknown argument $1" ;;
	esac
	shift
done
out=${out:-$ROOT/out/images/zynthian-qemu}
mkdir -p "$out" "$ROOT/cache/pkg/image-qemu"
out=$(cd "$out" && pwd)
c=arch-builds-image-qemu-$$
trap 'docker rm -f "$c" >/dev/null 2>&1 || true' EXIT
docker pull -q "$UPSTREAM_IMAGE_x86_64" >/dev/null
# the work directory (root filesystem, disk) inside the output directory: a volume, not the
# container's overlay (pacstrap into overlayfs is slow, and docker's disk may be small)
work=$out/.work
rm -rf "$work" 2>/dev/null || docker run --rm -v "$out:/out" "$UPSTREAM_IMAGE_x86_64" rm -rf /out/.work
mkdir -p "$work"
t0=$(date +%s)
docker run --rm --name "$c" --privileged \
	-v "$ROOT/cache/pkg/image-qemu:/var/cache/pacman/pkg" \
	-v "$ROOT/tools:/tools:ro" -v "$ROOT/keys:/keys:ro" -v "$out:/out" \
	-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
	"$UPSTREAM_IMAGE_x86_64" /bin/bash /tools/image-qemu/build.sh
echo ">> done in $(( $(date +%s) - t0 )) s: $out" >&2
ls -la "$out" >&2
