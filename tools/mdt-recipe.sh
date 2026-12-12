#!/bin/bash
# Update pkgs/engines/microdexed-touch/PKGBUILD to a commit of hjanetzek/mdt (MicroDexed-touch's
# Linux build; mdt-release.yml, mdt-testing.yml; as nura-builds' scripts/mdt-recipe.py).
#
#   tools/mdt-recipe.sh [--testing] [--if-newer] [--commit] SHA [OUT]
#
# OUT is written from mdt's port/packaging/arch/PKGBUILD at SHA (as anton-ctrl-recipe.sh): its
# pkgver, pkgrel, pkgdesc, url, arch, license, depends, makedepends, optdepends, options, install
# (the file is fetched next to OUT), prepare(), build() and package(); ours: the header, _mdt = SHA,
# _teensy/_amidi = the submodule commits SHA records (teensy-audio, arduino_midi_library; GitHub's
# API), source= (the three archives) and their sha512sums. Its prepare() may use only those
# (mdt >= 848ac000: the Linux build doesn't use Circle any more; older commits, which needed
# circle-stdlib's libs/circle, or had only port/packaging/alpine/APKBUILD, are refused).
# --testing: version <its pkgver without _git...>_git<commit time YYYYMMDDhhmmss>, pkgrel 1, so each
# testing commit has its own version, newer than the release of the same base version.
# --if-newer: leave OUT alone unless the new version is newer than OUT's (vercmp). Prints
# "<old version> <new version>" when it wrote OUT, nothing otherwise.
# --commit: commit OUT (git; TRACK_VIA: who wrote it, for the message).
#
# Needs curl, sha512sum, gh (GitHub's API) and vercmp (pacman; the archlinux image when
# the host has none).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
REPO=hjanetzek/mdt
testing="" ifnewer="" commit=""
while [[ ${1:-} == --* ]]; do
	case $1 in
	--testing) testing=1 ;;
	--if-newer) ifnewer=1 ;;
	--commit) commit=1 ;;
	*) break ;;
	esac
	shift
