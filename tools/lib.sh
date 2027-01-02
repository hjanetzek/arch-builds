# shellcheck shell=bash
# Shared by tools/build.sh and tools/run.sh: the build image and the container's pacman setup.

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
UPSTREAM_IMAGE_x86_64=docker.io/archlinux/archlinux:latest

die() { echo "error: $*" >&2; exit 1; }

# Arch Linux ARM: the root filesystem tarballs (no official docker image), signed by the
# "Arch Linux ARM Build System" key (keys/archlinuxarm.asc).
ALARM_URL=http://os.archlinuxarm.org/os
# Direct mirrors, tried in order after it: the redirector sends to dead mirrors at times (2026-12-26:
# mi.us and de unreachable from GitHub's runners, zynthian-testing run 51996581232). Any of them is
# fine: the tarball is checked against ALARM's signing key, packages against pacman's keyring.
# ALARM_MIRRORS overrides the list (space separated hostnames).
ALARM_MIRRORS=${ALARM_MIRRORS:-fl.us.mirror.archlinuxarm.org de4.mirror.archlinuxarm.org dk.mirror.archlinuxarm.org ca.us.mirror.archlinuxarm.org}
ALARM_KEY=68B3537F39A313B3E574D06777193F152BDBE6A6

# docker's platform name and ALARM's tarball for an arch-builds architecture
docker_platform() {
	case $1 in
	x86_64) echo linux/amd64 ;;
	aarch64) echo linux/arm64 ;;
	armv7h) echo linux/arm/v7 ;;
	*) die "unknown arch $1" ;;
	esac
}
alarm_tarball() {
	case $1 in
	aarch64) echo ArchLinuxARM-aarch64-latest.tar.gz ;;
	armv7h) echo ArchLinuxARM-armv7-latest.tar.gz ;;
	*) die "no Arch Linux ARM tarball for $1" ;;
	esac
}

# DOCKER_ARCH_OPTS: the docker run options for an architecture: --platform, and where the host
# isn't that architecture and its qemu-user binfmt entry lacks the F flag (the interpreter isn't
# preloaded, so the container needs it at the registered path), the static qemu mounted there.
# EMULATED=1 when the container runs under qemu-user.
set_docker_arch_opts() {
	local arch=$1 qemu entry interp
	DOCKER_ARCH_OPTS=(--platform "$(docker_platform "$arch")")
	EMULATED=
	case $arch in
	x86_64) qemu=x86_64 ;;
	aarch64) qemu=aarch64 ;;
	armv7h) qemu=arm ;;
	esac
	case "$(uname -m):$arch" in
	x86_64:x86_64 | aarch64:aarch64) return 0 ;;
	esac
	# an arm64 machine running armv7h code natively (AArch32): nothing to do
	if [[ $(uname -m) == aarch64 && $arch == armv7h ]] && [[ ! -e /proc/sys/fs/binfmt_misc/qemu-arm ]]; then
		return 0
	fi
	EMULATED=1
	entry=/proc/sys/fs/binfmt_misc/qemu-$qemu
	[[ -e $entry ]] || die "arch $arch on a $(uname -m) host: no qemu-user binfmt entry ($entry)"
	grep -q '^flags:.*F' "$entry" && return 0
	interp=$(sed -n 's/^interpreter //p' "$entry")
	[[ -x $interp ]] || die "binfmt interpreter $interp missing"
	DOCKER_ARCH_OPTS+=(-v "$interp:$interp:ro")
}

