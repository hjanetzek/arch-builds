#!/bin/bash
# A kernel fork branch's series into its recipe and a commit (CI: kernel-fork.yml, through
# tools/ci-push.sh; works locally too).
#
#   tools/kernel-fork-recipe.sh BRANCH SHA [SERIES_TARBALL] [RECIPE_DIR]
#
# RECIPE_DIR default: the recipe whose _fork_branch is this device's (BRANCH without its version:
# linux-xiaomi-hermes-7.3.7 finds the recipe at linux-xiaomi-hermes-7.3.6). Runs
# tools/kernel-fork-pkgbuild.py --bump (pkgver from BRANCH or $PKGVER, pkgrel 1 for a new release, +1 for a
# new commit) and commits "<pkgname> <pkgver>-<pkgrel>: fork <BRANCH> <sha12> (kernel-fork)". The
# recipe at SHA already, or at a descendant of it: no commit. Prints "recipe=DIR" and "version=V" on stdout.
set -euo pipefail
cd "$(dirname "$0")/.."
branch=${1:?usage: $0 BRANCH SHA [SERIES_TARBALL] [RECIPE_DIR]} sha=${2:?SHA}
series=${3:-} recipe=${4:-}
if [[ -z $recipe ]]; then
	recipe=$(grep -l "^_fork_branch=${branch%-*}-[0-9.]*\$" pkgs/*/*/PKGBUILD | head -n 1)
	[[ -n $recipe ]] || { echo "no recipe with _fork_branch=${branch%-*}-<version>" >&2; exit 1; }
	recipe=$(dirname "$recipe")
fi
# an older commit than the recipe's (a late dispatch, or a rewritten branch's old state) isn't packaged
old=$(bash -c '. "$1/PKGBUILD"; echo "${_fork_commit:-}"' - "$recipe")
if [[ -n $old && $old != "$sha" && $old != 0000000000000000000000000000000000000000 ]] && command -v gh >/dev/null; then
	st=$(gh api "repos/hjanetzek/linux/compare/$sha...$old" --jq .status 2>/dev/null || true)
	if [[ $st == ahead ]]; then
		read -r name ver < <(bash -c '. "$1/PKGBUILD"; echo "$pkgbase $pkgver-$pkgrel"' - "$recipe")
		echo "recipe=$recipe"
		echo "version=$ver"
		echo "$recipe is at ${old:0:12}, a descendant of ${sha:0:12}: not packaged" >&2
		exit 0
	fi
fi
rc=0
tools/kernel-fork-pkgbuild.py "$recipe" --branch "$branch" --commit "$sha" ${series:+--series "$series"} ${PKGVER:+--pkgver "$PKGVER"} --bump >&2 || rc=$?
read -r name ver < <(bash -c '. "$1/PKGBUILD"; echo "$pkgbase $pkgver-$pkgrel"' - "$recipe")
echo "recipe=$recipe"
echo "version=$ver"
case $rc in
0) ;;
3) echo "$recipe is at ${sha:0:12} already" >&2; exit 0 ;;
*) exit $rc ;;
esac
git add -A "$recipe"
git commit -q -m "$name $ver: fork $branch ${sha:0:12} (kernel-fork)" \
	-m "${TRACK_VIA:+Via $TRACK_VIA.}"
git log -1 --format='%h %s' >&2
