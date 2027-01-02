#!/bin/bash
# Rebuild a repository release's database from the package files the release holds (CI's
# reindex.yml, by hand): for a database that lost entries (x86_64, 2027-01-02: a publication
# found no arch-builds.db.tar.gz and started a new one with its 13 packages). Builds nothing and
# deletes nothing.
#
#   ARCH_BUILDS_GPG_KEY=... GH_TOKEN=... tools/ci-reindex.sh [--repo NAME] ARCH
#
# Every *.pkg.tar.zst of the release (with its .sig) is downloaded; of each package name the
# newest version (pacman's vercmp; epoch, pkgver, pkgrel) goes into a new database (repo-add
# --sign, as tools/ci-publish.sh), the others are listed in NAME.superseded from now on (the next
# publication an hour later deletes them, as it does with replaced versions). The database, the
# files database, their signatures and NAME.superseded are uploaded; manifest.json stays (the plan
# adopts entries it lacks at the published version).
set -euo pipefail
. "$(dirname "$0")/lib.sh"
name='arch-builds'
[[ ${1:-} == --repo ]] && { name=$2; shift 2; }
[[ $name =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "repository name $name"
(($# == 1)) || die "usage: $0 [--repo NAME] ARCH"
arch=$1
repo=${GITHUB_REPOSITORY:-hjanetzek/arch-builds}
tag=$arch
[[ $name == arch-builds ]] || tag=$name-$arch
[[ -n ${ARCH_BUILDS_GPG_KEY:-} ]] || die "ARCH_BUILDS_GPG_KEY not set"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
gh release download "$tag" -R "$repo" -D "$work" -p '*.pkg.tar.zst' -p '*.pkg.tar.zst.sig'
shopt -s nullglob
pkgs=("$work"/*.pkg.tar.zst)
((${#pkgs[@]})) || die "release $tag: no package files"
echo ">> $tag: ${#pkgs[@]} package files" >&2

docker run --rm -v "$work:/work" -e ARCH_BUILDS_GPG_KEY -e KEY="$PUBLISHED_KEY" -e NAME="$name" \
	-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
	docker.io/archlinux/archlinux:latest bash -euc '
	GNUPGHOME=$(mktemp -d); export GNUPGHOME
	gpg --batch --quiet --import <<<"$ARCH_BUILDS_GPG_KEY"
	gpg --batch --list-secret-keys "$KEY" >/dev/null
	cd /work
	# the newest file of each package name
	declare -A best bestver
	for f in *.pkg.tar.zst; do
		info=$(tar --zstd -xOf "$f" .PKGINFO)
		n=$(sed -n "s/^pkgname = //p" <<<"$info")
		v=$(sed -n "s/^pkgver = //p" <<<"$info")
		if [[ -z ${best[$n]:-} ]] || (($(vercmp "$v" "${bestver[$n]}") > 0)); then
			best[$n]=$f bestver[$n]=$v
		fi
	done
	for f in *.pkg.tar.zst; do
		n=$(tar --zstd -xOf "$f" .PKGINFO | sed -n "s/^pkgname = //p")
		[[ ${best[$n]} == "$f" ]] || echo "$f" >> superseded.list
	done
	touch superseded.list
	echo ">> newest of ${#best[@]} package names; older files: $(wc -l < superseded.list)" >&2
	printf "%s\n" "${best[@]}" | sort > keep.list
	xargs -a keep.list repo-add --sign --key "$KEY" "$NAME.db.tar.gz"
	gpg --batch --quiet --verify "$NAME.db.tar.gz.sig" "$NAME.db.tar.gz"
	for f in "$NAME.db" "$NAME.files" "$NAME.db.sig" "$NAME.files.sig"; do
		cp --remove-destination "$(readlink -f "$f")" "$f"
	done
	chown -R "$HOST_UID:$HOST_GID" /work
'

now=$(date -u +%s)
{
	echo "# <unix time> <file>: unlisted since"
	while read -r f; do echo "$now $f"; echo "$now $f.sig"; done < "$work/superseded.list" | sort -k2
} > "$work/$name.superseded"
echo ">> database: $(tar -tzf "$work/$name.db.tar.gz" | grep -c '/desc$') entries" >&2
cd "$work"
gh release upload "$tag" -R "$repo" --clobber "$name.db" "$name.db.sig" \
	"$name.files" "$name.files.sig" "$name.db.tar.gz" "$name.db.tar.gz.sig" \
	"$name.files.tar.gz" "$name.files.tar.gz.sig" "$name.superseded"
echo ">> $tag: database rebuilt" >&2
