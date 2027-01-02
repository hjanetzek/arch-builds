#!/bin/bash
# Publish built packages to the repository release ARCH (CI's publish job): sign each package
# (.sig) and the database (repo-add --sign) with the CI key, upload them, and remove the assets of
# the versions an earlier publication replaced.
#
#   ARCH_BUILDS_GPG_KEY=... GH_TOKEN=... tools/ci-publish.sh [--repo NAME] ARCH DIR
#
# --repo NAME: another repository than arch-builds, in the release NAME-ARCH with the database
# NAME.db (e.g. anton-ctrl-testing: anton-ctrl-testing.db in anton-ctrl-testing-x86_64; created
# as a prerelease; no manifest.json: nothing plans against it). Its index holds what was published
# to that release only; devices list it besides arch-builds (docs/ci.md).
#
# DIR holds the new *.pkg.tar.zst. The release (tag ARCH) is created if it doesn't exist. The
# release's manifest.json (recipe hashes per pkgbase, tools/ci-plan.py --plan) gets the new
# packages' entries (from this checkout's recipes: run it at the commit that was built). Signing
# and repo-add run in an archlinux container, with the key in a temporary GNUPGHOME there. The
# repository: arch-builds.db (+ .sig) and arch-builds.files (+ .sig) as plain files (release
# assets can't be symlinks; the .tar.gz names too, as repo-add writes them), the packages and
# their .sig files.
#
# Renamed recipes: the names a new package replaces= (pacman: obsoletes) that no recipe builds any
# more (tools/ci-plan.py --unbuilt) leave the database (repo-remove) and the release (their files)
# with this publication; pacman -Syu then offers the new package on installed systems. A name
# that a recipe still builds stays (a -testing variant that replaces the release's package).
# Removed recipes: the names in sets/removed (the main repository only) leave it the same way,
# at each publication while no recipe in pkgs/ builds them (supercollider and sc3-plugins since
# 2027-01-02: Arch's again, the 3.15.0-dev builds are the overlay supercollider-dev's).
#
# Order (pacman must never see a database entry without its file): the new packages (+ .sig)
# first, then the database, then the old files. Old = the package files the database no longer
# lists (an older version, a dropped name) for at least KEEP_SUPERSEDED seconds (default 3600): a
# client that synced an earlier database (pacman -Sy, then -S minutes later; a VM check, a snapshot
# test, a device's upgrade) still downloads what that database lists, also across several quick
# publications (2026-12-23: two in a few minutes deleted a file test-snapshots 51259201535 still
# wanted, when files were kept only until the next publication). When a file left the database:
# the release's asset NAME.superseded ("<unix time> <file>" per line), written by each
# publication (serialized per release: the publish-<arch> concurrency groups); a file deleted
# when a publication finds it unlisted that long (cleanup happens with publications; a file a
# database lists again leaves the list). (A database replaced with --clobber is missing for the
# moment of its upload: pacman -Sy fails then, it doesn't install anything wrong.)
set -euo pipefail
. "$(dirname "$0")/lib.sh"

