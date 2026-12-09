#!/bin/bash
# Host side: export arch-builds-mkinitfs-rootfs and assemble the disk image in a container.
set -euo pipefail
. "$(dirname "$0")/../lib.sh"
ensure_image x86_64
out=/mnt/ssd860/qemu/arch-builds-mkinitfs
docker export arch-builds-mkinitfs-rootfs | docker run --rm -i --name arch-builds-mkinitfs-assemble \
	-v "$ROOT/cache/pkg/x86_64:/var/cache/pacman/pkg" \
	-v "$ROOT/tools/mkinitfs-test:/test:ro" -v "$out:/out" \
	-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" "$IMAGE" /test/assemble.sh
