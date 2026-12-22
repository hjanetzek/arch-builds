#!/bin/bash
# Start ui-ref-test.yml (docs/ci.md "Testing a zynthian-ui ref") for a ref of hjanetzek/zynthian-ui,
# resolved here first: the run builds and tests exactly that commit, and its title says which
# ("ui-ref-test: REF @ <commit>").
#
#   tools/ui-ref-test.sh REF [gh workflow run options, e.g. -f zyncoder-ref=testing -f arches=x86_64]
#
# Prints the run's URL once GitHub lists it.
set -euo pipefail
(($# >= 1)) || { sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 2; }
ref=$1; shift
repo=hjanetzek/arch-builds
sha=$(gh api "repos/hjanetzek/zynthian-ui/commits/$ref" --jq .sha)
[[ $sha =~ ^[0-9a-f]{40}$ ]] || { echo "ui-ref-test: $ref: no commit" >&2; exit 1; }
label="$ref @ ${sha:0:12}"
gh workflow run ui-ref-test.yml -R "$repo" -f ref="$sha" -f label="$label" "$@"
for _ in $(seq 20); do
	sleep 3
	url=$(gh run list -R "$repo" -w ui-ref-test.yml -L 10 --json displayTitle,url \
		--jq "[.[] | select(.displayTitle | startswith(\"ui-ref-test: $label\"))][0].url // empty")
	[[ -z $url ]] || { echo "$url"; exit 0; }
done
echo "ui-ref-test: started ($label), not listed yet: gh run list -R $repo -w ui-ref-test.yml" >&2