name='arch-builds'
[[ ${1:-} == --repo ]] && { name=$2; shift 2; }
[[ $name =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "repository name $name"
(($# == 2)) || die "usage: $0 [--repo NAME] ARCH DIR"
arch=$1
new=$(cd "$2" && pwd)
repo=${GITHUB_REPOSITORY:-hjanetzek/arch-builds}
tag=$arch prerelease=
[[ $name == arch-builds ]] || tag=$name-$arch prerelease=--prerelease
[[ -n ${ARCH_BUILDS_GPG_KEY:-} ]] || die "ARCH_BUILDS_GPG_KEY not set"

shopt -s nullglob
pkgs=("$new"/*.pkg.tar.zst)
((${#pkgs[@]})) || { echo "nothing to publish for $arch"; exit 0; }
for f in "${pkgs[@]}"; do
	# GitHub renames assets with other characters (an epoch's ":", ...): pacman wouldn't find them
	[[ ${f##*/} =~ ^[A-Za-z0-9._-]+$ ]] || die "${f##*/}: a name GitHub would change"
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if gh release view "$tag" -R "$repo" >/dev/null 2>&1; then
	gh release download "$tag" -R "$repo" -D "$work" \
		-p "$name.db.tar.gz" -p "$name.files.tar.gz"
	# gh downloads what matches and is quiet about a pattern that doesn't: without the database
	# repo-add starts a new one with only this publication's packages, and the next publication
	# an hour later deletes every other package file (x86_64, 2027-01-02 00:33)
	[[ -s $work/$name.db.tar.gz && -s $work/$name.files.tar.gz ]] ||
		die "release $tag: no $name.db.tar.gz or $name.files.tar.gz downloaded"
	gh release download "$tag" -R "$repo" -D "$work" -p "$name.superseded" 2>/dev/null || true
	[[ -n $prerelease ]] || gh release download "$tag" -R "$repo" -D "$work" -p manifest.json 2>/dev/null || true
else
	echo ">> creating release $tag" >&2
	# shellcheck disable=SC2086 # prerelease: an option or nothing
	gh release create "$tag" -R "$repo" --latest=false $prerelease --title "$name $arch" --notes "$(cat <<NOTES
The $name pacman repository for $arch (packages, database, signatures), updated by CI.
${prerelease:+Testing builds, besides the repository arch-builds (its dependencies); list it above
[arch-builds] to prefer its packages.}

\`\`\`
curl -fsSLO https://raw.githubusercontent.com/$repo/main/keys/arch-builds.asc
pacman-key --init    # only where there's no local master key yet (e.g. the archlinux docker image)
pacman-key --add arch-builds.asc
pacman-key --lsign-key $PUBLISHED_KEY
\`\`\`

/etc/pacman.conf:

\`\`\`
[$name]
Server = https://github.com/$repo/releases/download/${prerelease:+$name-}\$arch
\`\`\`
NOTES
)"
fi
cp "${pkgs[@]}" "$work/"

# the replaced names no recipe builds (renamed recipes' old names): out of the repository
replaced=$(for f in "${pkgs[@]}"; do
	tar --zstd -xOf "$f" .PKGINFO | sed -n 's/^replaces = \([^<>=]*\).*/\1/p'
done | sort -u)
removed=
[[ $name != arch-builds || ! -f $ROOT/sets/removed ]] || removed=$(sed 's/#.*//' "$ROOT/sets/removed" | xargs)
drop=
# shellcheck disable=SC2086 # a list of names
[[ -z $replaced$removed ]] || drop=$("$ROOT/tools/ci-plan.py" --unbuilt $replaced $removed | sort -u | tr '\n' ' ')
[[ -z $drop ]] || echo ">> replaced or removed, without a recipe: $drop" >&2

docker run --rm -v "$work:/work" -e ARCH_BUILDS_GPG_KEY -e KEY="$PUBLISHED_KEY" -e NAME="$name" \
	-e DROP="$drop" -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
	docker.io/archlinux/archlinux:latest bash -euc '
	GNUPGHOME=$(mktemp -d); export GNUPGHOME
	gpg --batch --quiet --import <<<"$ARCH_BUILDS_GPG_KEY"
	gpg --batch --list-secret-keys "$KEY" >/dev/null
	cd /work
	for f in *.pkg.tar.zst; do
		gpg --batch --yes --detach-sign --no-armor -u "$KEY" "$f"
	done
	repo-add --sign --key "$KEY" "$NAME.db.tar.gz" *.pkg.tar.zst
	# the dropped names the database has (repo-remove fails on a name it lacks)
	gone=()
	for p in $DROP; do
		tar -tzf "$NAME.db.tar.gz" | sed -n "s|^\(.*\)-[^-]*-[^-]*/\$|\1|p" | grep -qxF "$p" && gone+=("$p")
	done
	((${#gone[@]} == 0)) || repo-remove --sign --key "$KEY" "$NAME.db.tar.gz" "${gone[@]}"
	gpg --batch --quiet --verify "$NAME.db.tar.gz.sig" "$NAME.db.tar.gz"
	for f in "$NAME.db" "$NAME.files" "$NAME.db.sig" "$NAME.files.sig"; do
		cp --remove-destination "$(readlink -f "$f")" "$f"
	done
	chown -R "$HOST_UID:$HOST_GID" /work
'

# the package files (and their .sig) a database lists (%FILENAME% in its entries' desc)
db_files() { tar -xzOf "$1" --wildcards '*/desc' | awk 'f { print; print $0 ".sig"; f = 0 } /^%FILENAME%$/ { f = 1 }'; }

declare -A newfile listed
for f in "${pkgs[@]}"; do
	f=${f##*/}
	newfile[$f]=1 newfile[$f.sig]=1
done
while read -r f; do listed[$f]=1; done < <(db_files "$work/$name.db.tar.gz")
for f in "${!newfile[@]}"; do
	[[ -n ${listed[$f]:-} ]] || die "$f: not in the new database"
done
# the package files the database doesn't list: since when (NAME.superseded; now for those that
# leave it with this publication), deleted after KEEP_SUPERSEDED seconds
keep=${KEEP_SUPERSEDED:-3600}
now=$(date -u +%s)
declare -A since
if [[ -f $work/$name.superseded ]]; then
	while read -r t f; do
		if [[ $t =~ ^[0-9]+$ && -n $f ]]; then since[$f]=$t; fi
	done < "$work/$name.superseded"
fi
obsolete=()
: > "$work/superseded.new"
# a header line: GitHub refuses an empty asset (HTTP 400 Bad Content-Length), and the upload
# would stop before the manifest; the reader above skips it
while read -r a; do
	[[ $a == *.pkg.tar.zst || $a == *.pkg.tar.zst.sig ]] || continue
	[[ -z ${listed[$a]:-} ]] || continue
	t=${since[$a]:-$now}
	if ((now - t >= keep)); then
		obsolete+=("$a")
	else
		echo "$t $a" >> "$work/superseded.new"
	fi
done < <(gh release view "$tag" -R "$repo" --json assets --jq '.assets[].name')
{ echo "# <unix time> <file>: unlisted since"; sort -k2 "$work/superseded.new"; } > "$work/$name.superseded"
echo ">> unlisted, kept (< ${keep}s): $(wc -l < "$work/superseded.new"), deleted now: ${#obsolete[@]}" >&2
# a database that lost entries (not a normal publication's few replaced versions): stop before
# anything is uploaded or deleted; MAX_UNLISTED raises the limit for a deliberate cleanup
max=${MAX_UNLISTED:-40}
unlisted=$(($(wc -l < "$work/superseded.new") + ${#obsolete[@]}))
((unlisted <= max)) ||
	die "$unlisted package files (with signatures) the new database doesn't list (limit $max): a broken database? nothing published"

# the manifest: the built pkgbases' recipe hashes (and adopted entries), against the new database
manifest=
if [[ -z $prerelease ]]; then
	bases=()
	for f in "${pkgs[@]}"; do
		bases+=("$(tar --zstd -xOf "$f" .PKGINFO | sed -n 's/^pkgbase = //p')")
	done
	"$ROOT/tools/ci-plan.py" --update-manifest "$work/manifest.json.new" --arch "$arch" \
		--db "$work/arch-builds.db" --manifest "$work/manifest.json" $(printf '%s\n' "${bases[@]}" | sort -u)
	mv "$work/manifest.json.new" "$work/manifest.json"
	manifest=manifest.json
fi

cd "$work"
# packages first, then the database that lists them (and the superseded list), then the files
# unlisted long enough (see above)
gh release upload "$tag" -R "$repo" --clobber ./*.pkg.tar.zst ./*.pkg.tar.zst.sig
# shellcheck disable=SC2086 # manifest: a file or nothing
gh release upload "$tag" -R "$repo" --clobber "$name.db" "$name.db.sig" \
	"$name.files" "$name.files.sig" "$name.db.tar.gz" "$name.db.tar.gz.sig" \
	"$name.files.tar.gz" "$name.files.tar.gz.sig" "$name.superseded" $manifest
# cleanup after the publication: a failed deletion (GitHub's HTTP 500 at times) only warns, the
# database and the packages are up already; the file stays unlisted and the next publication finds
# it again (kept another KEEP_SUPERSEDED seconds, then deleted)
for a in "${obsolete[@]}"; do
	echo ">> removing $a (not in the database for ${keep}s or more)" >&2
	gh release delete-asset "$tag" "$a" -R "$repo" -y ||
		echo "::warning::$tag: removing $a failed; the next publication tries again" >&2
done
echo ">> published to release $tag:" >&2
printf '  %s\n' "${!newfile[@]}" | sort >&2
