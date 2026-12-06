#!/bin/bash
# Make commits on top of origin/main with a command and push them, retrying when main moved
# meanwhile (CI: track.yml, zynthian-release.yml, zynthian-testing.yml; several of them can push
# at the same time). Each attempt starts from a fresh origin/main (fetch, reset --hard) and runs
# the command again, so a retry decides anew (e.g. tools/track-branches.sh sees that another
# workflow already moved the recipe) instead of rebasing a stale change.
#
#   tools/ci-push.sh OUT COMMAND [ARG...]
#
# The command's stdout goes to OUT (overwritten by each attempt) and to stderr. Nothing to push
# when the command made no commit. Pushes made with the GITHUB_TOKEN start no workflow: the
# caller starts the build itself.
set -euo pipefail
(($# >= 2)) || { echo "usage: $0 OUT COMMAND [ARG...]" >&2; exit 2; }
out=$1; shift
for i in 1 2 3 4 5 6; do
	git fetch -q origin main
	git reset -q --hard origin/main
	before=$(git rev-parse HEAD)
	"$@" | tee "$out" >&2
	if [[ $(git rev-parse HEAD) == "$before" ]]; then
		echo "ci-push: nothing to push" >&2
		exit 0
	fi
	if git push -q origin HEAD:main; then
		echo "ci-push: pushed $(git rev-parse --short HEAD) ($(git rev-list --count "$before..HEAD") commits)" >&2
		exit 0
	fi
	echo "ci-push: push $i failed (main moved?), again" >&2
	sleep $((i * 5 + RANDOM % 10))
done
echo "ci-push: giving up" >&2
exit 1
