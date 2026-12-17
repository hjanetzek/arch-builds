#!/bin/bash
# Whether the commits from OLD to NEW of a GitHub repository change only its documentation: every
# file GitHub's compare (OLD...NEW) lists, and the old path of a renamed one, matches one of the
# repository's patterns in docs-only.conf (beside this script). Its callers skip a rebuild then:
# the package would be the same (the patterns are per repository: only files its package doesn't
# install or build from). The skipped commits ride along with the next change that isn't
# documentation.
#
#   docs-only.sh REPO OLD NEW      REPO: owner/name or owner/name@branch (the patterns of that
#                                  key in docs-only.conf; GitHub's API gets owner/name); OLD, NEW:
#                                  full commit SHAs
#   docs-only.sh --match REPO PATH...   the paths that match REPO's patterns (tests)
#   docs-only.sh --configured REPO      exit 0 when docs-only.conf has REPO
#
# Exit 0: NEW is OLD or a descendant of it ("ahead" in GitHub's compare) and only documentation
# changed (a line on stderr names the files). 1: anything else (a file outside the patterns, NEW not
# a descendant, more files than the compare lists (300), an API error, or the repository not in
# docs-only.conf: then silently): build. 2: usage.
#
# The same script is arch-builds' tools/docs-only.sh and nura-builds' scripts/docs-only.sh: keep
# the copies alike. docs-only.conf is each repository's own (which repositories, which patterns).
# Needs gh (GitHub's API; GH_TOKEN in CI).
set -euo pipefail
conf=${DOCS_ONLY_CONF:-$(dirname "$0")/docs-only.conf}
# "default" in docs-only.conf
DEFAULT='README*.md **/README*.md docs/** .claude/** *.md LICENSE'

usage() { sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0" >&2; exit 2; }
note() { echo "docs-only: $*" >&2; }

# a glob as an anchored extended regex: * and ? within a path component, **/ any directories
# (none too), ** anything
glob_re() {
	local g=$1 re='' c i=0 special=".+^\$(){}|[]\\"
	while ((i < ${#g})); do
		c=${g:i:1}
		if [[ ${g:i:3} == '**/' ]]; then
			re+='(.*/)?' i=$((i + 3))
			continue
		elif [[ ${g:i:2} == '**' ]]; then
			re+='.*' i=$((i + 2))
			continue
		fi
		case $c in
		'*') re+='[^/]*' ;;
		'?') re+='[^/]' ;;
		*) if [[ $special == *"$c"* ]]; then re+="\\$c"; else re+=$c; fi ;;
		esac
		i=$((i + 1))
	done
	printf '^%s$' "$re"
}

# the repository's patterns (as regexes, one per line); nothing when it isn't configured
patterns() {
	local r p
	[[ -f $conf ]] || return 0
	while read -r r p; do
		[[ -n $r && $r != \#* && $r == "$1" ]] || continue
		[[ $p == default ]] && p=$DEFAULT
		set -f
		# shellcheck disable=SC2086 # the patterns, words (globbing off)
		for g in $p; do glob_re "$g"; echo; done
		set +f
	done <"$conf"
}

matches() { # PATH, regexes in $res
	local re
	while read -r re; do
		[[ -n $re && $1 =~ $re ]] && return 0
	done <<<"$res"
	return 1
}

(($# >= 2)) || usage
if [[ $1 == --configured ]]; then
	[[ -n $(patterns "$2") ]]
	exit
fi
if [[ $1 == --match ]]; then
	res=$(patterns "$2")
	shift 2
	for f; do matches "$f" && echo "$f"; done
	exit 0
fi
(($# == 3)) || usage
repo=$1 old=$2 new=$3
[[ $old =~ ^[0-9a-f]{40}$ && $new =~ ^[0-9a-f]{40}$ ]] || usage
res=$(patterns "$repo")
[[ -n $res ]] || exit 1
range="$repo ${old:0:12}..${new:0:12}"

if ! out=$(gh api "repos/${repo%%@*}/compare/$old...$new" \
	--jq '.status, (.files | length), (.files[] | .filename, (.previous_filename // empty))' 2>&1); then
	note "$range: GitHub's compare failed (${out//$'\n'/ }): not only documentation"
	exit 1
fi
{
	read -r status
	read -r count
	mapfile -t files
} <<<"$out"
case $status in
identical) note "$range: the same tree"; exit 0 ;;
ahead) ;;
*) note "$range: ${new:0:12} isn't a descendant of ${old:0:12} ($status): not only documentation"; exit 1 ;;
esac
if ((count >= 300)); then
	note "$range: $count files or more (the compare's limit): not only documentation"
	exit 1
fi
docs=()
for f in "${files[@]}"; do
	[[ -n $f ]] || continue
	if ! matches "$f"; then
		note "$range: $f isn't documentation: builds"
		exit 1
	fi
	docs+=("$f")
done
note "$range: only documentation changed (${#docs[@]} files: $(printf '%s\n' "${docs[@]}" | sort -u | head -8 | paste -sd ' ')$( ((${#docs[@]} > 8)) && echo ' ...'))"
