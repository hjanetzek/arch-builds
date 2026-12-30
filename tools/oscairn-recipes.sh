#!/bin/bash
# Write pkgs/clap/oscairn-<name>/PKGBUILD for Oscairn's CLAP plugins (github.com/oscairn) at their
# newest release tag (vX.Y.Z; other tags such as yamaha-v0.1.1 or roland-v0.1.0 are model packages,
# not the plugin), built from source with Arch's rust. The tracker for them: track.yml runs it
# with --commit after tools/track-branches.sh, so a new release tag becomes a new pkgver.
#
#   tools/oscairn-recipes.sh [--commit] [--force] [--tag NAME=vX.Y.Z] [NAME...]
#
# NAME: effects, va, fm, organ, sampler, arpeggiator, matriarch, piano, ep (default: all).
# A recipe whose pkgver is already the newest tag is left alone (--force: written anyway, for a
# change of this script; pkgrel goes up then). --tag pins one plugin's tag.
# Prints "<recipe dir> <old tag> <new tag> <version>" per written recipe on stdout (track.yml's
# format); --commit commits each (TRACK_VIA: who ran it, for the message).
#
# What the recipe does (the plugins' own tools/release/build.sh, minus rustup):
# - the GitHub archive of the tag, plus one archive per git submodule at the tag's gitlink
#   (oscairn-clap in va and fm: a path dependency; samplepack in sampler: only its LICENSE is
#   used), as tools/gh-submodule-sources.py would give them;
# - rust-toolchain.toml (a pinned 1.95.0 for rustup) removed: Arch's rust builds it;
# - cargo fetch --locked in prepare() (the crates and the pinned git dependencies on
#   oscairn/oscairn's SDK, va-dsp, samplepack, oscairn-clap), then an offline build of the one
#   cdylib crate (effects: oscairn-effects, not its compare tool);
# - the .clap and the plugin's Layouts/ in their own folder, /usr/lib/clap/oscairn-<name>/:
#   Oscairn reads a plugin's layouts from Layouts/ beside its build file (oscairn
#   core/layout/rust/src/lib.rs `layouts`, docs/layout-file.md "Where the files live"), and CLAP
#   hosts (Oscairn's discovery.rs, zynthian's zynthian_clap.py, clapjack) search /usr/lib/clap
#   recursively. Directly in /usr/lib/clap they'd share /usr/lib/clap/Layouts/ with every other
#   plugin there (oscairn's own basic-synth installs its plain layout files in it).
# - the licences the release ships (release.conf's LICENSE_FILES, SDK_LICENSE_FILES from the
#   oscairn/oscairn checkout cargo fetched) in /usr/share/licenses/<pkgname>/, by their names
#   in the release's licenses.tar.gz.
# Not packaged: the init library (<name>-init.olib, made by tools/release/init_library.py from
# the built plugin) and Types/: Oscairn reads item types and libraries only from the user's data
# folder (~/.local/share/oscairn), where installing a package from its Library puts them; there's
# no system folder for them.
#
# Needs curl, sha512sum, git and gh (GitHub's API: the submodules' gitlinks; GH_TOKEN in CI).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

# name, cargo package, its library (lib<name>.so), release.conf's path, licences, description
PLUGINS="
effects     oscairn-effects     oscairn_effects     release/release.conf        AGPL-3.0-or-later,MIT               Oscairn's effects (reverb, EQ, delay, dynamics, tremolo and rotary, chorus, amp chain, vocoder) in one CLAP file
va          va-clap             va_clap             tools/release/release.conf  AGPL-3.0-or-later,MIT               Oscairn VA: a virtual-analog CLAP synthesizer
fm          fm-clap             fm_clap             tools/release/release.conf  AGPL-3.0-or-later,MIT               Oscairn FM: an eight-operator FM CLAP synthesizer
organ       oscairn-organ       oscairn_organ       tools/release/release.conf  AGPL-3.0-or-later,MIT               Oscairn Organ: a tonewheel and transistor organ CLAP instrument
sampler     oscairn-sampler     oscairn_sampler     tools/release/release.conf  AGPL-3.0-or-later,MIT,BSD-2-Clause  Oscairn Sampler: a sample-playback CLAP instrument
arpeggiator oscairn-arpeggiator oscairn_arpeggiator tools/release/release.conf  MIT                                 Oscairn Arpeggiator: a phrase-based arpeggiator CLAP note effect
matriarch   oscairn-matriarch   oscairn_matriarch   tools/release/release.conf  AGPL-3.0-or-later,MIT               Oscairn Matriarch: a semi-modular 4-voice paraphonic analog CLAP synthesizer
piano       oscairn-piano       oscairn_piano       tools/release/release.conf  AGPL-3.0-or-later,MIT,BSD-2-Clause  Oscairn Piano: a physically modeled, hybrid and sampled acoustic piano CLAP instrument
ep          oscairn-ep          oscairn_ep          tools/release/release.conf  AGPL-3.0-or-later,MIT,BSD-2-Clause  Oscairn EP: a modeled electric piano (tine, reed, clavinet) CLAP instrument
"

