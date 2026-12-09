#!/bin/bash
# Host side: (re)create the container arch-builds-mkinitfs-rootfs and run build-rootfs.sh in it.
set -euo pipefail
. "$(dirname "$0")/../lib.sh"
ensure_image x86_64
docker rm -f arch-builds-mkinitfs-rootfs >/dev/null 2>&1 || true
docker run --name arch-builds-mkinitfs-rootfs -v "$ROOT/out/x86_64:/repo:ro" \
	-v "$ROOT/cache/pkg/x86_64:/var/cache/pacman/pkg" \
	-v "$ROOT/tools/mkinitfs-test:/test:ro" \
	-e ARCH=x86_64 -e ARCH_BUILDS_PUBLISHED= "$IMAGE" \
	bash -euc "{ $CONTAINER_PACMAN_SETUP } >/dev/null 2>&1; /test/build-rootfs.sh"
