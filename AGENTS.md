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
- **Missing dev tools on the host** (user, 2026-12-04): stop and ask the user to install them (name
  the Arch package and why); no workarounds or substitutes. There's no sudo for agents.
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
- **A VM is OK too** (user, 2026-12-04), e.g. an Arch Linux VM for the desktop milestone (a real
  desktop session with PipeWire, zynthian in a window, the factory snapshots). Conventions agreed
  with zynthian-ui's qt6-port session, whose base-VM scripts are the model
  (`~/bastel/github/zynthian-ui/tools/vm_base.sh`, `vm_new.sh`, `vm_common.sh`, `run_qemu.sh`,
  docs/qemu-testing.md "The base VM"; read-only for us; copy the pattern into a small arch-builds
  script, `vm_common.sh` may be sourced):
  - base images in `/mnt/ssd860/qemu/arch-base/arch-base-YYYYMMDD[-N].qcow2` with an
    `arch-base-current` symlink and our own lock there (`/mnt/ssd860/qemu/base/` and its `.lock`
    are qt6-port's: never write there, never run their gc/refresh). Base = Arch cloud image +
    cloud-init (user, SSH key, a PipeWire desktop); refresh = `pacman -Syu`; one create/refresh at
    a time.
  - one directory per VM directly under `/mnt/ssd860/qemu/` (e.g. `arch-builds-desktop/`) with
    `disk.qcow2` (`qemu-img create -f qcow2 -b <the concrete base file, not the symlink> -F qcow2`)
    and `vm.env` in qt6-port's format (`BASE=`, `SSH_PORT=`, `WEB_PORT=`, `WS_PORT=`), so their
    port allocator sees ours.
  - ports: SSH 2600+, others 8800+/9000+ (qt6-port uses 2400-2599, 8200-8399, 8600-8799; fixed
    VMs below 2400 and 8370-8499). Never touch the fixed VMs: 2222 (the user's), 2240
    (nura-builds-builder), 2242 (nura-builds-compare-qt), nura-builds-test, the compare pairs,
    zynthianos-x86. Power your VM off when done (a guest poweroff can hang: wait ~90 s, then kill).
  - the zynthian test VM base (no KDE: greetd + cage + zynthian's Qt UI, the test dependencies) is
    `/mnt/ssd860/qemu/arch-zynthian/` next to `arch-base/`; `tools/vm.sh` is the command line for
    both (docs/test-vm.md).
  - new VMs (user, 2026-12-19): a descriptive name (6-40 characters of a-z 0-9 -, at least one
    hyphen, e.g. `qt6-compare-tk`), `--owner` (your session's name) and `--purpose` (one line):
    `tools/vm.sh new --owner WHO --purpose TEXT NAME`. `tools/vm.sh list` shows who runs what,
    `tools/vm.sh idle` the running VMs nobody used for 12 h.
  - lessons from qt6-port: flatten a fresh base by booting it once as an overlay, then
    `qemu-img convert` (trims don't shrink a standalone qcow2), `discard=unmap`; OpenGL needs a
    render node (`/dev/dri/renderD128`, egl-headless when headless): fail clearly, no silent
    software fallback; user-mode hostfwd reaches the guest's 10.0.2.15, so guest services listen on
    0.0.0.0 (zynthian's websocket: `ZYNTHIAN_UI_WS_BIND=0.0.0.0`), forwards bind to host 127.0.0.1;
    firewall off in test VMs; ALSA sequencer queues on the 1 ms system timer for MIDI timing
    (zynthian-ui `tools/qemu_setup.sh`); remove stale `/dev/shm/jack_db-<uid>` before starting
    jackd; KVM is essential; check that `qemu-img` exists on the host (no sudo to install it).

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
  amyx-bazzline) as `LicenseRef-...` with the licence file installed. Install the texts of every
  licence not in Arch's common list (MIT, BSD, ISC, OFL, ...; namcap counts one file per such
  identifier); what was found per package: docs/licences.md.
- **Report honestly:** say what you built and tested and what you didn't; a converted PKGBUILD that
  hasn't built in a container isn't done.

## Layout (planned; create as needed)

```
pkgs/<group>/<pkgname>/PKGBUILD   recipes (groups: base, lv2, engines, pd, zynthian)
overlays/<repo>/<pkgname>/PKGBUILD  an overlay repository's recipes (supercollider-dev: docs/supercollider.md)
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
