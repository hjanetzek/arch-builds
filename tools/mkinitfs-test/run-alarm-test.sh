#!/bin/bash
# Host side: alarm-test.sh in an ALARM aarch64 container (qemu-user; slow). Needs in
# cache/mkinitfs-research/: mkinitfs-arm64 (a checkout of postmarketos-mkinitfs with
# pkgs/base/postmarketos-mkinitfs' patch, built in an x86_64 container with
# GOFLAGS="-mod=mod -buildvcs=false" GOARCH=arm64 CGO_ENABLED=0 go build -o mkinitfs-arm64
# ./cmd/mkinitfs) and unudhcpd/ (a checkout of unudhcpd). The x86_64 "any" packages from out/.
set -euo pipefail
. "$(dirname "$0")/../lib.sh"
ensure_image aarch64
docker run --rm --name arch-builds-mkinitfs-alarm "${DOCKER_ARCH_OPTS[@]}" \
	-v "$ROOT/out/x86_64:/repo-x86_64:ro" \
	-v "$ROOT/cache/pkg/aarch64:/var/cache/pacman/pkg" \
	-v "$ROOT/cache/mkinitfs-research:/research:ro" \
	-v "$ROOT/tools/mkinitfs-test:/test:ro" \
	-e ARCH=aarch64 -e ARCH_BUILDS_PUBLISHED= "$IMAGE" \
	bash -euc "{ $CONTAINER_PACMAN_SETUP } >/dev/null 2>&1; /test/alarm-test.sh"
