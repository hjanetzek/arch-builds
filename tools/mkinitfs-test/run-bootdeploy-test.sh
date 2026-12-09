#!/bin/bash
set -euo pipefail
. "$(dirname "$0")/../lib.sh"
ensure_image x86_64
docker run --rm --name arch-builds-mkinitfs-bootdeploy -v "$ROOT/out/x86_64:/repo:ro" \
	-v "$ROOT/cache/pkg/x86_64:/var/cache/pacman/pkg" \
	-v "$ROOT/tools/mkinitfs-test:/test:ro" \
	-e ARCH=x86_64 -e ARCH_BUILDS_PUBLISHED= "$IMAGE" \
	bash -euc "{ $CONTAINER_PACMAN_SETUP } >/dev/null 2>&1; /test/bootdeploy-test.sh"
