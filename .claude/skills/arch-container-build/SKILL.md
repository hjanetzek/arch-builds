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
  `arch-builds-aarch64:<date>`). Remove your containers when done (`docker rm`); never touch
  other containers or prune globally.
- `out/<arch>/`: built packages plus the repository database (`repo-add -n -R
  out/<arch>/arch-builds.db.tar.gz out/<arch>/*.pkg.tar.zst`). Mounted read-only as `/repo` in later
  builds, as `[arch-builds-local]` / `SigLevel = Optional TrustAll` (symlinks in `/localrepo`:
  pacman wants `<repo name>.db`) *before* `[core]` in the container's pacman.conf, so our packages
  win.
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

`tools/build.sh PKGDIR --arch aarch64` (and `tools/run.sh --arch aarch64`). There's no official
ALARM docker image: `ensure_image` (tools/lib.sh) downloads `ArchLinuxARM-<arch>-latest.tar.gz` to
`cache/alarm/`, checks its md5 and its signature (key `68B3537F39A313B3E574D06777193F152BDBE6A6`,
`keys/archlinuxarm.asc`), `docker import`s it and commits `arch-builds-aarch64:<date>` with the
keyring populated, kernel/firmware removed, base-devel and git. What differs from x86_64:
- **qemu-user locally:** this host's binfmt entries lack the F flag, so the static interpreter is
  mounted into the container (`DOCKER_ARCH_OPTS`); 5-20x slower than native (edrumsynth-lv2: 3.5 min
  vs. 0.3 on the arm64 runner). Prefer CI (`.github/workflows/build.yml`, `ubuntu-24.04-arm`, native)
  for anything bigger than a smoke test.
- **pacman's sandbox:** Landlock fails in containers (qemu doesn't implement it; GitHub's runner
  says "Operation not permitted"): `DisableSandboxFilesystem` in the image, as the official
  archlinux image has (under qemu also `DisableSandboxSyscalls`).
- **ALARM's makepkg.conf:** `!lto` (kept, `conf/makepkg-aarch64.conf`), `PKGEXT=.pkg.tar.xz`
  (changed to `.zst`), the user `alarm` with uid 1000 (build.sh removes it).
- **armv7h:** `ArchLinuxARM-armv7-latest.tar.gz`, `--platform linux/arm/v7`. GitHub's arm64 runners
  (Neoverse-N2) run AArch32 code natively; inside, `uname -m` says `aarch64` (no linux32
  personality), which builds that look at it may need `setarch linux32` for.

Build aarch64 packages against ALARM's repositories (they lag behind Arch's), never mix x86_64 Arch
packages in.

## The published repository

CI publishes to the releases `x86_64` / `aarch64` (`tools/ci-publish.sh`). `build.sh --published`
and `run.sh --published` add it as `[arch-builds]` after the local `out/<arch>/` (which is
`[arch-builds-local]` inside the container), so dependencies built earlier come from there.

## Testing a package

- `namcap PKGBUILD` and `namcap out/<arch>/foo-*.pkg.tar.zst` in a container (`pacman -S namcap`).
- Install test: a fresh container, `[arch-builds]` added, `pacman -Syu --noconfirm foo`, then run
  what the package provides (`lv2ls | grep foo` for LV2 plugins, `lv2info <uri>`; for zynthian:
  start it headless, see docs/iterations.md 5).
- Report what you ran and what you saw; a build that didn't run in a container isn't tested.