done
(($# == 1 || $# == 2)) || { sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 2; }
sha=$1 out=${2:-$ROOT/pkgs/engines/microdexed-touch/PKGBUILD}
die() { echo "mdt-recipe: $*" >&2; exit 1; }
note() { echo "mdt-recipe: $*" >&2; }
[[ $sha =~ ^[0-9a-f]{40}$ ]] || die "$sha isn't a full commit SHA"
vcmp() {
	if command -v vercmp >/dev/null; then vercmp "$1" "$2"
	else docker run --rm docker.io/archlinux/archlinux:latest vercmp "$1" "$2"; fi
}
raw() { curl -fsSL --retry 3 -o "$2" "https://raw.githubusercontent.com/$REPO/$sha/$1"; }
# a file's variables, read by bash (as makepkg/abuild do)
readvars() { bash --noprofile --norc -c '. "$1"; shift; for v; do printf "%s\n" "${!v}"; done' - "$@"; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
date=$(gh api "repos/$REPO/commits/$sha" --jq .commit.committer.date)
[[ $date =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z$ ]] ||
	die "$sha: commit date '$date'"
stamp=$(IFS=; echo "${BASH_REMATCH[*]:1}")
teensy=$(gh api "repos/$REPO/contents/teensy-audio?ref=$sha" --jq .sha)
amidi=$(gh api "repos/$REPO/contents/arduino_midi_library?ref=$sha" --jq .sha)
for s in "$teensy" "$amidi"; do [[ $s =~ ^[0-9a-f]{40}$ ]] || die "a submodule commit '$s'"; done

raw port/packaging/arch/PKGBUILD "$tmp/upstream" 2>/dev/null ||
	die "$REPO $sha has no port/packaging/arch/PKGBUILD (older than this tool supports)"
{ read -r upname; read -r upver; read -r uprel; } < <(readvars "$tmp/upstream" pkgname pkgver pkgrel) ||
	die "can't read mdt's PKGBUILD at $sha"
[[ $upname == microdexed-touch ]] || die "its pkgname '$upname'"
[[ $upver =~ ^[0-9][0-9A-Za-z._]*$ && $uprel =~ ^[0-9]+$ ]] || die "its version '$upver-$uprel'"
if [[ -n $testing ]]; then
	ver=${upver%%_git*}_git$stamp rel=1
else
	ver=$upver rel=$uprel
fi

old=
if [[ -f $out ]]; then
	old=$(bash --noprofile --norc -c '. "$1"; echo "$pkgver-$pkgrel"' - "$out")
fi
if [[ -n $ifnewer && -n $old ]] && (($(vcmp "$ver-$rel" "$old") <= 0)); then
	note "$sha ($ver-$rel) isn't newer than $out ($old): unchanged"
	exit 0
fi

# the archives' checksums (in source= order)
sums=()
for u in "$REPO/archive/$sha" "hjanetzek/teensy-audio/archive/$teensy" \
	"FortySevenEffects/arduino_midi_library/archive/$amidi"; do
	curl -fsSL --retry 3 -o "$tmp/a.tar.gz" "https://github.com/$u.tar.gz"
	tar -tzf "$tmp/a.tar.gz" >/dev/null || die "the archive $u doesn't unpack"
	sums+=("$(sha512sum "$tmp/a.tar.gz" | cut -d' ' -f1)")
done

# mdt's PKGBUILD, sourced in a clean bash: its fields as shell code for ours
bash --noprofile --norc -euc '
	. "$1"
	for v in pkgdesc url install; do
		[[ -n ${!v:-} ]] || continue
		if [[ ${!v} == *[\"\$\`\\]* ]]; then printf "%s=%q\n" "$v" "${!v}"; else printf "%s=\"%s\"\n" "$v" "${!v}"; fi
	done
	for v in arch license depends makedepends optdepends options; do
		declare -p "$v" >/dev/null 2>&1 || continue
		declare -n a=$v
		printf "%s=(" "$v"; first=1
		for x in "${a[@]}"; do [[ -n $first ]] || printf " "; printf "%q" "$x"; first=; done
		echo ")"
		unset -n a
	done
	echo __FUNCS__
	declare -f prepare build package
' - "$tmp/upstream" >"$tmp/fields" || die "can't read mdt's PKGBUILD at $sha"
sed '1,/^__FUNCS__$/d' "$tmp/fields" >"$tmp/funcs"
for f in prepare build package; do grep -q "^$f ()" "$tmp/funcs" || die "its PKGBUILD has no $f()"; done
# its prepare() gets only our sources: _mdt, _teensy, _amidi (a _circle or another archive: an mdt
# from before 848ac000, or a new submodule this tool doesn't know)
extra=$(sed -n '/^prepare ()/,/^}/p' "$tmp/funcs" | grep -oE '\$\{?_[A-Za-z0-9_]+' | tr -d '${' |
	sort -u | grep -vxE '_mdt|_teensy|_amidi' | tr '\n' ' ' || true)
[[ -z $extra ]] || die "its prepare() uses ${extra% } (sources this tool doesn't provide: Circle? a new submodule?)"
inst=$(readvars "$tmp/upstream" install)
if [[ -n $inst ]]; then
	[[ $inst =~ ^[A-Za-z0-9._-]+$ ]] || die "its install '$inst'"
	raw "port/packaging/arch/$inst" "$tmp/$inst" || die "its install file $inst is missing"
fi
{
	cat <<-EOF
	# Maintainer: arch-builds <https://github.com/hjanetzek/arch-builds>
	# Generated by tools/mdt-recipe.sh from $REPO's port/packaging/arch/PKGBUILD
	# at $sha (committed $date).
	# Don't edit: mdt-release.yml writes it for the commits mdt's CI dispatches.
	# Ours: the sources (mdt and its submodules teensy-audio and arduino_midi_library at the
	# commits it records) and the checksums; prepare(), which puts them in \$srcdir/mdt, is mdt's.
	pkgname=microdexed-touch
	pkgver=$ver
	pkgrel=$rel
	_mdt=$sha
	_teensy=$teensy
	_amidi=$amidi
	EOF
	sed -e '/^__FUNCS__$/,$d' "$tmp/fields"
	cat <<-'EOF'
	source=("mdt-$_mdt.tar.gz::https://github.com/hjanetzek/mdt/archive/$_mdt.tar.gz"
	        "teensy-audio-$_teensy.tar.gz::https://github.com/hjanetzek/teensy-audio/archive/$_teensy.tar.gz"
	        "arduino_midi_library-$_amidi.tar.gz::https://github.com/FortySevenEffects/arduino_midi_library/archive/$_amidi.tar.gz")
	EOF
	echo "sha512sums=('${sums[0]}'"
	printf "            '%s'\n" "${sums[@]:1}" | sed '$s/$/)/'
	echo
	cat "$tmp/funcs"
} >"$tmp/PKGBUILD"

bash --noprofile --norc -n "$tmp/PKGBUILD" || die "the generated PKGBUILD has a syntax error"
[[ $(bash --noprofile --norc -c '. "$1"; echo "$_mdt $_teensy $_amidi $pkgver-$pkgrel ${sha512sums[*]} ${#source[@]}"; declare -F prepare build package | wc -l' - "$tmp/PKGBUILD" | tr '\n' ' ') == "$sha $teensy $amidi $ver-$rel ${sums[*]} 3 3 " ]] ||
	die "the PKGBUILD doesn't read back"
mkdir -p "$(dirname "$out")"
cp "$tmp/PKGBUILD" "$out"
[[ -z ${inst:-} ]] || cp "$tmp/$inst" "$(dirname "$out")/$inst"
echo "${old:-none} $ver-$rel"
if [[ -n $commit ]]; then
	subject=$(gh api "repos/$REPO/commits/$sha" --jq '.commit.message | split("\n")[0]')
	git -C "$(dirname "$out")" add -A "$(dirname "$out")"
	git -C "$(dirname "$out")" commit -q -F - <<-EOF
	microdexed-touch $ver-$rel: $REPO commit ${sha:0:12}

	Written by tools/mdt-recipe.sh (mdt's port/packaging/arch/PKGBUILD at ${sha:0:12}:
	"$subject", committed $date; was ${old:-none}); for ${TRACK_VIA:-a manual run}.
	EOF
fi
