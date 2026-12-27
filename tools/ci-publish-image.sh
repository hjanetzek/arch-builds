#!/bin/bash
# Publish image files to a release (CI: zynthian-image.yml), each one replaced without a gap, as
# nura-builds' scripts/publish.sh: uploaded under a temporary name (gh's --clobber would delete the
# old file first, and the release would have none for the minutes of a 1.5 GB upload), then the
# old file deleted and the new one renamed (a second). Leftover temporary files of an interrupted
# run (older than 3 hours) are deleted first. The release is created when missing (with
# NOTES_FILE's text); an existing release keeps its notes. Never deletes the release.
#
#   tools/ci-publish-image.sh TAG NOTES_FILE FILE...
#
# Environment: GH_TOKEN (contents: write), GITHUB_REPOSITORY, GITHUB_RUN_ID; RELEASE_TITLE (the
# title of a release this creates; default the QEMU image's).
set -euo pipefail
(($# >= 3)) || { sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 2; }
tag=$1 notes=$2
shift 2
repo=${GITHUB_REPOSITORY:-hjanetzek/arch-builds}

if ! gh release view "$tag" -R "$repo" >/dev/null 2>&1; then
	gh release create "$tag" -R "$repo" --prerelease --title "${RELEASE_TITLE:-zynthian QEMU image (latest build)}" \
		--notes-file "$notes"
fi
id=$(gh api "repos/$repo/releases/tags/$tag" --jq .id)
assets() { gh api "repos/$repo/releases/$id/assets?per_page=100" --paginate --jq '.[] | "\(.id) \(.name)"'; }
gh api "repos/$repo/releases/$id/assets?per_page=100" --paginate \
	--jq '.[] | select((.name | startswith("uploading-")) and (now - (.created_at | fromdate)) > 10800) | "\(.id) \(.name)"' |
	while read -r aid name; do
		echo "deleting the leftover $name"
		gh api -X DELETE "repos/$repo/releases/assets/$aid"
	done

up=$(mktemp -d)
trap 'rm -rf "$up"' EXIT
for f in "$@"; do
	name=$(basename "$f")
	tmpname=uploading-${GITHUB_RUN_ID:-local}-$name
	ln "$f" "$up/$tmpname" 2>/dev/null || cp "$f" "$up/$tmpname"
	echo "uploading $name ($(stat -c %s "$f") bytes)"
	gh release upload "$tag" -R "$repo" "$up/$tmpname"
	rm -f "$up/$tmpname"
	all=$(assets)
	new_id=$(awk -v n="$tmpname" '$2 == n {print $1}' <<<"$all")
	[[ -n $new_id ]] || { echo "error: $tmpname not in release $tag after the upload" >&2; exit 1; }
	awk -v n="$name" '$2 == n {print $1}' <<<"$all" | while read -r old_id; do
		gh api -X DELETE "repos/$repo/releases/assets/$old_id"
	done
	gh api -X PATCH "repos/$repo/releases/assets/$new_id" -f name="$name" --jq '"\(.name): \(.size) bytes"'
done
