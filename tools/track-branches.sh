#!/bin/bash
# Follow the branches of hjanetzek's forks that zynthian's packages are built from: when a
# branch's tip isn't the recipe's _commit any more, set _commit to it, pkgver's date part to the
# commit's (committer) date, and the tarball's checksum (the first of sha512sums, sha256sums or
# b2sums, whichever the recipe has, which has to be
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
# With the flag time (pkgver with the commit's time) such a commit is skipped, unless the branch
# also has the flag forced (a force-pushed branch, zynthian-ui-tomita's strand/port): there a
# branch head at an older time is moved to, pkgver stays and pkgrel goes up.
# With --ref, a commit older than the recipe's (an ancestor of it) is skipped.
# A new pkgver starts at pkgrel 1.
#
# Documentation: a branch head whose commits since the recipe's change only documentation
# (tools/docs-only.sh; which repositories and files: tools/docs-only.conf, e.g. uniwidgets' README
# and docs/) isn't moved to: the package would be the same. Those commits ride along with the next
# change that isn't documentation. Not with --ref: a requested commit is always moved to.
#
# Needs git, curl, sha512sum/sha256sum/b2sum and gh (the commit dates, the compare: GitHub's API;
# GH_TOKEN in CI).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

# recipe directory, repository, branch: the branches nura-builds' targets/zynthian.sh builds
# (zynthian-ui main, zyncoder/zynthian-packages/zynthian-webconf ease), zynthian-ui's testing
# branch (zynthian-ui-testing, nura-builds' targets/zynthian-testing.sh), zyncoder's testing branch
# (zyncoder-testing, which zynthian-ui-testing depends on; no dispatch: zyncoder has no CI, also
# moved with every zynthian-ui-testing build, zynthian-testing.yml; zyncoder-hw and
# zyncoder-hw-testing, the kits' builds, follow the same branches as zyncoder and zyncoder-testing), zynthian's jalv fork
# (ease: zynthian's asyncli plus the topic branches), DrivenByMoss' Rust port (main; normally
# moved by drivenbymoss-rust's CI: drivenbymoss-release.yml), uniwidgets (master, as nura-builds'
# zynthian targets; also moved with every zynthian-ui release and testing build), ease-mpe (main,
# as nura-builds' zynthian targets; normally moved by its CI: ease-mpe-release.yml) and clapjack (main: jalv with CLAP plugins; a pinned recipe in
# nura-builds), norns (norns-ease main; normally moved by its CI: norns-release.yml) and oscairn
# (dev; only by oscairn's fork workflow arch-package.yml, a tag arch-package-*: oscairn-release.yml).
# zynthian-data and zynthian-sys-config follow upstream zynthian's repositories
# (fixed commits): not here.
# The fourth column: flags (time: pkgver with the commit's time; dispatch: normally moved by the
# repository's CI (repository_dispatch), a tip younger than three hours is left to it; request:
# moved only with --ref (its dispatch or by hand), never to the branch's head (oscairn: packages
# on request, "create package when we need UI", the user via oscairn-ease, 2026-12-30); forced: a
# force-pushed branch, a head older than the recipe's commit is still moved to (pkgrel up); move:
# moved by tools/recipe-move.py, whose handler also moves the recipe's other pinned sources and
# takes the version's base from the source (norns: update/version.txt, the git submodules'
# archives, libmonome; its pkgver <base>_p<the commit's time>; ease-mpe: native/meson.build's
# version, pkgver <base>_git<the commit's time>; oscairn: CMakeLists.txt's project() VERSION and
# its samplepack commit, pkgver <base>_git<the commit's time>); "-": none).
BRANCHES="
pkgs/zynthian/zynthian-ui          hjanetzek/zynthian-ui        main     time,dispatch
pkgs/zynthian/zynthian-ui-testing  hjanetzek/zynthian-ui        testing  time,dispatch
pkgs/zynthian/zyncoder             hjanetzek/zyncoder           ease     -
pkgs/zynthian/zyncoder-hw          hjanetzek/zyncoder           ease     -
pkgs/zynthian/zyncoder-testing     hjanetzek/zyncoder           testing  time,forced
pkgs/zynthian/zyncoder-hw-testing  hjanetzek/zyncoder           testing  time,forced
pkgs/zynthian/zynthian-webconf     hjanetzek/zynthian-webconf   ease     -
pkgs/zynthian/zynthian-packages    hjanetzek/zynthian-packages  ease     -
pkgs/zynthian/zynthian-jalv        hjanetzek/jalv               ease-1.10     -
pkgs/zynthian/drivenbymoss         hjanetzek/drivenbymoss-rust  main     dispatch
pkgs/zynthian/uniwidgets           hjanetzek/uniwidgets         master   time
pkgs/zynthian/ease-mpe             hjanetzek/ease-mpe           main     dispatch,move
pkgs/zynthian/clapjack             hjanetzek/clapjack           main     time
pkgs/zynthian/norns                hjanetzek/norns-ease         main     dispatch,move
pkgs/engines/oscairn               hjanetzek/oscairn            dev      request,move
pkgs/zynthian/zynthian-ui-tomita   hjanetzek/zynthian-ui        strand/port time,forced
"

