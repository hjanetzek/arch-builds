#!/bin/bash
# Start a workflow of this repository (workflow_dispatch, on main or CI_REF), find its run and
# wait for it (CI: zynthian-release.yml and ease-release.yml start build.yml and
# test-snapshots.yml, zynthian-testing.yml test-snapshots.yml). Exits 0 when the run succeeded, 1
# otherwise.
#
#   tools/ci-run-workflow.sh [--retry-cancelled N] [--id-file FILE] WORKFLOW MATCH [-f KEY=VALUE...]
#
# The run: the URL gh workflow run prints, or else the newest run of WORKFLOW (workflow_dispatch,
# created since just before the start) whose title contains MATCH (put MATCH into the title
# through an input, e.g. build.yml's reason). --retry-cancelled N: start it again (up to N times)
# when the run ends cancelled (build.yml: a pending run is replaced by a newer pending one).
# --id-file: the run's id is written there (to cancel it when the caller is cancelled).
# CI_REF: the branch the workflow runs on (default main; ease-release.yml's dry runs: their
# temporary branch ease-dry-run/<key>).
set -euo pipefail
retries=0 idfile=/dev/null
while (($#)); do
	case $1 in
	--retry-cancelled) retries=$2; shift 2 ;;
	--id-file) idfile=$2; shift 2 ;;
	*) break ;;
	esac
done
(($# >= 2)) || { sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 2; }
wf=$1 match=$2; shift 2
[[ $match =~ ^[A-Za-z0-9._:\ /-]+$ ]] || { echo "ci-run-workflow: MATCH '$match': plain words only" >&2; exit 2; }
repo=${GITHUB_REPOSITORY:-hjanetzek/arch-builds}
server=${GITHUB_SERVER_URL:-https://github.com}
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
# gh with retries (GitHub's API answers 502 now and then)
ghr() {
	local i
	for i in 1 2 3 4 5; do
		"$@" && return 0
		sleep $((i * 10))
	done
	return 1
}
last=0
for ((attempt = 0; attempt <= retries; attempt++)); do
	start=$(date -u -d '-2 min' +%Y-%m-%dT%H:%M:%SZ)
	out=$(gh workflow run "$wf" -R "$repo" --ref "${CI_REF:-main}" "$@" 2>&1)
	echo "$out" >&2
	id=$(grep -oE 'actions/runs/[0-9]+' <<<"$out" | head -n 1 | cut -d/ -f3 || true)
	for ((i = 0; i < 40; i++)); do
		[[ -z $id ]] || break
		sleep 10
		id=$(ghr gh run list -R "$repo" --workflow "$wf" --event workflow_dispatch --created ">=$start" \
			--limit 50 --json databaseId,displayTitle \
			--jq "[.[] | select((.displayTitle | contains(\"$match\")) and .databaseId > $last) | .databaseId] | max // empty")
	done
	[[ -n $id ]] || { echo "ci-run-workflow: no run of $wf with '$match' appeared" >&2; exit 1; }
	last=$id
	echo "$id" >"$idfile"
	echo "ci-run-workflow: $wf: $server/$repo/actions/runs/$id" >&2
	echo "- $wf: $server/$repo/actions/runs/$id" >>"$summary"
	# (gh run watch can end early on an API error: watch until the run is completed)
	for ((i = 0; i < 20; i++)); do
		gh run watch "$id" -R "$repo" --interval 30 >/dev/null 2>&1 || true
		[[ $(ghr gh run view "$id" -R "$repo" --json status --jq .status) == completed ]] && break
		sleep 30
	done
	conclusion=$(ghr gh run view "$id" -R "$repo" --json conclusion --jq .conclusion)
	echo "ci-run-workflow: $wf run $id: $conclusion" >&2
	echo "  $conclusion" >>"$summary"
	[[ $conclusion == success ]] && exit 0
	[[ $conclusion == cancelled ]] && ((attempt < retries)) && continue
	exit 1
done
exit 1
