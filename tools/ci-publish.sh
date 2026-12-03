#!/bin/bash
# Publish built packages to the repository release ARCH (CI's publish job): sign each package
# (.sig) and the database (repo-add --sign) with the CI key, upload them, and remove the assets of
# the versions they replace.
#
#   ARCH_BUILDS_GPG_KEY=... GH_TOKEN=... tools/ci-publish.sh ARCH DIR
#
# DIR holds the new *.pkg.tar.zst. The release (tag ARCH) is created if it doesn't exist. The
# release's manifest.json (recipe hashes per pkgbase, tools/ci-plan.py --plan) gets the new
# packages' entries (from this checkout's recipes: run it at the commit that was built). Signing
# and repo-add run in an archlinux container, with the key in a temporary GNUPGHOME there. The
# repository: arch-builds.db (+ .sig) and arch-builds.files (+ .sig) as plain files (release
# assets can't be symlinks; the .tar.gz names too, as repo-add writes them), the packages and
# their .sig files.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

(($# == 2)) || die "usage: $0 ARCH DIR"
arch=$1
new=$(cd "$2" && pwd)
repo=${GITHUB_REPOSITORY:-hjanetzek/arch-builds}
[[ -n ${ARCH_BUILDS_GPG_KEY:-} ]] || die "ARCH_BUILDS_GPG_KEY not set"

shopt -s nullglob
pkgs=("$new"/*.pkg.tar.zst)
((${#pkgs[@]})) || { echo "nothing to publish for $arch"; exit 0; }
for f in "${pkgs[@]}"; do
	# GitHub renames assets with other characters (an epoch's ":", ...): pacman wouldn't find them
	[[ ${f##*/} =~ ^[A-Za-z0-9._-]+$ ]] || die "${f##*/}: a name GitHub would change"
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if gh release view "$arch" -R "$repo" >/dev/null 2>&1; then
	gh release download "$arch" -R "$repo" -D "$work" \
		-p arch-builds.db.tar.gz -p arch-builds.files.tar.gz
	gh release download "$arch" -R "$repo" -D "$work" -p manifest.json 2>/dev/null || true
else
	echo ">> creating release $arch" >&2
	gh release create "$arch" -R "$repo" --latest=false --title "arch-builds $arch" --notes "$(cat <<NOTES
The arch-builds pacman repository for $arch (packages, database, signatures), updated by CI.

\`\`\`
curl -fsSLO https://raw.githubusercontent.com/$repo/main/keys/arch-builds.asc
pacman-key --init    # only where there's no local master key yet (e.g. the archlinux docker image)
pacman-key --add arch-builds.asc
pacman-key --lsign-key $PUBLISHED_KEY
\`\`\`

/etc/pacman.conf:

\`\`\`
[arch-builds]
Server = https://github.com/$repo/releases/download/\$arch
\`\`\`
NOTES
)"
fi
cp "${pkgs[@]}" "$work/"

docker run --rm -v "$work:/work" -e ARCH_BUILDS_GPG_KEY -e KEY="$PUBLISHED_KEY" \
	-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" docker.io/archlinux/archlinux:latest bash -euc '
	GNUPGHOME=$(mktemp -d); export GNUPGHOME
	gpg --batch --quiet --import <<<"$ARCH_BUILDS_GPG_KEY"
	gpg --batch --list-secret-keys "$KEY" >/dev/null
	cd /work
	for f in *.pkg.tar.zst; do
		gpg --batch --yes --detach-sign --no-armor -u "$KEY" "$f"
	done
	repo-add --sign --key "$KEY" arch-builds.db.tar.gz *.pkg.tar.zst
	gpg --batch --quiet --verify arch-builds.db.tar.gz.sig arch-builds.db.tar.gz
	for f in arch-builds.db arch-builds.files arch-builds.db.sig arch-builds.files.sig; do
		cp --remove-destination "$(readlink -f "$f")" "$f"
	done
	chown -R "$HOST_UID:$HOST_GID" /work
'

# the package name of a package file name (name-pkgver-pkgrel-arch.pkg.tar.zst[.sig])
pkgname_of() { local n=${1%.sig}; n=${n%.pkg.tar.zst}; n=${n%-*}; n=${n%-*}; echo "${n%-*}"; }

declare -A newfile newname
for f in "${pkgs[@]}"; do
	f=${f##*/}
	newfile[$f]=1 newfile[$f.sig]=1 newname[$(pkgname_of "$f")]=1
done
obsolete=()
while read -r a; do
	[[ $a == *.pkg.tar.zst || $a == *.pkg.tar.zst.sig ]] || continue
	[[ -n ${newname[$(pkgname_of "$a")]:-} && -z ${newfile[$a]:-} ]] && obsolete+=("$a")
done < <(gh release view "$arch" -R "$repo" --json assets --jq '.assets[].name')

# the manifest: the built pkgbases' recipe hashes (and adopted entries), against the new database
bases=()
for f in "${pkgs[@]}"; do
	bases+=("$(tar --zstd -xOf "$f" .PKGINFO | sed -n 's/^pkgbase = //p')")
done
"$ROOT/tools/ci-plan.py" --update-manifest "$work/manifest.json.new" --arch "$arch" \
	--db "$work/arch-builds.db" --manifest "$work/manifest.json" $(printf '%s\n' "${bases[@]}" | sort -u)
mv "$work/manifest.json.new" "$work/manifest.json"

cd "$work"
# packages first, then the database that lists them, then the old versions' files
gh release upload "$arch" -R "$repo" --clobber ./*.pkg.tar.zst ./*.pkg.tar.zst.sig
gh release upload "$arch" -R "$repo" --clobber arch-builds.db arch-builds.db.sig \
	arch-builds.files arch-builds.files.sig arch-builds.db.tar.gz arch-builds.db.tar.gz.sig \
	arch-builds.files.tar.gz arch-builds.files.tar.gz.sig manifest.json
for a in "${obsolete[@]}"; do
	echo ">> removing the replaced $a" >&2
	gh release delete-asset "$arch" "$a" -R "$repo" -y
done
echo ">> published to release $arch:" >&2
printf '  %s\n' "${!newfile[@]}" | sort >&2