commit='' only='' ref=''
while (($#)); do
	case $1 in
	--commit) commit=1 ;;
	--only) only=$2; shift ;;
	--ref) ref=$2; shift ;;
	*) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 2 ;;
	esac
	shift
done

die() { echo "track-branches: $*" >&2; exit 1; }
note() { echo "track-branches: $*" >&2; }
[[ -z $ref || ( -n $only && $ref =~ ^[0-9a-f]{40}$ ) ]] || die "--ref needs --only and a full commit SHA"
grace=${TRACK_GRACE:-10800}
via=${TRACK_VIA:-tools/track-branches.sh (track.yml)}

# pacman's vercmp: <0, 0, >0
vcmp() {
	if command -v vercmp >/dev/null; then
		vercmp "$1" "$2"
	else
		docker run --rm docker.io/archlinux/archlinux:latest vercmp "$1" "$2"
	fi
}

# a PKGBUILD's variable (sourced in bash as makepkg does; index for arrays)
pkgvar() { # FILE EXPRESSION
	bash --noprofile --norc -c '. "$1" >/dev/null 2>&1; eval "printf %s \"$2\""' - "$1" "$2"
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
moved=0
found=
# shellcheck disable=SC2016 # pkgvar's single-quoted expressions: expanded in the PKGBUILD's shell
while read -r dir repo branch flags; do
	[[ -n $dir ]] || continue
	[[ -z $only || ${dir##*/} == "$only" ]] || continue
	found=1
	f=$dir/PKGBUILD
	[[ -f $f ]] || die "$f is missing"
	if [[ -n $ref ]]; then
		tip=$ref what="commit ${ref:0:12}"
	elif [[ ,$flags, == *,request,* ]]; then
		note "${dir##*/}: $repo $branch: built on request only (its dispatch or --ref), not followed"
		continue
	else
		tip=$(git ls-remote "https://github.com/$repo" "refs/heads/$branch" | cut -f1)
		what="$branch at ${tip:0:12}"
	fi
	[[ $tip =~ ^[0-9a-f]{40}$ ]] || die "$repo: no branch $branch"
	old=$(pkgvar "$f" '$_commit')
	[[ $old =~ ^[0-9a-f]{40}$ ]] || die "$f: no _commit"
	pkgver=$(pkgvar "$f" '$pkgver') pkgrel=$(pkgvar "$f" '$pkgrel')
	time=
	[[ ,$flags, == *,time,* ]] && time=1
	if [[ $tip == "$old" ]] && ! [[ -n $time && $pkgver =~ _git[0-9]{8}$ ]]; then
		note "${dir##*/}: $repo $what, as the recipe"
		continue
	fi
	# a branch head (not --ref: a dispatched or requested commit is always moved to) that changes
	# only documentation since the recipe's commit (tools/docs-only.sh, the repository's patterns in
	# tools/docs-only.conf): the package would be the same, not moved; those commits ride along
	# with the next change that isn't documentation (the version then follows that commit's date)
	if [[ -z $ref && $tip != "$old" ]] && tools/docs-only.sh "$repo" "$old" "$tip"; then
		note "${dir##*/}: $repo $what changes only documentation since the recipe's ${old:0:12} ($pkgver-$pkgrel): skipped, not rebuilt"
		continue
	fi
	# --ref (a dispatch, ease-release): a commit older than the recipe's (GitHub's compare: behind)
	# is skipped, also for the recipes without time, whose pkgrel would go up at the older commit
	if [[ -n $ref && $tip != "$old" ]] &&
		[[ $(gh api "repos/$repo/compare/$old...$tip" --jq .status) == behind ]]; then
		note "${dir##*/}: $repo $what is older than the recipe's ${old:0:12} ($pkgver-$pkgrel): skipped"
		continue
	fi

	date=$(gh api "repos/$repo/commits/$tip" --jq .commit.committer.date) # 2026-12-03T13:47:04Z
	[[ $date =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z$ ]] ||
		die "$repo $tip: commit date '$date'"
	d=("${BASH_REMATCH[@]}")
	if [[ -z $ref && ,$flags, == *,dispatch,* && $tip != "$old" ]] &&
		(($(date +%s) - $(date -d "$date" +%s) < grace)); then
		note "${dir##*/}: $repo $what, committed $date: left to the dispatch for now"
		continue
	fi
	if [[ ,$flags, == *,move,* ]]; then
		# tools/recipe-move.py: the version, the checksums and the other sources it pins
		mv_out=$(tools/recipe-move.py ${commit:+--commit} --via "$via" "${dir##*/}=$repo@$tip") ||
			die "${dir##*/}: tools/recipe-move.py failed"
		if [[ -n $mv_out ]]; then
			IFS=$'\t' read -r _ _ _ mv_ver _ _ <<<"$mv_out"
			echo "$dir $old $tip $mv_ver"
			moved=$((moved + 1))
		fi
		continue
	fi
	if [[ -n $time ]]; then
		[[ $pkgver =~ ^(.*_git)([0-9]{8}|[0-9]{14})$ ]] ||
			die "$f: pkgver $pkgver doesn't end in _git<date> or _git<date-time>"
		newver=${BASH_REMATCH[1]}${d[1]}${d[2]}${d[3]}${d[4]}${d[5]}${d[6]} newrel=1
		if (($(vcmp "$newver-$newrel" "$pkgver-$pkgrel") <= 0)) &&
			[[ -z $ref && ,$flags, == *,forced,* && $tip != "$old" ]]; then
			# a force push to a commit with an older (or the same) time: its tree, the version
			# not back (pkgver stays, pkgrel up)
			note "${dir##*/}: $repo $what ($newver) isn't newer than the recipe ($pkgver-$pkgrel at ${old:0:12}), a force push: pkgrel up"
			newver=$pkgver newrel=$((pkgrel + 1))
		elif (($(vcmp "$newver-$newrel" "$pkgver-$pkgrel") <= 0)); then
			note "${dir##*/}: $repo $what ($newver) isn't newer than the recipe ($pkgver-$pkgrel at ${old:0:12}): skipped"
			continue
		fi
	elif [[ $pkgver =~ ^(.*_git)([0-9]{8})$ ]]; then
		stamp=${d[1]}${d[2]}${d[3]}
	elif [[ $pkgver =~ ^(.*_p)([0-9]{14})$ ]]; then
		stamp=${d[1]}${d[2]}${d[3]}${d[4]}${d[5]}${d[6]}
	else
		die "$f: pkgver $pkgver ends in neither _git<date> nor _p<date-time>"
	fi
	if [[ -z $time ]]; then
		base=${BASH_REMATCH[1]} oldstamp=${BASH_REMATCH[2]}
		if ((10#$stamp > 10#$oldstamp)); then
			newver=$base$stamp newrel=1
		else
			newver=$pkgver newrel=$((pkgrel + 1))
		fi
	fi

	# the tarball and its checksum, in place of the old commit's (the first source)
	# the recipe's checksum array (zynthian-webconf has sha256sums) and its tool
	sums='' tool='' len=''
	for a in sha512sums:sha512sum:128 sha256sums:sha256sum:64 b2sums:b2sum:128; do
		[[ -n $(pkgvar "$f" "\${${a%%:*}[0]}") ]] || continue
		IFS=: read -r sums tool len <<<"$a"
		break
	done
	[[ -n $sums ]] || die "$f: no sha512sums, sha256sums or b2sums"
	src0=$(pkgvar "$f" '${source[0]}') sum0=$(pkgvar "$f" "\${${sums}[0]}")
	[[ $src0 == *"/archive/$old.tar.gz" ]] ||
		die "$f: the first source ($src0) isn't the tarball of _commit"
	# shellcheck disable=SC2015 # die doesn't return
	[[ $sum0 =~ ^[0-9a-f]{$len}$ ]] && (($(grep -c "$sum0" "$f") == 1)) ||
		die "$f: can't find the first checksum once"
	curl -fsSL --retry 3 -o "$tmp/src.tar.gz" "https://github.com/$repo/archive/$tip.tar.gz"
	tar -tzf "$tmp/src.tar.gz" >/dev/null || die "$repo $tip: the tarball doesn't unpack"
	sum=$($tool "$tmp/src.tar.gz" | cut -d' ' -f1)

	sed -i -e "s/^_commit=$old\$/_commit=$tip/" -e "s/^pkgver=$pkgver\$/pkgver=$newver/" \
		-e "s/^pkgrel=$pkgrel\$/pkgrel=$newrel/" -e "s/$sum0/$sum/" "$f"
	[[ $(pkgvar "$f" '$_commit $pkgver-$pkgrel '"\${${sums}[0]}") == "$tip $newver-$newrel $sum" ]] ||
		die "$f: the update didn't apply"
	change=
	[[ $tip != "$old" ]] || change=", the same commit, pkgver now with its time"
	echo "$dir $old $tip $newver-$newrel"
	moved=$((moved + 1))
	if [[ -n $commit ]]; then
		subject=$(gh api "repos/$repo/commits/$tip" --jq '.commit.message | split("\n")[0]')
		git add "$f"
		git commit -q -F - <<-EOF
		${dir##*/} $newver-$newrel: $repo $what

		$repo's branch $branch: ${old:0:12} to ${tip:0:12} ("$subject",
		committed $date)${change:-}; updated by $via.
		EOF
	fi
done <<<"$BRANCHES"
[[ -n $found ]] || die "no recipe ${only:-}"

# zynthian-ui-testing and zyncoder-testing are generated from zynthian-ui's and zyncoder's
# PKGBUILDs: still in sync after the updates
tools/zynthian-ui-testing.sh --check
tools/zyncoder-testing.sh --check
note "$moved moved"