# Download (if newer) and verify ALARM's root filesystem tarball into cache/alarm/; prints its path.
# TARBALL: another of ALARM's tarballs than the generic one (ArchLinuxARM-rpi-armv7-latest.tar.gz).
fetch_alarm() {
	local arch=$1 f dir keyring
	f=${2:-$(alarm_tarball "$arch")}
	dir=$ROOT/cache/alarm
	mkdir -p "$dir"
	echo ">> fetching $f" >&2
	# md5, signature and tarball from the same mirror (they can be out of step with each other);
	# the next mirror when one fails or doesn't match. All failing with a tarball and signature from
	# an earlier run (cache/alarm): that one, after the signature check below.
	local url ok= m urls=("$ALARM_URL")
	for m in $ALARM_MIRRORS; do urls+=("http://$m/os"); done
	for url in "${urls[@]}"; do
		curl -fsSL --connect-timeout 15 --retry 2 -R -o "$dir/$f.md5.new" "$url/$f.md5" &&
			curl -fsSL --connect-timeout 15 --retry 2 -R -o "$dir/$f.sig.new" "$url/$f.sig" &&
			if [[ -f $dir/$f ]] && (cd "$dir" && md5sum --quiet -c "$f.md5.new") 2>/dev/null; then
				true # the cached tarball is this mirror's
			else
				curl -fsSL --connect-timeout 15 --retry 2 -R -o "$dir/$f.new" "$url/$f" &&
					(cd "$dir" && sed "s/ $f\$/ $f.new/" "$f.md5.new" | md5sum --quiet -c -) &&
					mv "$dir/$f.new" "$dir/$f"
			fi && { mv "$dir/$f.md5.new" "$dir/$f.md5"; mv "$dir/$f.sig.new" "$dir/$f.sig"; ok=1; break; }
		echo ">> $url: failed or md5 mismatch, trying the next mirror" >&2
		rm -f "$dir/$f.new" "$dir/$f.md5.new" "$dir/$f.sig.new"
	done
	if [[ -z $ok ]]; then
		[[ -f $dir/$f && -f $dir/$f.sig ]] || die "$f: no mirror reachable ($ALARM_URL $ALARM_MIRRORS)"
		echo ">> no mirror reachable: the cached $f (its signature is checked)" >&2
	fi
	keyring=$(mktemp)
	gpg --dearmor <"$ROOT/keys/archlinuxarm.asc" >"$keyring"
	if ! gpgv --keyring "$keyring" "$dir/$f.sig" "$dir/$f" 2>&1 | grep -q "using RSA key $ALARM_KEY"; then
		rm -f "$keyring"
		die "$f: bad signature (expected key $ALARM_KEY)"
	fi
	rm -f "$keyring"
	echo "$dir/$f"
}

