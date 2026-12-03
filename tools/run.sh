#!/bin/bash
# Run a command as root in a fresh Arch Linux container with out/<arch>/ as the [arch-builds]
# repository (before [core]), e.g. an install test:
#
#   tools/run.sh [--arch x86_64] 'pacman -S --noconfirm foo-lv2 lilv && lv2ls | grep foo'
#
# The container (arch-builds-run-<pid>) is removed afterwards; out/ is mounted read-only.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

arch=x86_64
[[ ${1:-} == --arch ]] && { arch=$2; shift 2; }
(($# == 1)) || die "usage: $0 [--arch ARCH] 'COMMANDS'"
mkdir -p "$ROOT/out/$arch" "$ROOT/cache/pkg/$arch"
ensure_image "$arch"
c=arch-builds-run-$$
trap 'docker rm -f "$c" >/dev/null 2>&1 || true' EXIT
docker run --rm --name "$c" \
	-v "$ROOT/out/$arch:/repo:ro" \
	-v "$ROOT/cache/pkg/$arch:/var/cache/pacman/pkg" \
	"$IMAGE" bash -euc "{ $CONTAINER_PACMAN_SETUP } >/dev/null"$'\n'"$1"
