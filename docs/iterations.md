# Iterations (phase 1: packages for x86_64 and aarch64)

Each iteration ends with a commit (or a few) and an update of its **Status** line here. Work in
order; an iteration may be split if it grows. Pushing, CI and releases: see AGENTS.md.

## 1. Container builds (x86_64)

`tools/build.sh PKGDIR [--arch x86_64]`: build one PKGBUILD directory in a fresh container from the
official `archlinux` image, as an unprivileged user, with `makepkg --syncdeps --cleanbuild`; the
packages land in `out/<arch>/`, which is also a local pacman repository (`repo-add
out/<arch>/arch-builds.db.tar.gz`) that later builds use for dependencies (`[arch-builds]` with
`Server = file:///repo`, the directory mounted). Our own `makepkg.conf` fragment
(`conf/makepkg-<arch>.conf`): Arch's defaults, `PACKAGER`, no x86-64-v3, room for per-set
`CFLAGS`. Containers named `arch-builds-*`, removed afterwards; source and package caches as
volumes under `cache/` (gitignored, like `out/`).

Done when: a trivial PKGBUILD (e.g. `pkgs/base/hello-arch-builds`) and one real recipe build, the
repository database lists them, and a second build that depends on the first gets it from
`out/x86_64/`.

**Status:** done (2026-12-03). `tools/build.sh` (with `tools/lib.sh`; `tools/run.sh` for install
tests), `conf/makepkg-x86_64.conf`. Built: `pkgs/base/hello-arch-builds` (installed and run in a
fresh container), `pkgs/lv2/edrumsynth-lv2` (by hand; check() ran, 13/13 ctest tests; `lv2ls`
lists it after `pacman -S` from `[arch-builds]`; namcap clean), `pkgs/base/hello-arch-builds-dep`
(its build dependencies hello-arch-builds and edrumsynth-lv2 came from `[arch-builds]`, its
build() ran both). Notes: builds start from `arch-builds-x86_64:<date>` (the official image plus
base-devel, committed once a day) rather than installing base-devel in every container;
`cache/pkg/` is written by the container's root and can only be cleaned from a container (no sudo
on the host); fakeroot prints "libfakeroot internal error: payload not recognized!" in every
build, harmless (the package files are root-owned); `lv2ls`/`lv2info` are in Arch's
`lilv-tools`, not `lilv`.

## 2. The converter, on a handful of recipes

`tools/apk2pkg.py APKBUILD-DIR OUT-DIR` (Python 3, stdlib only) and `tools/depmap.tsv` (Alpine name →
Arch name, `-` for "drop"). It writes a PKGBUILD plus the recipe's local files (patches, install
scripts), and a `CONVERT-NOTES` list of what it couldn't map (unknown deps, subpackages, `amove`,
triggers, CARCH cases). It parses the APKBUILD by sourcing it in bash (`bash -c '. APKBUILD;
declare -p ...'`), not with regexes, and copies the function bodies verbatim; then fixes what
differs (default_prepare → explicit patches, `$pkgdir`/`$srcdir` are the same, `amove` → `mv`).

Try it on, in this order (all in `~/bastel/github/nura-builds/aports/`), and build each with
iteration 1's tool:
1. `lv2/edrumsynth-lv2` (cmake, checkdepends, plain)
2. `lv2/string-machine-lv2` (a patch: default_prepare)
3. `lv2/mdt-va-lv2`
4. `zynthian/zynthian-sys-config` (two sources plus a Python merge step in package())
5. `lv2/amyboard-usbif` (three packages: the main one, `-dev`, `amyboard-dsp-lv2`; install
   scripts; MI sources as extra tarballs; udev rule)

Record per recipe what the converter got wrong and what you fixed by hand (in the commit message
and in `docs/converter.md`). Done when all five build in the container (check() where it ran in
nura-builds).

