#!/bin/bash
# Compare compile-flag variants of LV2 plugins with lv2bench-midi (docs/compile-flags.md), x86_64,
# in the container arch-builds-bench (never on the host).
#
#   tools/bench/flags-bench.sh setup                      start the container, build lv2bench-midi
#   tools/bench/flags-bench.sh build PKGDIR [VARIANT...]  build a recipe per variant (default: all)
#   tools/bench/flags-bench.sh run RUNS CPU URI...        RUNS rounds, pinned to CPU, every variant
#                                                         built (VARIANTS="A-default ..." to limit)
#   tools/bench/flags-bench.sh stop                       remove the container
#
# Work directory cache/bench/: v/<variant>/pkgs (packages), v/<variant>/root (extracted, LV2_PATH),
# logs/. The recipe is built with makepkg -A (some recipes are aarch64/armv7h-only because Arch has
# the package) and our conf/makepkg-x86_64.conf, the variant's flags as ARCH_BUILDS_CFLAGS (appended
# to Arch's CFLAGS/CXXFLAGS, so a later -O/-march wins). run prints TSV (variant, round, then
# lv2bench's columns); tools/bench/summarize.py FILE makes the table (medians, ratio to A-default).
set -euo pipefail
. "$(dirname "$0")/../lib.sh"
c=arch-builds-bench
W=$ROOT/cache/bench

variants='
A-default=
B-O3=-O3
C-O3-unsafe=-O3 -funsafe-math-optimizations
D-O3-v3=-O3 -march=x86-64-v3
E-O3-v3-unsafe=-O3 -march=x86-64-v3 -funsafe-math-optimizations
F-O2-nofp=-fomit-frame-pointer -momit-leaf-frame-pointer
G-O2-v2=-march=x86-64-v2
H-O2-v3=-march=x86-64-v3
'

case ${1:-} in
setup)
	ensure_image x86_64
	mkdir -p "$W/v" "$W/logs" "$ROOT/cache/src"
	docker run -d --name $c --ulimit nofile=1024:524288 -v "$W:/work" -v "$ROOT/pkgs:/pkgs:ro" \
		-v "$ROOT/cache/src:/srcdest" -v "$ROOT/conf:/conf:ro" -v "$ROOT/tools/bench:/bench:ro" \
		"$IMAGE" sleep infinity
	docker exec $c bash -euc '
		install -m644 /conf/makepkg-x86_64.conf /etc/makepkg.conf.d/arch-builds.conf
		groupadd -g '"$(id -g)"' builder; useradd -m -u '"$(id -u)"' -g builder builder
		pacman -Syu --noconfirm --needed lilv lv2 util-linux git >/dev/null
		sudo -u builder gcc -O2 -DLILV_VERSION=\"0.28.0\" -I/bench -o /work/lv2bench-midi \
			/bench/lv2bench-midi.c $(pkg-config --cflags --libs lilv-0) -lm'
	;;
build)
	pkg=${2:?PKGDIR}; shift 2
	pkg=$(cd "$pkg" && pwd); pkg=${pkg#"$ROOT"/pkgs/}
	name=$(basename "$pkg")
	# makedepends from the recipe (makepkg -s would need them per build anyway)
	deps=$(cd "$ROOT/pkgs/$pkg" && bash -c '. ./PKGBUILD; echo "${makedepends[@]}" "${depends[@]}"')
	docker exec $c pacman -S --noconfirm --needed $deps >/dev/null
	while IFS='=' read -r v flags; do
		[[ -n $v ]] || continue
		[[ $# -eq 0 || " $* " == *" $v "* ]] || continue
		out=/work/v/$v
		if ls "$W/v/$v/pkgs/$name"-*.pkg.tar.zst >/dev/null 2>&1; then echo "have $name $v"; continue; fi
		echo ">> $name $v: $flags"
		docker exec -e NAME="$name" -e PKG="$pkg" -e OUT="$out" -e FLAGS="$flags" -e V="$v" $c bash -euc '
			sudo -u builder mkdir -p $OUT/pkgs $OUT/root
			rm -rf /home/builder/b-$NAME; cp -r /pkgs/$PKG /home/builder/b-$NAME
			chown -R builder: /home/builder/b-$NAME
			cd /home/builder/b-$NAME
			sudo -u builder env SRCDEST=/srcdest PKGDEST=$OUT/pkgs ARCH_BUILDS_CFLAGS="$FLAGS" \
				makepkg -A --noconfirm --cleanbuild --nocheck --noprogressbar \
				> /work/logs/$NAME-$V.log 2>&1 || { echo "FAILED $NAME $V (cache/bench/logs/$NAME-$V.log)"; exit 0; }
			for f in $OUT/pkgs/$NAME-*.pkg.tar.zst; do sudo -u builder bsdtar -xf $f -C $OUT/root usr; done'
	done <<<"$variants"
	;;
run)
	runs=${2:?RUNS} cpu=${3:?CPU}; shift 3
	docker exec -e VARIANTS="${VARIANTS:-}" $c bash -uc '
		runs=$1 cpu=$2; shift 2
		for r in $(seq $runs); do for uri in "$@"; do for d in /work/v/*/; do
			v=$(basename $d)
			[[ -z $VARIANTS || " $VARIANTS " == *" $v "* ]] || continue
			[[ -d $d/root/usr/lib/lv2 ]] || continue
			# timeout: ChowCentaur hung once in 28 instantiations (JUCE, not flag-related)
			line=$(LV2_PATH=$d/root/usr/lib/lv2 timeout 60 taskset -c $cpu /work/lv2bench-midi \
				-b 256 -n 480000 -s 4 "$uri" 2>/dev/null | tail -1)
			[[ -n $line ]] && printf "%s\t%s\t%s\n" "$v" "$r" "$line"
		done; done; done' _ "$runs" "$cpu" "$@"
	;;
stop) docker rm -f $c ;;
*) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 1 ;;
esac
