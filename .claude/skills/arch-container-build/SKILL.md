---
name: arch-container-build
description: Build and test an arch-builds PKGBUILD in a clean Arch Linux (x86_64) or Arch Linux ARM (aarch64/armv7h, under qemu-user) docker container, never on the CachyOS host; the local pacman repository in out/<arch>/, container and cache conventions, and install tests. Use for every package build or install test in arch-builds.
---

# Building in a clean container

The host is CachyOS (x86-64-v3, its own makepkg.conf and repositories): packages built or installed
there are not Arch packages. Every build runs in a fresh container. Once `tools/build.sh` exists,
use it; this describes what it does (and how to do it by hand until then).

## Conventions

- Containers and images: names start with `arch-builds` (`arch-builds-build-<pkg>`,
  `arch-builds-alarm-aarch64:<date>`). Remove your containers when done (`docker rm`); never touch
  other containers or prune globally.
- `out/<arch>/`: built packages plus the repository database (`repo-add -n -R
  out/<arch>/arch-builds.db.tar.gz out/<arch>/*.pkg.tar.zst`). Mounted read-only as `/repo` in later
  builds, with `[arch-builds]` / `SigLevel = Optional TrustAll` / `Server = file:///repo` *before*
  `[core]` in the container's pacman.conf, so our packages win.
- `cache/src/` (makepkg `SRCDEST`) and `cache/pkg/` (pacman's package cache) as volumes: downloads
  survive containers.
- Build as an unprivileged user inside the container (makepkg refuses root). The container runs as
  root only to install dependencies.

## x86_64

```sh
docker run --rm --name arch-builds-build-foo \
  -v "$PWD/pkgs/lv2/foo:/build/src:ro" -v "$PWD/out/x86_64:/repo" \
  -v "$PWD/cache/src:/srcdest" -v "$PWD/cache/pkg:/var/cache/pacman/pkg" \
  -v "$PWD/conf:/conf:ro" docker.io/archlinux/archlinux:latest bash -euc '
    pacman -Syu --noconfirm --needed base-devel
    useradd -m builder; echo "builder ALL=(ALL) NOPASSWD: /usr/bin/pacman" > /etc/sudoers.d/builder
    cp -r /build/src /home/builder/pkg; chown -R builder /home/builder/pkg /srcdest
    cd /home/builder/pkg
    sudo -u builder env SRCDEST=/srcdest PKGDEST=/repo makepkg --syncdeps --noconfirm --cleanbuild
'
repo-add -n -R out/x86_64/arch-builds.db.tar.gz out/x86_64/*.pkg.tar.zst   # host's repo-add is fine
```

(The `/repo` mount needs to be writable by the container's builder uid; fix ownership afterwards
with a `chown` inside the container, since there's no sudo on the host.) Add the `[arch-builds]`
repository to pacman.conf before `pacman -Syu` when the package depends on our packages.

## aarch64 / armv7h (Arch Linux ARM)

There's no official ALARM docker image. Import the root filesystem:

```sh
mkdir -p cache/alarm && cd cache/alarm
curl -fLO http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz
curl -fLO http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz.md5   # and .sig: check it
md5sum -c ArchLinuxARM-aarch64-latest.tar.gz.md5
docker import --platform linux/arm64 ArchLinuxARM-aarch64-latest.tar.gz arch-builds-alarm-aarch64:$(date +%Y%m%d)
```

Then the same `docker run` with `--platform linux/arm64` and that image; first `pacman-key --init
&& pacman-key --populate archlinuxarm`. qemu-user binfmt is registered on this host: it works but is
5-20x slower than native; prefer small packages locally, big ones on arm64 runners later. armv7h:
`ArchLinuxARM-armv7-latest.tar.gz`, `--platform linux/arm/v7`.

Build aarch64 packages against ALARM's repositories (they lag behind Arch's), never mix x86_64 Arch
packages in.

## Testing a package

- `namcap PKGBUILD` and `namcap out/<arch>/foo-*.pkg.tar.zst` in a container (`pacman -S namcap`).
- Install test: a fresh container, `[arch-builds]` added, `pacman -Syu --noconfirm foo`, then run
  what the package provides (`lv2ls | grep foo` for LV2 plugins, `lv2info <uri>`; for zynthian:
  start it headless, see docs/iterations.md 5).
- Report what you ran and what you saw; a build that didn't run in a container isn't tested.