**Status:** done (2026-12-03). `tools/apk2pkg.py`, `tools/depmap.tsv` (all 297 dependency names
in nura-builds checked against Arch's package list, `tools/known-packages.sh`), `docs/converter.md`.
All five built in the container and installed together from `[arch-builds]` in a fresh one
(`lv2ls` lists their 10 plugins; amyx-test/amyx-dsp run); check() ran where nura-builds had it
on, with more tests passing (edrumsynth-lv2 14/14, mdt-va-lv2 13/13 with Arch's TTL validators,
amyboard-usbif 11/11); namcap clean except shell-script noise. Hand fixes per recipe in
`docs/converter.md` (runtime depends everywhere, `!lto` for amyboard-usbif, udev rule path,
licence files, zynthian-sys-config's `replaces`). The converter also parses 120 of nura-builds'
121 recipes into PKGBUILDs makepkg accepts (not built).

## 3. Which recipes we need: `docs/arch-differences.md`

A table of all nura-builds recipes in `aports/lv2`, `aports/engines`, `aports/pd`,
`aports/zynthian-jalv`, `aports/zynthian`: in Arch's official repos (name, version, and whether
nura-builds' version carries a patch that matters: Helm/DISTRHO armv7 speedups, ZynAddSubFX's
watchpoint fix, eDrumSynth etc. are our own), in the AUR (reference only), or to convert.
Arch's package search: `https://archlinux.org/packages/search/json/?name=NAME` (try the name, the
name without `-lv2`, with `.lv2`, `lv2-` prefix); AUR: `https://aur.archlinux.org/rpc/v5/info?arg[]=NAME`.
Query politely (one request at a time). zynthian-ui's runtime dependencies too
(`aports/zynthian/zynthian-ui/APKBUILD` depends): as of 2026-12-03 only `python-pyalsaaudio` and
`sooperlooper` were missing from the official repos.

Done when the table is complete and the converter's to-do list (the "convert" rows) is known.

