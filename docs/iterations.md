# Iterations (phase 1: packages for x86_64 and aarch64)

Each iteration ends with a commit (or a few) and an update of its **Status** line here. Work in
order; an iteration may be split if it grows. Push to `origin` only with the user's OK.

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

**Status:** open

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

**Status:** open

## After phase 1's iterations

Port `plan-packages.py`/`publish.sh` (pacman `.db`, GPG), the sets, the workflows; then phase 2
(see PLAN.md). Ask the user before creating releases or the CI signing key.
