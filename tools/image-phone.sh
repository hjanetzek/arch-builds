#!/bin/bash
# An Arch Linux ARM image for a phone, the way pmbootstrap install makes one for postmarketOS:
#
#   tools/image-phone.sh DEVICE [--local] [--packages "extra packages"] [--out DIR]
#
# DEVICE: a file tools/image-phone/DEVICE.conf (xiaomi-hermes). Steps, all in containers (no loop
# devices, no privileges):
# 1. rootfs (tools/image-phone/rootfs.sh): ALARM's root filesystem tarball (cache/alarm/, checked
#    as in lib.sh) imported as arch-builds-phone-<arch>:<date>, in it the [arch-builds] repository
#    (the published releases; --local: out/<arch>/ first, for packages not published yet), the
#    device package (kernel, mkinitfs, boot-deploy, ...), the user with password and SSH keys,
#    the services; then mkinitfs once: /boot/{initramfs,initramfs-extra,boot.img}. Under qemu-user
#    on an x86_64 host (slow: 10-30 min).
# 2. assembly (tools/image-phone/assemble.sh, x86_64 container): boot (ext2, pmOS_boot) and root
#    (ext4, pmOS_root) in a msdos-labelled image for the Android partition, plus its sparse
#    image and LK-sized pieces (tools/sparse-raw-split.py).
# Output in --out (default out/images/DEVICE/): boot.img, DEVICE.img (raw), DEVICE-sparse.img,
# DEVICE-raw.NN.img (fastboot flash PARTITION, in order), packages.txt, SHA256SUMS. Flashing: see
# docs/devices/DEVICE.md; this script flashes nothing.
#
# Environment: PASSWORD_FILE (the image user's password; default out/images/DEVICE/user-password.txt,
# made once: a random one), SSH_KEYS (public keys for the user; default ~/.ssh/id_ed25519.pub
# ~/.ssh/id_rsa.pub, those that exist), IMAGE_USER (default user).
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
conf=$ROOT/tools/image-phone/$device.conf
[[ -n $device && -f $conf ]] || die "usage: $0 DEVICE (tools/image-phone/DEVICE.conf)"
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
{ cat "$conf"; echo "DEVICE=$device"; echo "PACKAGES=\"\$PACKAGES $extra\""; echo "IMAGE_USER=${IMAGE_USER:-user}"; } > "$in/device.conf"

# the base: ALARM's root filesystem as it comes, once a day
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
	-v "$ROOT/tools/image-phone:/image:ro" \
	-e LOCAL="$local" -e EMULATED="$EMULATED" \
	"$base" /bin/bash /image/rootfs.sh 2>&1 | tee "$log"
[[ ${PIPESTATUS[0]} == 0 ]] || die "rootfs failed (log: $log)"

echo ">> 2. assembling the image in $out" >&2
ensure_image x86_64
docker export "$c" | docker run --rm -i --name "$c-assemble" \
	-v "$ROOT/cache/pkg/x86_64:/var/cache/pacman/pkg" \
	-v "$ROOT/tools:/tools:ro" -v "$in/device.conf:/conf/device.conf:ro" -v "$out:/out" \
	-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" "$IMAGE" /tools/image-phone/assemble.sh 2>&1 | tee -a "$log"
[[ ${PIPESTATUS[1]} == 0 ]] || die "assembly failed (log: $log)"

# the boot image's command line, against the bootloader's limit
cmd=$(python3 -I -c 'import sys; d=open(sys.argv[1],"rb").read(); assert d[:8]==b"ANDROID!"; print(d[64:576].split(b"\0")[0].decode())' "$out/boot.img")
echo ">> boot.img command line (${#cmd} characters): $cmd" >&2
if [[ -n ${CMDLINE_MAX:-} ]] && (( ${#cmd} > CMDLINE_MAX )); then
	die "boot.img's command line is longer than $CMDLINE_MAX characters: don't flash it"
fi
echo ">> done: $out" >&2
