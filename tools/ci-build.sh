#!/bin/bash
# Build package directories in order with tools/build.sh, keep going after a failure, and summarise
# (CI's build job; works locally too).
#
#   tools/ci-build.sh ARCH PKGDIR...
#
# Uses the published repository (release ARCH) for dependencies when it exists, and the set's
# CFLAGS_<arch> (sets/, tools/ci-plan.py --cflags). Prints a table
# (package, result, minutes; namcap's dependency errors below it) and appends it to $GITHUB_STEP_SUMMARY if set; exits 1 if a package
# failed.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

(($# >= 2)) || die "usage: $0 ARCH PKGDIR..."
arch=$1; shift
published=
if curl -fsSLI -o /dev/null "${PUBLISHED_URL//\$arch/$arch}/arch-builds.db"; then
	published=--published
	echo ">> using the published repository (release $arch)" >&2
fi

summary="| package | $arch | minutes |"$'\n'"|---|---|---|"$'\n'
failed=()
notes=
for d in "$@"; do
	name=$(basename "$d")
	start=$SECONDS
	echo "::group::$name"
	cflags=$("$ROOT/tools/ci-plan.py" --cflags --arch "$arch" "$d")
	if "$ROOT/tools/build.sh" "$d" --arch "$arch" $published --cflags "$cflags"; then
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
