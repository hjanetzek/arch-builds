#!/bin/bash
# Build package directories in order with tools/build.sh, keep going after a failure, and summarise
# (CI's build job; works locally too).
#
#   tools/ci-build.sh [--overlay NAME] ARCH PKGDIR...
#
# Uses the published repository (release ARCH) for dependencies when it exists (--overlay NAME:
# also the overlay repository NAME, release NAME-ARCH, before it, when that exists; e.g.
# supercollider-dev, .github/workflows/supercollider-dev.yml), and the set's
# CFLAGS_<arch> (sets/, tools/ci-plan.py --cflags). Prints a table
# (package, result, minutes; namcap's dependency errors below it) and appends it to $GITHUB_STEP_SUMMARY if set; exits 1 if a package
# failed.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

overlay=
[[ ${1:-} == --overlay ]] && { overlay=$2; shift 2; }
(($# >= 2)) || die "usage: $0 [--overlay NAME] ARCH PKGDIR..."
arch=$1; shift
# The published database: 200 = use it, 404 = no release yet (build without it); anything else is
# retried (GitHub answers oddly while the asset is being replaced: a publish running at the same time,
# e.g. track.yml; HTTP 618 in ease-release 49162291268) and then fails the build instead of building
# without the published packages (their dependents wouldn't resolve)
published=
db_url="${PUBLISHED_URL//\$arch/$arch}/arch-builds.db"
for try in 1 2 3 4 5 6; do
	code=$(curl -sSIL -o /dev/null -w '%{http_code}' "$db_url" 2>/dev/null) || code=000
	case $code in
	200) published=--published; echo ">> using the published repository (release $arch)" >&2; break ;;
	404) echo ">> no published repository (release $arch): building without it" >&2; break ;;
	esac
	((try < 6)) || die "the published database answers HTTP $code: $db_url"
	echo ">> the published database answers HTTP $code, retrying in 20 s ($try/6)" >&2
	sleep 20
done

# the overlay's database, as the published one's (a new overlay has no release yet: without it)
overlay_opt=()
if [[ -n $overlay ]]; then
	db_url="${PUBLISHED_URL%/*}/$overlay-$arch/$overlay.db"
	for try in 1 2 3 4 5 6; do
		code=$(curl -sSIL -o /dev/null -w '%{http_code}' "$db_url" 2>/dev/null) || code=000
		case $code in
		200) overlay_opt=(--overlay "$overlay"); echo ">> using the overlay repository $overlay (release $overlay-$arch)" >&2; break ;;
		404) echo ">> no overlay repository $overlay yet (release $overlay-$arch): building without it" >&2; break ;;
		esac
		((try < 6)) || die "the overlay's database answers HTTP $code: $db_url"
		echo ">> the overlay's database answers HTTP $code, retrying in 20 s ($try/6)" >&2
		sleep 20
	done
fi

summary="| package | $arch | minutes |"$'\n'"|---|---|---|"$'\n'
failed=()
notes=
for d in "$@"; do
	name=$(basename "$d")
	# a recipe not for this architecture (zyncoder-hw-testing: aarch64 only, in zynthian-testing.yml's
	# list for both): skipped, not failed
	arches=$(bash --noprofile --norc -c '. "$1" >/dev/null 2>&1; echo "${arch[*]}"' - "$d/PKGBUILD")
	if [[ " $arches " != *" $arch "* && " $arches " != *" any "* ]]; then
		echo ">> $name: not for $arch (arch: $arches), skipped" >&2
		summary+="| $name | skipped (arch) | 0 |"$'\n'
		continue
	fi
	start=$SECONDS
	echo "::group::$name"
	cflags=$("$ROOT/tools/ci-plan.py" --cflags --arch "$arch" "$d")
	if "$ROOT/tools/build.sh" "$d" --arch "$arch" $published "${overlay_opt[@]}" --cflags "$cflags"; then
		result=ok
	else
		result=FAILED
		failed+=("$name")
	fi
	echo "::endgroup::"
	min=$(awk -v s=$((SECONDS - start)) 'BEGIN { printf "%.1f", s / 60 }')
	echo ">> $name: $result ($min min)" >&2
	[[ $result == ok ]] || tail -n 40 "$ROOT/cache/logs/$name.log" >&2
	summary+="| $name | $result | $min |"$'\n'
	n=$(grep -E "^namcap: .* E: Dependency .* detected and not included" "$ROOT/cache/logs/$name.log" | sed -E 's/.*Dependency ([^ ]+) detected.*/\1/' | sort -u | tr '\n' ' ')
	[[ -z $n ]] || notes+="- $name: namcap: not in depends: $n"$'\n'
done
summary+=${notes:+$'\n'"$notes"}
echo "$summary"
[[ -z ${GITHUB_STEP_SUMMARY:-} ]] || echo "$summary" >>"$GITHUB_STEP_SUMMARY"
((${#failed[@]} == 0)) || { echo "failed on $arch: ${failed[*]}" >&2; exit 1; }