commit='' force='' names=() pins=()
while (($#)); do
	case $1 in
	--commit) commit=1 ;;
	--force) force=1 ;;
	--tag) pins+=("$2"); shift ;;
	-*) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 2 ;;
	*) names+=("$1") ;;
	esac
	shift
done
die() { echo "oscairn-recipes: $*" >&2; exit 1; }
note() { echo "oscairn-recipes: $*" >&2; }
via=${TRACK_VIA:-a manual run}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pkgvar() { # FILE EXPRESSION
	bash --noprofile --norc -c '. "$1" >/dev/null 2>&1; eval "printf %s \"$2\""' - "$1" "$2"
}
fetch() { # URL: its sha512 (the archive has to unpack)
	curl -fsSL --retry 3 -o "$tmp/a.tar.gz" "$1" || die "can't download $1"
	tar -tzf "$tmp/a.tar.gz" >/dev/null || die "$1 doesn't unpack"
	sha512sum "$tmp/a.tar.gz" | cut -d' ' -f1
}

found=
while read -r name crate lib conf lics desc; do
	[[ -n $name ]] || continue
	if ((${#names[@]})); then
		[[ " ${names[*]} " == *" $name "* ]] || continue
	fi
	found=1
	repo=oscairn/$name pkgname=oscairn-$name
	dir=pkgs/clap/$pkgname f=pkgs/clap/$pkgname/PKGBUILD
	tag=
	for t in ${pins[@]+"${pins[@]}"}; do [[ ${t%%=*} == "$name" ]] && tag=${t#*=}; done
	if [[ -z $tag ]]; then
		tag=$(git ls-remote --tags --refs "https://github.com/$repo" |
			sed -n 's|.*refs/tags/\(v[0-9]\+\.[0-9]\+\.[0-9]\+\)$|\1|p' | sort -V | tail -1)
	fi
	[[ $tag =~ ^v([0-9]+\.[0-9]+\.[0-9]+)$ ]] || die "$repo: no release tag ('$tag')"
	ver=${BASH_REMATCH[1]} rel=1 old=none
	if [[ -f $f ]]; then
		oldver=$(pkgvar "$f" '$pkgver') oldrel=$(pkgvar "$f" '$pkgrel') old=v$oldver
		if [[ $oldver == "$ver" && -z $force ]]; then
			note "$pkgname: $repo $tag, as the recipe"
			continue
		fi
		if [[ $(printf '%s\n' "$oldver" "$ver" | sort -V | tail -1) != "$ver" ]]; then
			note "$pkgname: $repo $tag is older than the recipe's $oldver: skipped"
			continue
		fi
		[[ $oldver != "$ver" ]] || rel=$((oldrel + 1))
	fi

	# the submodules at the tag: path, GitHub repository, gitlink
	subs=()
	if gm=$(gh api "repos/$repo/contents/.gitmodules?ref=$tag" --jq .content 2>/dev/null) &&
		base64 -d <<<"$gm" >"$tmp/gitmodules" && [[ -s $tmp/gitmodules ]]; then
		while read -r key path; do
			url=$(git config -f "$tmp/gitmodules" "${key%.path}.url")
			[[ $url =~ ^https://github.com/([^/]+/[^/]+)$ ]] || die "$repo: submodule $path at $url isn't on GitHub"
			srepo=${BASH_REMATCH[1]%.git}
			sha=$(gh api "repos/$repo/contents/$path?ref=$tag" --jq 'select(.type == "submodule") | .sha')
			[[ $sha =~ ^[0-9a-f]{40}$ ]] || die "$repo $tag: no gitlink at $path"
			subs+=("$path $srepo $sha")
		done < <(git config -f "$tmp/gitmodules" --get-regexp '^submodule\..*\.path$')
	fi

	note "$pkgname: $repo $tag (recipe: $old), ${#subs[@]} submodule(s)"
	sums=("$(fetch "https://github.com/$repo/archive/refs/tags/$tag.tar.gz")")
	vars='' srcs='' moves=''
	for s in ${subs[@]+"${subs[@]}"}; do
		read -r path srepo sha <<<"$s"
		var=_sub_$(tr -c 'a-zA-Z0-9\n' _ <<<"$path")
		base=${srepo#*/}
		vars+="$var=$sha"$'\n'
		srcs+=$'\n'"        \"$base-\$$var.tar.gz::https://github.com/$srepo/archive/\$$var.tar.gz\""
		moves+=$'\t'"rm -rf $path && mv \"\$srcdir\"/$base-\$$var $path"$'\n'
		sums+=("$(fetch "https://github.com/$srepo/archive/$sha.tar.gz")")
	done
	licarr=$(sed "s/^/'/; s/,/' '/g; s/\$/'/" <<<"$lics")
	sumlines=$(printf "'%s'\n" "${sums[@]}" | sed '2,$s/^/            /')

	{
		cat <<EOF
# Maintainer: arch-builds <https://github.com/hjanetzek/arch-builds>
# Generated by tools/oscairn-recipes.sh (don't edit; change the script, it says how and why):
# $repo's release tag $tag, built from source with Arch's rust; new tags come with track.yml.
# The .clap and its Layouts/ in /usr/lib/clap/$pkgname/ (Oscairn reads a plugin's layouts
# beside its build file). Not packaged: the release's init library (.olib) and Types/, which
# Oscairn reads only from the user's data folder.
pkgname=$pkgname
pkgver=$ver
pkgrel=$rel
_crate=$crate
_lib=$lib
_conf=$conf
${vars}pkgdesc="$desc"
arch=('x86_64' 'aarch64')
url="https://github.com/$repo"
license=($licarr)
groups=('oscairn-plugins')
depends=('glibc' 'libgcc')
makedepends=('rust')
source=("\$pkgname-\$pkgver.tar.gz::https://github.com/$repo/archive/refs/tags/v\$pkgver.tar.gz"$srcs)
sha512sums=($sumlines)

prepare() {
	cd "\$srcdir/$name-\$pkgver"
${moves}	# pins 1.95.0 for rustup; Arch's rust (newer) builds it
	rm -f rust-toolchain.toml
	export CARGO_HOME="\$srcdir"/cargo
	cargo fetch --locked --target "\$(rustc -vV | sed -n 's/host: //p')"
}

build() {
	cd "\$srcdir/$name-\$pkgver"
	export CARGO_HOME="\$srcdir"/cargo
	cargo build --release --frozen -p "\$_crate"
}

package() {
	cd "\$srcdir/$name-\$pkgver"
EOF
		cat <<'EOF'
	local dir="$pkgdir"/usr/lib/clap/$pkgname lic="$pkgdir"/usr/share/licenses/$pkgname src name f
	install -Dm755 target/release/lib$_lib.so "$dir/$pkgname.clap"
	if [[ -d Layouts ]]; then
		cp -r --no-preserve=mode,ownership Layouts "$dir"/
		find "$dir"/Layouts -type d -exec chmod 755 {} + -o -type f -exec chmod 644 {} +
	fi
	# the release's licence files (its licenses.tar.gz): this repository's, then the SDK's from
	# the oscairn/oscairn checkout cargo fetched
	while IFS== read -r src name; do
		[[ -n $src ]] || continue
		install -Dm644 "$src" "$lic/$name"
	done < <(bash --noprofile --norc -c '. "$1"; printf "%s\n" $LICENSE_FILES' - "$_conf")
	while IFS== read -r src name; do
		[[ -n $src ]] || continue
		f=$(find "$srcdir"/cargo/git/checkouts -path "*/$src" -print -quit)
		[[ -n $f ]] || { error "the SDK's $src isn't in cargo's checkouts"; return 1; }
		install -Dm644 "$f" "$lic/$name"
	done < <(bash --noprofile --norc -c '. "$1"; printf "%s\n" $SDK_LICENSE_FILES' - "$_conf")
}
EOF
	} >"$tmp/PKGBUILD"
	bash --noprofile --norc -n "$tmp/PKGBUILD" || die "$pkgname: the generated PKGBUILD has a syntax error"
	n=$((${#subs[@]} + 1))
	[[ $(pkgvar "$tmp/PKGBUILD" '$pkgname $pkgver-$pkgrel ${#source[@]} ${#sha512sums[@]}') == "$pkgname $ver-$rel $n $n" ]] ||
		die "$pkgname: the generated PKGBUILD doesn't read back"
	mkdir -p "$dir"
	cp "$tmp/PKGBUILD" "$f"
	echo "$dir $old $tag $ver-$rel"
	if [[ -n $commit ]]; then
		git add "$f"
		git commit -q -F - <<-EOF
		$pkgname $ver-$rel: $repo $tag

		$repo's release tag $tag (the recipe had $old); written by tools/oscairn-recipes.sh for
		$via.
		EOF
	fi
done <<<"$PLUGINS"
[[ -n $found ]] || die "no plugin ${names[*]}"