**Status:** done (2026-12-03). `docs/arch-differences.md` (with `tools/arch-lookup.py`): of 107
recipes, 31 are in Arch's repositories, 21 usable as they are and 10 to convert anyway (a patch
that matters, or a different plugin under the same name); 15 are AUR only, 44 in neither, 16 are
zynthian's/nura-builds' own, 1 (the postmarketOS kiosk) becomes the session package: 85 to
convert (5 done in iteration 2). Plus `python-pyalsaaudio` (zynthian-ui depends; Alpine has it,
Arch doesn't: AUR only). Not verified by building: whether Arch's packages actually work in
zynthian (URIs, presets), e.g. that Arch's vaporizer2 aborts as nura-builds' patch says.

## 4. aarch64

An Arch Linux ARM image for docker (`os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz`,
`docker import`, cached by date; check its signature/md5 from the same site), `tools/build.sh
--arch aarch64` running it under qemu-user (binfmt is registered on this host) or natively on an
arm64 machine. Build iteration 2's packages for aarch64. Note how long a build takes under qemu.

Changed (user, 2026-12-03): aarch64 builds run natively on GitHub's free arm64 runners
(`ubuntu-24.04-arm`, as nura-builds' workflows), qemu only for local smoke tests; a workflow that
builds on both architectures and publishes the releases `x86_64` / `aarch64`.

**Status:** done (2026-12-03).
- `tools/lib.sh` `ensure_image aarch64` (and `armv7h`): ALARM's tarball into `cache/alarm/`, md5
  and signature checked (`keys/archlinuxarm.asc`), imported, keyring populated, kernel/firmware
  removed, base-devel; natively on an arm64 machine, under qemu-user here (the static interpreter
  mounted: this host's binfmt entries lack the F flag). pacman's Landlock sandbox fails in
  containers (qemu: not implemented; the arm64 runner: "Operation not permitted"):
  `DisableSandboxFilesystem`, as the official archlinux image has. `conf/makepkg-aarch64.conf`:
  ALARM's defaults except `PKGEXT=.pkg.tar.zst` (ALARM: `.xz`). `build.sh`/`run.sh --published`
  use the published repository for dependencies.
- **ALARM vs. Arch:** ALARM's makepkg.conf has `!lto` (and an empty `LTOFLAGS`): aarch64 packages
  are built without LTO, as ALARM's own (kept; PKGBUILDs that need `!lto` on x86_64 still say so).
  The TTL validators exist on ALARM (`lv2lint` 0.16.2, `sord`, `lv2`): edrumsynth-lv2 14/14,
  mdt-va-lv2 13/13, amyboard-usbif 11/11 tests pass on aarch64 as on x86_64. Same toolchain as
  Arch (gcc 16.1.1, glibc 2.43, pacman 7.1), Qt 6.12.1 and PySide6 6.12.1 (`pyside6`).
- **Build times:** under qemu here, edrumsynth-lv2 3.5 min (image: ~3 min); natively on the arm64
  runner 0.3 min (image 1.4 min): edrumsynth-lv2 0.3, string-machine-lv2 0.3, mdt-va-lv2 0.2,
  zynthian-sys-config 0.1, amyboard-usbif 1.0 min; on the x86_64 runner the five took 1.6 min.
- **CI:** `.github/workflows/build.yml` (manual: arch, packages, publish; pushes that change
  `pkgs/`): `tools/ci-plan.py` (dependency order), `tools/ci-build.sh` (keeps going, summary with
  times; red if a package failed), `tools/ci-publish.sh` (signs packages and database with the CI
  key in a temporary GNUPGHOME, uploads, removes replaced versions' assets). Releases `x86_64` and
  `aarch64` created; a clean archlinux container (and ALARM under qemu) adds the repository
  (`pacman-key --init` first in the docker image: it has no local master key) and installs
  edrumsynth-lv2 with signature checks; `lv2ls` lists it.
- **armv7h** (not built yet): the arm64 runners (Neoverse-N2) run AArch32 code natively: an
  `arm32v7` container and ALARM's armv7 root filesystem run without qemu
  (`.github/workflows/probe-armv7.yml`: image in 1 min). ALARM's armv7h makepkg.conf:
  `-march=armv7-a -mfloat-abi=hard -mfpu=neon` (so NEON is its baseline; VFPv4 isn't), `!lto`,
  `.pkg.tar.xz`, the same gcc/glibc/pacman as aarch64. Inside the container `uname -m` says
  `aarch64` (no linux32 personality): builds that ask uname (cmake's processor, some configure
  scripts) may need `setarch linux32` around makepkg. nura-builds' armv7 CPU flags (VFPv4,
  `-funsafe-math-optimizations -O3` for the plugin set) would go into `conf/makepkg-armv7h.conf`.
- Next (not done): port nura-builds' `plan-packages.py` (build only what changed: recipe hashes
  against the published database) and the sets; today a push builds the changed recipes, a manual
  run the given list.

## 5. zynthian's own recipes

In dependency order: `zynthian-jalv`, `zyncoder`, `zynthian-data` (330 MB: check it builds; don't
rebuild it needlessly), `zynthian-sys-config` (done in 2), `zynthian-ui`, `zynthian-webconf`,
`zynthian-packages`, `drivenbymoss`. nura-builds builds zynthian-ui, zyncoder, zynthian-webconf,
zynthian-packages and DrivenByMoss from checkouts (`targets/zynthian.sh`, `--src`), and seeds
zynthian-ui's bundled Python packages (`aports/zynthian/seed-distfiles.sh`): understand that first,
then decide (and note) how arch-builds gets those sources (pinned commits as tarballs are the
simplest). Done when `pacman -S zynthian-ui` from `out/x86_64` installs in a clean `archlinux`
container and `zynthian_qt_main.py` starts there headless (`QT_QPA_PLATFORM=offscreen`, jackd with
the dummy driver) without import errors; describe what's missing for a real run.

**Status:** done (2026-12-03), from the published repository rather than `out/x86_64`, on x86_64
and aarch64.
- **Sources:** nura-builds builds zynthian-ui, zyncoder, zynthian-webconf and zynthian-packages
  from checkouts (`targets/zynthian.sh`: hjanetzek's branches `main`/`nura`, pmbootstrap `--src`,
  which skips `$source`; hence `seed-distfiles.sh`, which puts zynthian-ui's bundled Python wheels
  and sdists into pmbootstrap's distfiles cache). Here: each branch's commit as a GitHub tarball
  (`_commit`, pkgver `<base>_git<commit date>`), the Python packages as ordinary sources
  (`noextract`, built/installed in build()/package() as nura-builds does). zynthian-webconf's pip
  requirements (nura-builds: pip with network in build()) are sources with the requirements'
  sha256 pins, mido from Arch. DrivenByMoss: a fixed commit, crates by `cargo fetch --locked`.
- **Recipes** (all by hand; the converter only for zynthian-jalv): `zynthian-jalv` (+ `-gtk`),
  `python-pyalsaaudio` (new), `sooperlooper` (engines), `zyncoder`, `zynthian-data` (+
  `zynthian-help`, `zynthian-soundfont-fluid`), `zynthian-ui`, `zynthian-packages`,
  `zynthian-webconf`, `drivenbymoss`. Arch-specific fixes: the zynlibs' `-Werror` dropped (Arch's
  `_FORTIFY_SOURCE=3` warns about unchecked `fread()`), drivenbymoss `!lto` (the vendored Lua as GCC
  LTO objects vanished from the Rust cdylib: `undefined symbol: lua_absindex`), udev rule and alpm
  hook instead of `/etc/udev` and the apk trigger, zynthian-factory-content with pacman.
- **Soundfonts:** Arch's `soundfont-fluid` installs `/usr/share/soundfonts/FluidR3_{GM,GS}.sf2`;
  the links in zynthian-data's `soundfonts/sf2` are the split package `zynthian-soundfont-fluid`
  (depends on soundfont-fluid; zynthian-ui and zynthian-factory-content want it). Alpine's
  TimGM6mb (nura-builds links it too) isn't in Arch: left out.
- **CI** (run 47135288153): drivenbymoss 1.5 / 1.9 min (x86_64 / aarch64), zynthian-data 2.9 /
  4.1, zynthian-packages 0.1 / 0.1, zynthian-ui 1.0 / 1.6, zynthian-webconf 0.7 / 0.8; published.
- **Test** (`tools/test-zynthian.sh`, workflow `test-zynthian`, run 47139501686: both green): a fresh archlinux container
  (aarch64: ALARM) adds the repository, `pacman -S jack2 zynthian-ui zynthian-webconf
  drivenbymoss edrumsynth-lv2`, starts jackd with the dummy driver and, as a user,
  `QT_QPA_PLATFORM=offscreen ZYNTHIAN_UI=qt zynthian` (the launcher runs zynthian_qt_main.py):
  "QML UI loaded", OSC (1370) and websocket (8370) servers up, LV2 scan finds the plugin, the 11
  DrivenByMoss controller drivers load, clean stop on TERM. No import errors (tkinterweb, the Tk
  UI's help viewer, is left out on purpose). Noise: Arch's python-lilv raises in `UIs.__del__`
  (`AttributeError: 'UIs' object has no attribute 'world'`), harmless; "plugins.json" is missing
  on the first start until the scan has written its cache. zynthian-webconf serves on :8080
  (tested in a container from `out/`).
- **Missing for a real run:** an audio setup (PipeWire with pipewire-jack, or jackd on a real
  card; realtime limits and memlock for the user: "Cannot use real-time scheduling"); a display
  session (cage/niri kiosk, autologin: phase 2's session package, nura-builds'
  postmarketos-ui-zynthian); the plugin set (only five of nura-builds' ~100 LV2/engine recipes are
  built; zynthian lists what's installed) and the engines with nura-builds' patches (aeolus fork,
  linuxsampler, zynaddsubfx/setBfree builds; Arch's are optional dependencies for now);
  zynthian-webconf enabled as a user service; the zynthian kits' hardware (zyncoder-hw with
  wiringPi, zynthian-hw) for the Raspberry Pi; FluidPlug/Vaporizer2's extra data for
  zynthian-factory-content.

## After phase 1's iterations

`publish.sh` is ported (`tools/ci-publish.sh`, iteration 4); still to do: `plan-packages.py`
(build only what changed, recipe hashes against the published database), the sets (plugins,
Pure Data, engines), armv7h, then phase 2 (see PLAN.md).
