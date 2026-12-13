#!/bin/bash
# Take the port patch series of nura-builds' zynthian-ui-<branch> (upstream zynthian-ui with the
# port's patches, aports/zynthian-upstream/zynthian-ui-<branch>) into pkgs/zynthian/zynthian-ui-<branch>,
# so both build the same upstream commit with the same patches: copies the *.patch files (the old
# ones go), and rewrites the PKGBUILD's block between the "zynthian-upstream-sync" markers
# (_nura_commit, _commit, pkgver, the patch list and checksums, the tarball's checksum), all taken
# from the APKBUILD; pkgrel: 1 for a new pkgver, one up when only the series changed.
#
#   tools/zynthian-upstream-sync.sh [--branch tomita] [--ref REF] [NURA_BUILDS]
#   tools/zynthian-upstream-sync.sh [--branch tomita] --fetch COMMIT
#
#   NURA_BUILDS  a nura-builds checkout (default: ../nura-builds next to arch-builds); the recipe is
#                read from its commit REF (default HEAD; git archive, so uncommitted changes don't
#                count); recorded is the last commit at or before REF that changed the recipe
#   --fetch      the recipe from a pushed nura-builds commit on GitHub (hjanetzek/nura-builds)
#   --path       the recipe's directory in nura-builds (default aports/zynthian-upstream/zynthian-ui-BRANCH)
#
# Prints what changed. Needs git, curl, tar, sha512sum.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)

branch=tomita ref=HEAD fetch= src= path=
while (($#)); do
	case $1 in
	--branch) branch=$2; shift ;;
	--ref) ref=$2; shift ;;
	--fetch) fetch=$2; shift ;;
	--path) path=$2; shift ;;
	-h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
	-*) echo "unknown option $1" >&2; exit 2 ;;
	*) src=$1 ;;
	esac
	shift
done
die() { echo "zynthian-upstream-sync: $*" >&2; exit 1; }

path=${path:-aports/zynthian-upstream/zynthian-ui-$branch}
pkgdir=$ROOT/pkgs/zynthian/zynthian-ui-$branch
pkgbuild=$pkgdir/PKGBUILD
[[ -f $pkgbuild ]] || die "no $pkgbuild"
grep -q '^# >>> zynthian-upstream-sync' "$pkgbuild" || die "$pkgbuild has no zynthian-upstream-sync block"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [[ -n $fetch ]]; then
	[[ $fetch =~ ^[0-9a-f]{40}$ ]] || die "--fetch: a full commit SHA"
	nura=$fetch
	curl -fsSL "https://codeload.github.com/hjanetzek/nura-builds/tar.gz/$nura" |
		tar -xz -C "$tmp" --strip-components=1 "nura-builds-$nura/$path"
else
	src=${src:-$ROOT/../nura-builds}
	nura=$(git -C "$src" rev-parse --verify "$ref^{commit}")
	nura=$(git -C "$src" log -1 --format=%H "$nura" -- "$path")
	[[ -n $nura ]] || die "nura-builds has no $path at $ref"
	git -C "$src" archive "$nura" "$path" | tar -x -C "$tmp"
fi
recipe=$tmp/$path
[[ -f $recipe/APKBUILD ]] || die "no APKBUILD in $path at nura-builds $nura"

var() { sed -n "s/^$1=//p" "$recipe/APKBUILD" | head -1; }
commit=$(var _commit)
apkver=$(var pkgver)
[[ $commit =~ ^[0-9a-f]{40}$ ]] || die "APKBUILD: _commit $commit"
[[ $apkver =~ ^0_git[0-9]{8}$ ]] || die "APKBUILD: pkgver $apkver (expected 0_gitYYYYMMDD)"
# checksums from the APKBUILD: "<sum>  <file>"
sums=$(sed -n '/^sha512sums="/,/^"$/{/^sha512sums="/d;/^"$/d;p}' "$recipe/APKBUILD")
tarsum=$(awk -v f="zynthian-ui-$commit.tar.gz" '$2 == f { print $1 }' <<<"$sums")
[[ -n $tarsum ]] || die "APKBUILD: no checksum of zynthian-ui-$commit.tar.gz"
# the patches in the order of source=
mapfile -t patches < <(sed -n '/^source="/,/^"$/p' "$recipe/APKBUILD" | sed -n 's/^\t\([^\t/]*\.patch\)$/\1/p')
((${#patches[@]})) || die "APKBUILD: no patches in source="
patchsums=()
for p in "${patches[@]}"; do
	s=$(awk -v f="$p" '$2 == f { print $1 }' <<<"$sums")
	[[ -n $s ]] || die "APKBUILD: no checksum of $p"
	[[ $(sha512sum < "$recipe/$p" | cut -d' ' -f1) == "$s" ]] || die "$p doesn't match the APKBUILD's checksum"
	patchsums+=("$s")
done

# pkgrel: a new pkgver starts at 1; the same pkgver with another series goes one up
old_commit=$(sed -n 's/^_commit=//p' "$pkgbuild")
old_pkgver=$(sed -n 's/^pkgver=//p' "$pkgbuild")
old_pkgrel=$(sed -n 's/^pkgrel=//p' "$pkgbuild")
old_series=$(cd "$pkgdir" && { cat ./*.patch 2>/dev/null || true; } | sha512sum)
new_series=$(cd "$recipe" && cat "${patches[@]}" | sha512sum)
if [[ $apkver != "$old_pkgver" ]]; then
	pkgrel=1
elif [[ $new_series != "$old_series" || $commit != "$old_commit" ]]; then
	pkgrel=$((old_pkgrel + 1))
else
	pkgrel=$old_pkgrel
fi

rm -f "$pkgdir"/*.patch
for p in "${patches[@]}"; do
	install -m644 "$recipe/$p" "$pkgdir/$p"
done

block=$tmp/block
{
	echo "# >>> zynthian-upstream-sync (tools/zynthian-upstream-sync.sh writes this block: don't edit)"
	echo "# the series of nura-builds $path, nura-builds commit (branch main):"
	echo "_nura_commit=$nura"
	echo "_commit=$commit"
	echo "pkgver=$apkver"
	echo "pkgrel=$pkgrel"
	echo "_tarball_sha512sum=$tarsum"
	echo "_patches=("
	printf '\t%s\n' "${patches[@]}"
	echo "\t)"
	echo "_patch_sha512sums=("
	printf "\t'%s'\n" "${patchsums[@]}"
	echo "\t)"
	echo "# <<< zynthian-upstream-sync"
} | sed 's/^\\t/\t/' > "$block"
awk -v block="$block" '
	/^# >>> zynthian-upstream-sync/ { while ((getline l < block) > 0) print l; skip = 1; next }
	/^# <<< zynthian-upstream-sync/ { skip = 0; next }
	!skip { print }
' "$pkgbuild" > "$tmp/PKGBUILD"
cat "$tmp/PKGBUILD" > "$pkgbuild"

echo "zynthian-ui-$branch: nura-builds $nura: upstream ${old_commit:0:12} -> ${commit:0:12}," \
	"$old_pkgver-$old_pkgrel -> $apkver-$pkgrel, ${#patches[@]} patches"
