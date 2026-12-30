#!/bin/bash
# The in-container part of tools/oscairn-test.sh (read it first): "root build|test ARGS" sets
# the container up as root (the test tools, the user builder with the caller's uid, the test
# authority) and runs "builder build|test ARGS" as that user. /w: the work folder,
# /arch-builds: this repository (read only).
set -euo pipefail
who=$1 cmd=$2
shift 2

# as oscairn's ci.yml (build-and-test): the tests build without full LTO, with the Rust release
# CMakeLists.txt pins (tools/install-rust.sh: rustup, its toolchains in /w/rustup, handed to the
# shards with the work folder) and the default C/C++ compiler (GCC). The same in both steps, or
# the tests' cargo runs build again
export HOME=/home/builder CARGO_HOME=/w/cargo RUSTUP_HOME=/w/rustup CARGO_NET_OFFLINE=true
export CARGO_PROFILE_RELEASE_LTO=off CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16 CARGO_PROFILE_RELEASE_DEBUG=0

if [[ $who == root ]]; then
	set -x
	# the build's tools and libraries, and the tests': meson (the LV2 examples), x42-plugins,
	# python's jsonschema, openssl (the test authority)
	pacman -S --noconfirm --needed cmake ninja meson gcc rustup lv2 lilv pkgconf jack2 libsndfile \
		libsamplerate x42-plugins python python-jsonschema openssl curl alsa-lib fontconfig ttf-dejavu unzip git sudo
	# the runner's gid/uid may already exist in the image (-o: share it)
	groupadd -o -g "$HOST_GID" builder
	useradd -o -m -u "$HOST_UID" -g "$HOST_GID" builder
	if [[ $cmd == test ]]; then
		# a throwaway authority for the HTTPS tests (loopback servers), trusted in this container only
		ca=/home/builder/test-ca
		mkdir "$ca"
		openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=Oscairn test authority" \
			-addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign \
			-keyout "$ca/ca.key" -out "$ca/ca.pem" 2>/dev/null
		chown -R builder:builder "$ca"
		trust anchor --store "$ca/ca.pem"
		export OSCAIRN_TEST_CA=$ca
	fi
	set +x
	exec sudo -u builder --preserve-env=CARGO_HOME,RUSTUP_HOME,CARGO_NET_OFFLINE,CARGO_PROFILE_RELEASE_LTO,CARGO_PROFILE_RELEASE_CODEGEN_UNITS,CARGO_PROFILE_RELEASE_DEBUG,OSCAIRN_TEST_CA \
		HOME=/home/builder bash "$0" builder "$cmd" "$@"
fi

if [[ $cmd == build ]]; then
	set -x
	ref=$1
	mkdir -p /w/src /w/logs
	cd /w/src
	curl -fsSL --retry 3 "https://github.com/hjanetzek/oscairn/archive/$ref.tar.gz" | tar xz
	sp=$(sed -n 's/^set(OSCAIRN_SAMPLEPACK_COMMIT \([0-9a-f]\{40\}\))$/\1/p' "oscairn-$ref/CMakeLists.txt")
	[[ -n $sp ]] || { echo "oscairn $ref: no OSCAIRN_SAMPLEPACK_COMMIT in CMakeLists.txt"; exit 1; }
	curl -fsSL --retry 3 "https://github.com/oscairn/samplepack/archive/$sp.tar.gz" | tar xz
	# the LV2 examples oscairn's ci.yml checks out (the eg-sampler Worker tests), and their eg-*
	# bundles (Ubuntu's lv2-examples; Arch's lv2 has none)
	lv2=$(sed -n '/repository: lv2\/lv2/{n;s/.*ref: \([0-9a-f]\{40\}\).*/\1/p;q}' "oscairn-$ref/.github/workflows/ci.yml")
	lv2opts=()
	if [[ -n $lv2 ]]; then
		curl -fsSL --retry 3 "https://github.com/lv2/lv2/archive/$lv2.tar.gz" | tar xz
		mv "lv2-$lv2" upstream-lv2
		meson setup -Dprefix=/w/lv2-eg -Dlv2dir=/w/lv2-eg/lib/lv2 -Dplugins=auto -Ddocs=disabled \
			-Dtests=disabled /w/lv2-build upstream-lv2
		meson install -C /w/lv2-build
		echo "LV2 examples ${lv2:0:12}: $(cd /w/lv2-eg/lib/lv2 && echo *)"
		lv2opts=(-DOSCAIRN_LV2_EXAMPLE_DIR=/w/lv2-eg/lib/lv2 -DOSCAIRN_LV2_SOURCE_DIR=/w/src/upstream-lv2)
	fi
	# the recipe's prepare(): Arch's rust in place of the pinned release, every workspace's crates
	# (it runs cargo with CARGO_HOME=$srcdir/cargo: /w/src/cargo, moved to /w/cargo after)
	(
		# shellcheck disable=SC1091
		. /arch-builds/pkgs/engines/oscairn/PKGBUILD
		_commit=$ref _samplepack=$sp srcdir=/w/src
		# prepare() fetches the crates (git dependencies too): online here, offline after; the
		# pinned Rust first (prepare() then finds that release, nothing to rewrite)
		unset CARGO_NET_OFFLINE
		sh "/w/src/oscairn-$ref/tools/install-rust.sh"
		rustup default "$(sed -n 's/^set(OSCAIRN_RUST_VERSION \([0-9.]*\))$/\1/p' "/w/src/oscairn-$ref/CMakeLists.txt")"
		rustc -V
		prepare
	)
	rm -rf /w/cargo && mv /w/src/cargo /w/cargo
	ln -sfn "oscairn-$ref" /w/src/oscairn
	ln -sfn "samplepack-$sp" /w/src/samplepack
	cd /w/src/oscairn
	start=$SECONDS
	cmake -S . -B /w/build -G Ninja -DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_CXX_SCAN_FOR_MODULES=OFF -DCMAKE_CXX_MODULE_STD=OFF \
		-DFETCHCONTENT_FULLY_DISCONNECTED=ON -DFETCHCONTENT_SOURCE_DIR_SAMPLEPACK=/w/src/samplepack \
		-DOSCAIRN_LV2=ON -DOSCAIRN_ENGINE=ON -DOSCAIRN_JACK=ON -DOSCAIRN_DRIVENBYMOSS=ON "${lv2opts[@]}"
	cmake --build /w/build
	echo "oscairn-test: built in $(((SECONDS - start) / 60)) min; $(df -h --output=used /w | tail -1) in the work folder"
else
	shards=$1 shard=$2 exclude=${3:-} include=${4:-}
	cd /w/src/oscairn
	rc=0
	sh tools/ci-ctest-shard.sh /w/build "$shards" "$shard" "$exclude" tools/ci-costs/release.txt "$include" || rc=$?
	mkdir -p /w/logs
	cp /w/build/Testing/Temporary/LastTest.log "/w/logs/LastTest-shard$shard.log" 2>/dev/null || true
	exit $rc
fi