# The image builds start from, committed as arch-builds-<arch>:<date> once a day (pacman's
# downloads go to cache/pkg/<arch>): x86_64 the official archlinux image, aarch64/armv7h ALARM's
# root filesystem (docker import, keyring initialised), plus base-devel and git. Every build still
# starts a fresh container from it and runs pacman -Syu first. Older arch-builds-<arch> tags are
# removed. Sets IMAGE and DOCKER_ARCH_OPTS.
ensure_image() {
	local arch=$1 tag base setup
	tag=arch-builds-$arch:$(date +%Y%m%d)
	IMAGE=$tag
	set_docker_arch_opts "$arch"
	docker image inspect "$tag" >/dev/null 2>&1 && return 0
	# created here, not by docker's volume mount (that would make cache/ root's)
	mkdir -p "$ROOT/cache/pkg/$arch" "$ROOT/cache/src" "$ROOT/cache/logs"
	# pacman-key --init: the official image ships without a local master key, which
	# pacman-key --lsign-key needs (--published)
	setup='pacman -Syu --noconfirm --needed base-devel git'
	if [[ $arch == x86_64 ]]; then
		base=$UPSTREAM_IMAGE_x86_64
		setup='pacman-key --init
			'$setup
		echo ">> creating $tag from $base" >&2
		docker pull -q "${DOCKER_ARCH_OPTS[@]:0:2}" "$base" >/dev/null
	else
		local tarball
		tarball=$(fetch_alarm "$arch")
		base=arch-builds-import-$arch:$(date +%Y%m%d)
		echo ">> creating $tag from $tarball" >&2
		docker import "${DOCKER_ARCH_OPTS[@]:0:2}" "$tarball" "$base" >/dev/null
		# the kernel and firmware aren't needed in a build container. pacman's download sandbox:
		# its Landlock part fails in containers ("Operation not permitted" on GitHub's arm64
		# runners; qemu-user doesn't implement Landlock), so it's off, as in the official archlinux
		# image (DisableSandboxFilesystem); under qemu-user the syscall filter too.
		# pacman tries the next Server when one fails: the redirector first, then ALARM_MIRRORS
		local servers='' m
		for m in $ALARM_MIRRORS; do servers+='Server = http://'$m'/\$arch/\$repo'$'\n'; done
		setup='sed -i "s/^#\(DisableSandboxFilesystem\)/\1/" /etc/pacman.conf
			grep -q "^DisableSandboxFilesystem" /etc/pacman.conf
			printf "%s" "'"$servers"'" >> /etc/pacman.d/mirrorlist
			grep -c "^Server" /etc/pacman.d/mirrorlist
			pacman-key --init
			pacman-key --populate archlinuxarm
			pacman -Rdd --noconfirm $(pacman -Qq | grep -E "^linux-(aarch64|armv7|firmware)") || true
			'$setup
		[[ -z $EMULATED ]] || setup='sed -i "s/^#\(DisableSandboxSyscalls\)/\1/" /etc/pacman.conf
			'$setup
	fi
	local c=arch-builds-image-$arch-$$
	docker rm -f "$c" >/dev/null 2>&1 || true
	docker run --name "$c" "${DOCKER_ARCH_OPTS[@]}" -v "$ROOT/cache/pkg/$arch:/var/cache/pacman/pkg" \
		"$base" bash -euc "$setup"'
			rm -f /var/lib/pacman/sync/*' >&2
	docker commit "$c" "$tag" >/dev/null
	docker rm "$c" >/dev/null
	[[ $arch == x86_64 ]] || docker rmi "$base" >/dev/null || true
	local old
	for old in $(docker images --format '{{.Repository}}:{{.Tag}}' "arch-builds-$arch"); do
		[[ $old == "$tag" ]] || docker rmi "$old" >/dev/null || true
	done
}

# The published repository (GitHub release <arch>), signed with the CI key
PUBLISHED_URL='https://github.com/hjanetzek/arch-builds/releases/download/$arch'
PUBLISHED_KEY=42B659DCF79126CDDCA7F28A78B1BEB69719E799

# Inside the container (as root), with ARCH set: our local repository (out/<arch>/ mounted as
# /repo) first, so its packages win over Arch's, as [arch-builds-local] (pacman fetches
# <repo name>.db, hence the symlinks in /localrepo); with ARCH_BUILDS_PUBLISHED=1 the published
# repository as [arch-builds] after it (keys/ mounted as /keys); with ARCH_BUILDS_OVERLAY=NAME an
# overlay repository (the release NAME-<arch>, database NAME.db, the same key; e.g.
# supercollider-dev, docs/supercollider.md) between the two: local, [NAME], [arch-builds], [core].
# The local database may not exist yet (first build).
CONTAINER_PACMAN_SETUP='
if [[ -n ${ARCH_BUILDS_PUBLISHED:-}${ARCH_BUILDS_OVERLAY:-} ]]; then
	pacman-key --add /keys/arch-builds.asc
	pacman-key --lsign-key '$PUBLISHED_KEY'
fi
if [[ -n ${ARCH_BUILDS_PUBLISHED:-} ]]; then
	sed -i "0,/^\[core\]/s||[arch-builds]\nServer = '"${PUBLISHED_URL//\$arch/\$ARCH}"'\n\n[core]|" /etc/pacman.conf
fi
if [[ -n ${ARCH_BUILDS_OVERLAY:-} ]]; then
	sed -i "0,/^\[\(arch-builds\|core\)\]/s||[$ARCH_BUILDS_OVERLAY]\nServer = '"${PUBLISHED_URL%/*}"'/$ARCH_BUILDS_OVERLAY-$ARCH\n\n&|" /etc/pacman.conf
fi
if [[ -f /repo/arch-builds.db ]]; then
	mkdir -p /localrepo
	ln -sf /repo/*.pkg.tar.zst /localrepo/
	ln -sf /repo/arch-builds.db /localrepo/arch-builds-local.db
	[[ ! -e /repo/arch-builds.files ]] || ln -sf /repo/arch-builds.files /localrepo/arch-builds-local.files
	sed -i "0,/^\[\(arch-builds\|core\|${ARCH_BUILDS_OVERLAY:-core}\)\]/s||[arch-builds-local]\nSigLevel = Optional TrustAll\nServer = file:///localrepo\n\n&|" /etc/pacman.conf
fi
# retried: the published database can be unreachable for a moment while a publish replaces it
for try in 1 2 3 4 5; do
	pacman -Syu --noconfirm && break
	[[ $try != 5 ]] || exit 1
	echo ">> pacman -Syu failed, retrying in 20 s ($try/5)" >&2
	sleep 20
done
'
