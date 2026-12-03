# shellcheck shell=bash
# Shared by tools/build.sh and tools/run.sh: the build image and the container's pacman setup.

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
UPSTREAM_IMAGE_x86_64=docker.io/archlinux/archlinux:latest

die() { echo "error: $*" >&2; exit 1; }

# The image builds start from: the official archlinux image plus base-devel and git, committed as
# arch-builds-<arch>:<date> once a day (pacman's downloads go to cache/pkg). Every build still
# starts a fresh container from it and runs pacman -Syu first. Older arch-builds-<arch> tags are
# removed.
ensure_image() {
	local arch=$1 tag
	tag=arch-builds-$arch:$(date +%Y%m%d)
	IMAGE=$tag
	docker image inspect "$tag" >/dev/null 2>&1 && return 0
	[[ $arch == x86_64 ]] || die "arch $arch: not supported yet (iteration 4)"
	echo ">> creating $tag from $UPSTREAM_IMAGE_x86_64" >&2
	docker pull -q "$UPSTREAM_IMAGE_x86_64" >/dev/null
	local c=arch-builds-image-$arch-$$
	docker rm -f "$c" >/dev/null 2>&1 || true
	docker run --name "$c" -v "$ROOT/cache/pkg/$arch:/var/cache/pacman/pkg" \
		"$UPSTREAM_IMAGE_x86_64" bash -euc '
			pacman -Syu --noconfirm --needed base-devel git
			rm -f /var/lib/pacman/sync/*' >&2
	docker commit "$c" "$tag" >/dev/null
	docker rm "$c" >/dev/null
	local old
	for old in $(docker images --format '{{.Repository}}:{{.Tag}}' "arch-builds-$arch"); do
		[[ $old == "$tag" ]] || docker rmi "$old" >/dev/null || true
	done
}

# Inside the container (as root): our local repository first, so its packages win over Arch's.
# The database may not exist yet (first build).
CONTAINER_PACMAN_SETUP='
if [[ -f /repo/arch-builds.db ]]; then
	sed -i "0,/^\[core\]/s//[arch-builds]\nSigLevel = Optional TrustAll\nServer = file:\/\/\/repo\n\n[core]/" /etc/pacman.conf
fi
pacman -Syu --noconfirm
'
