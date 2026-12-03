#!/bin/bash
# Run a command as root in a fresh Arch Linux container with out/<arch>/ as the [arch-builds]
# repository (before [core]), e.g. an install test:
#
#   tools/run.sh [--arch x86_64] [--published] 'pacman -S --noconfirm foo-lv2 lilv && lv2ls | grep foo'
#
# --published adds the published repository (the GitHub release <arch>) after the local one.
# The container (arch-builds-run-<pid>) is removed afterwards; out/ is mounted read-only.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

arch=x86_64 published=
while (($# > 1)); do
	case $1 in
	--arch) arch=$2; shift 2 ;;
	--published) published=1; shift ;;
	*) break ;;
	esac
done
(($# == 1)) || die "usage: $0 [--arch ARCH] [--published] 'COMMANDS'"
mkdir -p "$ROOT/out/$arch" "$ROOT/cache/pkg/$arch"
ensure_image "$arch"
c=arch-builds-run-$$
trap 'docker rm -f "$c" >/dev/null 2>&1 || true' EXIT
docker run --rm --name "$c" "${DOCKER_ARCH_OPTS[@]}" \
	-v "$ROOT/out/$arch:/repo:ro" \
	-v "$ROOT/keys:/keys:ro" \
	-e ARCH="$arch" -e ARCH_BUILDS_PUBLISHED="$published" \
	-v "$ROOT/cache/pkg/$arch:/var/cache/pacman/pkg" \
	"$IMAGE" bash -euc "{ $CONTAINER_PACMAN_SETUP } >/dev/null"$'\n'"$1"
