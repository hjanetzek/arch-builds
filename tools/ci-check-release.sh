#!/bin/bash
# Check that the repository releases have a package at VERSION or newer (vercmp) for each ARCH
# (CI: zynthian-release.yml and zynthian-testing.yml after the build; a green build doesn't mean
# published: a set run is green even when a package failed). Prints what each release has; exits
# 1 when a release lacks it.
#
#   tools/ci-check-release.sh [--release-prefix P] PKGNAME VERSION ARCH...
#
# The release of ARCH is "<P>ARCH" (default: ARCH, the main repository).
set -euo pipefail
prefix=
[[ ${1:-} == --release-prefix ]] && { prefix=$2; shift 2; }
(($# >= 3)) || { sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 2; }
pkg=$1 ver=$2; shift 2
repo=${GITHUB_REPOSITORY:-hjanetzek/arch-builds}
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
vcmp() {
	if command -v vercmp >/dev/null; then vercmp "$1" "$2"
	else docker run --rm docker.io/archlinux/archlinux:latest vercmp "$1" "$2"; fi
}
ok=1
for a in "$@"; do
	re="^${pkg//./\\.}-([^-]+-[0-9.]+)-($a|any)\\.pkg\\.tar\\.zst\$"
	# (retries: GitHub's API answers 502 now and then; a missing release is an empty list)
	assets=
	for i in 1 2 3 4 5; do
		if assets=$(gh release view "$prefix$a" -R "$repo" --json assets --jq '.assets[].name' 2>&1); then
			break
		elif [[ $assets == *"release not found"* ]]; then
			assets=
			break
		fi
		assets=
		sleep $((i * 10))
	done
	# the highest version among the assets: since ci-publish.sh keeps the files a publication
	# replaces until the next one (1629f76), the previous version can still be there next to it
	# (head -n 1 took that one: zynthian-testing run 50901797494 "NOT PUBLISHED")
	have=
	while read -r v; do
		[[ -n $v ]] || continue
		if [[ -z $have ]] || (($(vcmp "$v" "$have") > 0)); then have=$v; fi
	done < <(grep -E "$re" <<<"$assets" | sed -E "s/$re/\\1/" || true)
	if [[ -n $have ]] && (($(vcmp "$have" "$ver") >= 0)); then
		msg="$prefix$a: $pkg $have"
		[[ $have == "$ver" ]] || msg+=" (newer than $ver)"
	else
		msg="$prefix$a: $pkg ${have:-missing}, not $ver: NOT PUBLISHED"
		ok=0
	fi
	echo "$msg" >&2
	echo "- $msg" >>"$summary"
done
((ok))
