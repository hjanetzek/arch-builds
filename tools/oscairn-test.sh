#!/bin/bash
# oscairn's tests (ctest) at a commit of hjanetzek/oscairn, in a fresh Arch Linux container, never
# on the host: CI's oscairn-test.yml (oscairn's fork CI dispatches it in place of its Ubuntu jobs).
#
#   tools/oscairn-test.sh build WORKDIR REF
#   tools/oscairn-test.sh test WORKDIR SHARDS SHARD [EXCLUDE [INCLUDE]]
#
# build: the source archive of REF and samplepack at the commit its CMakeLists.txt pins (in
# WORKDIR/src; the LV2 examples at the commit oscairn's ci.yml checks out, their eg-* bundles
# built into WORKDIR/lv2-eg: Arch's lv2 has none), prepared by the recipe's own prepare()
# (pkgs/engines/oscairn/PKGBUILD: every cargo workspace's crates fetched into WORKDIR/cargo)
# after the pinned Rust release (the commit's tools/install-rust.sh: rustup, WORKDIR/rustup),
# configured with GCC as oscairn's ci.yml (Release, OSCAIRN_LV2, _ENGINE, _JACK,
# _DRIVENBYMOSS; no UI) and built offline: all targets, the tests' fixtures, workers and tools.
# As oscairn's ci.yml, cargo's release profile without LTO and with 16 codegen units for the
# tests (samplepack keeps its LTO).
# test: one shard of SHARDS (counted from 0) of that build (WORKDIR as build left it, at the same
# path in the container, /w), through oscairn's tools/ci-ctest-shard.sh with its costs
# (tools/ci-costs/release.txt); EXCLUDE and INCLUDE are ctest regexes. The HTTPS tests get a
# throwaway authority, trusted in the container only (OSCAIRN_TEST_CA). ctest's log in
# WORKDIR/logs/. The in-container part: tools/oscairn-test-container.sh.
# The container runs the build and the tests as the caller's uid (WORKDIR stays the caller's),
# with --shm-size=1g.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

cmd=${1:-} work=${2:-}
[[ ($cmd == build && $# == 3) || ($cmd == test && $# -ge 4 && $# -le 6) ]] ||
	{ sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 2; }
mkdir -p "$work"
work=$(cd "$work" && pwd)
shift 2
ensure_image x86_64

docker run --rm --name "arch-builds-oscairn-test-$$" "${DOCKER_ARCH_OPTS[@]}" --shm-size=1g \
	--ulimit nofile=1024:524288 \
	-v "$work:/w" -v "$ROOT:/arch-builds:ro" \
	-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" -e ARCH=x86_64 \
	"$IMAGE" bash -euc "$CONTAINER_PACMAN_SETUP"'
		exec bash /arch-builds/tools/oscairn-test-container.sh root "$@"' - "$cmd" "$@"
