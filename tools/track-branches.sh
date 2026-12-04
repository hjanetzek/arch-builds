#!/bin/bash
# Follow the branches of hjanetzek's forks that zynthian's packages are built from: when a
# branch's tip isn't the recipe's _commit any more, set _commit to it, pkgver's date part to the
# commit's (committer) date, and the tarball's checksum (the first of sha512sums, which has to be
# the tarball of _commit); one commit per recipe with --commit. The CI job:
# .github/workflows/track.yml (it pushes the commits and starts the build).
#
#   tools/track-branches.sh [--commit] [--only RECIPE-DIR-NAME]
#
# Prints "<recipe dir> <old commit> <new commit> <new version>" per moved branch on stdout.
#
# Versions: pkgver ends in _git<YYYYMMDD> (the commit's date) or, for drivenbymoss, in
# _p<YYYYMMDDhhmmss>; the base before it (2610, 1.12.1, ...) stays as it is. When the new
# commit's date isn't later than the recipe's (a second commit on the same day, a force push to
# an older commit), pkgver stays and pkgrel goes up: versions only ever go up, so pacman upgrades.
# A new pkgver starts at pkgrel 1.
#
# Needs git, curl, sha512sum and gh (the commit dates: GitHub's API; GH_TOKEN in CI).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

# recipe directory, repository, branch: the branches nura-builds' targets/zynthian.sh builds
# (zynthian-ui main, zyncoder/zynthian-packages/zynthian-webconf nura), zynthian-ui's testing
# branch (zynthian-ui-testing, nura-builds' targets/zynthian-testing.sh), zynthian's jalv fork
# (nura: zynthian's asyncli plus the topic branches) and DrivenByMoss' Rust port (main; nura-builds
# pins a commit by hand there). zynthian-data and zynthian-sys-config follow upstream zynthian's
# repositories (fixed commits): not here.
BRANCHES="
pkgs/zynthian/zynthian-ui          hjanetzek/zynthian-ui        main
pkgs/zynthian/zynthian-ui-testing  hjanetzek/zynthian-ui        testing
pkgs/zynthian/zyncoder             hjanetzek/zyncoder           nura
pkgs/zynthian/zynthian-webconf     hjanetzek/zynthian-webconf   nura
pkgs/zynthian/zynthian-packages    hjanetzek/zynthian-packages  nura
pkgs/zynthian/zynthian-jalv        hjanetzek/jalv               nura
pkgs/zynthian/drivenbymoss         hjanetzek/drivenbymoss-rust  main
"

commit= only=
while (($#)); do
	case $1 in
	--commit) commit=1 ;;
	--only) only=$2; shift ;;
	*) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 2 ;;
	esac
	shift
done

die() { echo "track-branches: $*" >&2; exit 1; }
note() { echo "track-branches: $*" >&2; }

# a PKGBUILD's variable (sourced in bash as makepkg does; index for arrays)
pkgvar() { # FILE EXPRESSION
	bash --noprofile --norc -c '. "$1" >/dev/null 2>&1; eval "printf %s \"$2\""' - "$1" "$2"
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
moved=0
while read -r dir repo branch; do
	[[ -n $dir ]] || continue
	[[ -z $only || ${dir##*/} == "$only" ]] || continue
	f=$dir/PKGBUILD
	[[ -f $f ]] || die "$f is missing"
	tip=$(git ls-remote "https://github.com/$repo" "refs/heads/$branch" | cut -f1)
	[[ $tip =~ ^[0-9a-f]{40}$ ]] || die "$repo: no branch $branch"
	old=$(pkgvar "$f" '$_commit')
	[[ $old =~ ^[0-9a-f]{40}$ ]] || die "$f: no _commit"
	if [[ $tip == "$old" ]]; then
		note "${dir##*/}: $repo $branch at ${tip:0:12}, as the recipe"
		continue
	fi

	pkgver=$(pkgvar "$f" '$pkgver') pkgrel=$(pkgvar "$f" '$pkgrel')
	date=$(gh api "repos/$repo/commits/$tip" --jq .commit.committer.date) # 2026-12-03T13:47:04Z
	[[ $date =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z$ ]] ||
		die "$repo $tip: commit date '$date'"
	d=("${BASH_REMATCH[@]}")
	if [[ $pkgver =~ ^(.*_git)([0-9]{8})$ ]]; then
		stamp=${d[1]}${d[2]}${d[3]}
	elif [[ $pkgver =~ ^(.*_p)([0-9]{14})$ ]]; then
		stamp=${d[1]}${d[2]}${d[3]}${d[4]}${d[5]}${d[6]}
	else
		die "$f: pkgver $pkgver ends in neither _git<date> nor _p<date-time>"
	fi
	base=${BASH_REMATCH[1]} oldstamp=${BASH_REMATCH[2]}
	if ((10#$stamp > 10#$oldstamp)); then
		newver=$base$stamp newrel=1
	else
		newver=$pkgver newrel=$((pkgrel + 1))
	fi

	# the tarball and its checksum, in place of the old commit's (the first source)
	src0=$(pkgvar "$f" '${source[0]}') sum0=$(pkgvar "$f" '${sha512sums[0]}')
	[[ $src0 == *"/archive/$old.tar.gz" ]] ||
		die "$f: the first source ($src0) isn't the tarball of _commit"
	[[ $sum0 =~ ^[0-9a-f]{128}$ ]] && (($(grep -c "$sum0" "$f") == 1)) ||
		die "$f: can't find the first checksum once"
	curl -fsSL --retry 3 -o "$tmp/src.tar.gz" "https://github.com/$repo/archive/$tip.tar.gz"
	tar -tzf "$tmp/src.tar.gz" >/dev/null || die "$repo $tip: the tarball doesn't unpack"
	sum=$(sha512sum "$tmp/src.tar.gz" | cut -d' ' -f1)

	sed -i -e "s/^_commit=$old\$/_commit=$tip/" -e "s/^pkgver=$pkgver\$/pkgver=$newver/" \
		-e "s/^pkgrel=$pkgrel\$/pkgrel=$newrel/" -e "s/$sum0/$sum/" "$f"
	[[ $(pkgvar "$f" '$_commit $pkgver-$pkgrel ${sha512sums[0]}') == "$tip $newver-$newrel $sum" ]] ||
		die "$f: the update didn't apply"
	echo "$dir $old $tip $newver-$newrel"
	moved=$((moved + 1))
	if [[ -n $commit ]]; then
		subject=$(gh api "repos/$repo/commits/$tip" --jq '.commit.message | split("\n")[0]')
		git add "$f"
		git commit -q -F - <<-EOF
		${dir##*/} $newver-$newrel: $repo $branch at ${tip:0:12}

		$repo's branch $branch moved from ${old:0:12} to ${tip:0:12} ("$subject",
		committed $date); updated by tools/track-branches.sh (track.yml).
		EOF
	fi
done <<<"$BRANCHES"

# zynthian-ui-testing is generated from zynthian-ui's PKGBUILD: still in sync after the updates
tools/zynthian-ui-testing.sh --check
note "$moved moved"
