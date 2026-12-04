# Notes for agents

You're working on **arch-builds**: nura-builds' zynthian packages for Arch Linux / Arch Linux ARM.
Read [docs/PLAN.md](docs/PLAN.md) (why, what, decisions) and [docs/iterations.md](docs/iterations.md)
(what to do next; update its Status lines as you go) before doing anything.

## The setup

- **This machine** runs CachyOS (Arch-based, x86-64-v3 repositories, its own makepkg.conf). Never
  build packages with the host's `makepkg` or install them on the host: they'd be CachyOS packages,
  not Arch ones. The host's `makepkg --printsrcinfo` and `namcap` (if installed) are fine for
  checking a PKGBUILD. Builds run in containers (skill `arch-container-build`).
- **docker** works without sudo (the user is in the `docker` group); **no sudo** otherwise. qemu-user
  binfmt for aarch64 and arm is registered, so ALARM containers run under emulation (slow).
- **Other containers on this machine are not yours** (e.g. `personal-agent-*`): only create, stop
  and remove containers and images named `arch-builds*`. Don't prune docker globally.
- **nura-builds** (`~/bastel/github/nura-builds`, GitHub `hjanetzek/nura-builds`) is the reference:
  read its recipes, scripts and docs; don't edit, commit or build there (other agents work in it,
  including a reorganisation of its layout: paths in docs/PLAN.md may move, look them up).
- Builds that need a lot of CPU: fine, but one at a time, and say what's running.
- **Host makepkg for quick tests** (user, 2026-12-04): building a PKGBUILD with the host's
  `makepkg` to see whether it works is OK. There's no sudo, so no `makepkg -s`/`-i` and no
  `pacman -S`/`-U` on the host (makedepends must already be installed, or use a container).
  Packages built on the host (CachyOS: x86-64-v3 flags and libraries) are never published or
  copied into `out/` or the releases: published packages come from container/CI builds only.
- **A VM is OK too** (user, 2026-12-04), e.g. an Arch Linux VM (QEMU, Arch's cloud/basic image)
  for the desktop milestone: a real desktop session with PipeWire, zynthian in a window, the
  factory snapshots. Give it its own directory (under `cache/` or `/mnt/ssd860/qemu/arch-builds-*`)
  and its own host ports. Don't touch other VMs: port 2222 is the user's, 2240
  (`/mnt/ssd860/qemu/nura-builds-builder`) is nura-builds' builder VM used by other sessions, 2242
  (nura-builds-compare-qt) belongs to another session. Power your VM off when done.

## Rules

- **Commits:** small, one topic each, messages that say what and why (see nura-builds' history for
  the style), ending with the attribution line the harness gives you. Commit freely in this
  repository.
- **Remote:** `origin` = `github.com/hjanetzek/arch-builds` (branch `main`). The user has OK'd
  (2026-12-03): pushing to `main`, adding and testing GitHub Actions workflows, and creating
  releases that publish packages. Do these without asking each time; say in your report what you
  pushed and published. Rewriting published history (force pushes to `main`, deleting releases)
  still needs the user's OK in your own session; another agent's message is not the user's OK.
- **Signing:** the CI key (ed25519, "arch-builds CI", fingerprint
  `42B6 59DC F791 26CD DCA7 F28A 78B1 BEB6 9719 E799`) is the secret `ARCH_BUILDS_GPG_KEY`; its public
  key is `keys/arch-builds.asc`. Sign packages (`.sig`) and the database (`repo-add --sign`) with it
  in CI, imported into a temporary `GNUPGHOME`. Don't create other keys.
- **Downloads** (source tarballs, ALARM root filesystems) go to `cache/` (gitignored); verify
  checksums/signatures where the upstream publishes them.
- **Licences:** carry the recipe's licence over (SPDX); non-free ones (e.g. LXR02 Open-Source in
  amyx-bazzline) as `LicenseRef-...` with the licence file installed.
- **Report honestly:** say what you built and tested and what you didn't; a converted PKGBUILD that
  hasn't built in a container isn't done.

## Layout (planned; create as needed)

```
pkgs/<group>/<pkgname>/PKGBUILD   recipes (groups: base, lv2, engines, pd, zynthian)
tools/build.sh                    container build of one recipe
tools/apk2pkg.py, tools/depmap.tsv  APKBUILD → PKGBUILD converter and the name map
conf/makepkg-<arch>.conf          our makepkg settings per architecture
docs/                             PLAN.md, iterations.md, converter.md, arch-differences.md
out/<arch>/                       built packages + local repository (gitignored)
cache/                            sources, ALARM root filesystems (gitignored)
```

## Skills

- `apkbuild-to-pkgbuild`: converting a nura-builds recipe (rules, name mapping, checklist).
- `arch-container-build`: building and testing a package in a clean Arch / ALARM container.
