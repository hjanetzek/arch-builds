#!/bin/bash
# Build one PKGBUILD directory in a fresh Arch Linux container, never on the host.
#
#   tools/build.sh PKGDIR [--arch x86_64] [--cflags "..."] [--nocheck] [--jobs N] [--published]
#                  [--overlay NAME]
#
# --arch aarch64 (or armv7h) builds in an Arch Linux ARM container: natively on an arm64 machine,
# under qemu-user elsewhere (lib.sh). --published adds the published repository (the GitHub release
# <arch>) after the local one, for dependencies built earlier (CI). --overlay NAME adds the overlay
# repository NAME (the release NAME-<arch>, e.g. supercollider-dev) between the local and the
# published one, so that its packages win over the main repository's (lib.sh).
# The container (arch-builds-build-<pkgname>-<pid>, removed afterwards) starts from
# arch-builds-<arch>:<date> (lib.sh: the official archlinux image plus base-devel), installs our
# makepkg.conf fragment (conf/makepkg-<arch>.conf), adds out/<arch>/ as the [arch-builds]
# repository before [core], and runs makepkg --syncdeps --cleanbuild as an unprivileged user with
# the host user's uid (so out/ and cache/src/ stay owned by the host user). The packages are copied
# to out/<arch>/ and added to out/<arch>/arch-builds.db.tar.gz (repo-add -R: the older version's
# file is removed). Sources are cached in cache/src/ (SRCDEST), pacman's downloads in
# cache/pkg/<arch>/ (owned by the container's root/alpm: clean it from a container). The log goes
# to cache/logs/<pkgname>.log.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

arch=x86_64 cflags= nocheck= jobs= pkgdir= published= overlay=
while (($#)); do
	case $1 in
	--arch) arch=$2; shift ;;
	--cflags) cflags=$2; shift ;;
	--nocheck) nocheck=--nocheck ;;
	--jobs) jobs=$2; shift ;;
	--published) published=1 ;;
	--overlay) overlay=$2; shift ;;
	-h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
	-*) die "unknown option $1" ;;
	*) [[ -z $pkgdir ]] || die "one PKGDIR only"; pkgdir=$1 ;;
	esac
	shift
done
[[ -z $overlay || $overlay =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "overlay name $overlay"
[[ -n $pkgdir && -f $pkgdir/PKGBUILD ]] || die "usage: $0 PKGDIR (a directory with a PKGBUILD)"
pkgdir=$(cd "$pkgdir" && pwd)
name=$(basename "$pkgdir")

mkdir -p "$ROOT/out/$arch" "$ROOT/cache/src" "$ROOT/cache/pkg/$arch" "$ROOT/cache/logs"
ensure_image "$arch"

c=arch-builds-build-$name-$$
trap 'docker rm -f "$c" >/dev/null 2>&1 || true' EXIT
echo ">> building $name ($arch) in $c from $IMAGE; log: cache/logs/$name.log" >&2

docker run --rm --name "$c" "${DOCKER_ARCH_OPTS[@]}" \
	-v "$pkgdir:/build/src:ro" \
	-v "$ROOT/out/$arch:/repo" \
	-v "$ROOT/cache/src:/srcdest" \
	-v "$ROOT/cache/pkg/$arch:/var/cache/pacman/pkg" \
	-v "$ROOT/conf:/conf:ro" \
	-v "$ROOT/keys:/keys:ro" \
	-e ARCH_BUILDS_PUBLISHED="$published" -e ARCH_BUILDS_OVERLAY="$overlay" \
	--ulimit nofile=1024:524288 \
	-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
	-e ARCH_BUILDS_CFLAGS="$cflags" -e ARCH_BUILDS_JOBS="$jobs" -e NOCHECK="$nocheck" \
	-e ARCH="$arch" -e EMULATED="$EMULATED" \
	"$IMAGE" bash -euc "$CONTAINER_PACMAN_SETUP"'
		install -m644 /conf/makepkg-$ARCH.conf /etc/makepkg.conf.d/arch-builds.conf
		# ALARM root filesystems come with the user alarm (uid/gid 1000)
		userdel -r alarm >/dev/null 2>&1 || true
		groupadd -g "$HOST_GID" builder
		useradd -m -u "$HOST_UID" -g builder builder
		echo "builder ALL=(ALL) NOPASSWD: /usr/bin/pacman" > /etc/sudoers.d/builder
		cp -r /build/src /home/builder/pkg
		mkdir /home/builder/out
		chown -R builder:builder /home/builder
		cd /home/builder/pkg
		# under qemu-user the binfmt entry has no C flag: setuid sudo inside makepkg --syncdeps
		# fails ("effective uid is not 0"), so the dependencies are installed as root first
		if [[ -n $EMULATED ]]; then
			deps=$(bash -c ". ./PKGBUILD; printf \"%s\\n\" \"\${depends[@]}\" \"\${makedepends[@]}\" \"\${checkdepends[@]}\"" | sed "/^$/d")
			[[ -z $deps ]] || pacman -S --noconfirm --needed --asdeps $deps
		fi
		sudo -u builder env SRCDEST=/srcdest PKGDEST=/home/builder/out \
			ARCH_BUILDS_CFLAGS="$ARCH_BUILDS_CFLAGS" ARCH_BUILDS_JOBS="$ARCH_BUILDS_JOBS" \
			makepkg --syncdeps --noconfirm --cleanbuild --noprogressbar $NOCHECK
		cd /home/builder/out
		# namcap: a report only (missing runtime dependencies, licences), never a failure
		if pacman -S --noconfirm --needed namcap >/dev/null 2>&1; then
			namcap -i *.pkg.tar.zst 2>&1 | grep -E " [EW]: " | sed "s/^/namcap: /" || true
		fi
		sudo -u builder cp -v -- *.pkg.tar.zst /repo/
		cd /repo
		for f in /home/builder/out/*.pkg.tar.zst; do
			sudo -u builder repo-add -q -R arch-builds.db.tar.gz "${f##*/}"
		done
	' 2>&1 | tee "$ROOT/cache/logs/$name.log"
