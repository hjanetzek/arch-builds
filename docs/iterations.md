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
5. `lv2/amyboard-usbif` (now `lv2/amyx-usbif`; three packages: the main one, `-dev`, `amyboard-dsp-lv2`; install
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
  from checkouts (`targets/zynthian.sh`: hjanetzek's branches `main`/`nura` (now `ease`), pmbootstrap `--src`,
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

## The milestone: zynthian on a desktop, playing the default performances

User, 2026-12-03: the next milestone is zynthian as a normal user on an Arch desktop, playing the
default performances (zynthian's factory snapshots, `zynthian-data/snapshots/*.zss`). armv7h moves
to the end of the plan (iteration 11, PLAN.md phase 4).

What the 15 factory snapshots use (parsed from the `.zss` files of zynthian-data at
`271e918`; 003 is in the old "layers" format, the others schema 1/5; MI/MR/AI/MX are zynthian's
internal mixer/ALSA processors). Engines: ZynAddSubFX (9 snapshots; its banks are
`/usr/share/zynaddsubfx/banks`), LinuxSampler (6; SFZ files from the content pack "Zynthian Factory
SFZs"; hjanetzek's zynthian-ui loads them in sfizz, see 8), sfizz (3; SFZs, jRhodes3d, Salamander
Drumkit packs), FluidSynth (1; FluidR3 GM). None uses
Aeolus, setBfree, Pure Data or SooperLooper. LV2 plugins by package (Arch Linux ARM lacks several
of Arch's: those are built for aarch64 only, under Arch's package name, so that one dependency list
fits both):

| Package | Plugins in the snapshots | x86_64 | aarch64 |
|---|---|---|---|
| `distrho-ports-lv2` | Noize Mak3r (7 snapshots), Obxd (5), Tal-Reverb, Tal-Reverb-II, Tal-Dub-3, Tal-Filter | convert | convert |
| `helm-lv2` | Helm (5) | convert | convert |
| `calf` | Calf Compressor (5), Phaser, Flanger, Saturator | Arch | ALARM |
| `shiro-lv2` | Shiroverb (4), Larynx | convert | convert |
| `swh-lv2` | SC4 (3), DJ EQ | convert | convert |
| `dpf-plugins-lv2` | Ping Pong Pan (3), 3 Band EQ | Arch | convert |
| `ykchorus-lv2` | YK Chorus (3) | convert | convert |
| `dexed-lv2` | Dexed (3) | convert | convert |
| `dragonfly-reverb-lv2` | Dragonfly Hall Reverb (3), Room Reverb | Arch | convert |
| `guitarix` | Gxdigital_delay_st (3), GxFlanger (2) | Arch | ALARM |
| `mod-mda-lv2` | MDA Delay (2), DubDelay, DX10, RoundPan | convert | convert |
| `mod-arpeggiator-lv2` | Arpeggiator (2) | convert | convert |
| `fabla-lv2` | Fabla (2) | convert | convert |
| `bolliedelay-lv2` | Bollie Delay (2) | convert | convert |
| `string-machine-lv2` | String machine stereo chorus | done | done |
| `x42-plugins-lv2` | MIDI Chord, Test Signal Generator | Arch | ALARM |
| `mod-utilities-lv2` | Gain 2x2 | convert | convert |
| `mod-distortion-lv2` | DS1 | convert | convert |
| `mod-caps-lv2` | C* Fractal | convert | convert |
| `mod-tap-lv2` | TAP AutoPanner, TAP Tubewarmth | convert | convert |
| `punk-console-lv2` | Punk Console | convert | convert |
| `talentedhack-lv2` | TalentedHack | convert | convert |
| `zam-plugins-lv2` | ZamComp, ZamGrains | Arch | new recipe (nura-builds used Alpine's) |
| `artyfx` | Roomy | Arch | convert (`artyfx-lv2`) |
| `eq10q` | CS10QS, CS10QS-SC | Arch | convert (`eq10q-lv2`) |
| `synthv1-lv2` | synthv1 | Arch | ALARM |
| `neural-amp-modeler-lv2` | Neural Amp Modeler | convert | convert |
| `ratatouille-lv2` | Ratatouille | convert | convert |
| `aether-lv2` | Aether | convert | convert |
| `kr106-lv2` | Ultramaster KR-106 | convert | convert |

Engines: `zynaddsubfx` (convert: the ARM patch), `linuxsampler` (convert: the JACK port rename
patch matters with PipeWire; not in ALARM), `sfizz-standalone`, `fluidsynth` (Arch, ALARM). Also
`aeolus` (zynthian's fork), as zynthian enables it by default; setBfree and Pd from Arch.

## 6. Build planning and package sets

Port nura-builds' `scripts/plan-packages.py` and `sets/` as simply as works: `sets/<set>.sh`
(`ARCHES`, `DIRS` or `PACKAGES`, `EXCLUDE_<arch>`, `CFLAGS_<arch>`, `FORCE_AFTER`), `sets/order`;
`tools/ci-plan.py --plan` compares each recipe with the published repository (the release's
`arch-builds.db`: `%BASE%`/`%VERSION%`) and a `manifest.json` published with it (per pkgbase:
version, recipe hash, set): new, other version, or same version with another recipe hash (build;
pacman won't upgrade to the same version, so a changed recipe should bump pkgrel, the plan warns),
published without manifest entry (adopted). `FORCE_AFTER` rebuilds a set after another one; within
a set the dependency order as before. `tools/ci-publish.sh` merges the built packages' entries into
the manifest. CI: pushes and manual runs build the plan (manual: or a given list); a scheduled run
isn't needed yet.

Done when a push builds exactly what's new or changed on each architecture, and a run without
changes builds nothing.

**Status:** done (2026-12-03). `sets/` (zynthian, engines, plugins; `sets/README.md`),
`tools/ci-plan.py --plan` / `--cflags` / `--update-manifest`, `tools/ci-publish.sh` writes
`manifest.json` into each release (the first publish adopted the 14 packages published before it),
`tools/ci-build.sh` passes the set's CFLAGS. The build workflow builds the plan on pushes (and
manual runs by default) and runs one at a time (`concurrency: build`), so that each plan sees what
the run before published. Checked: the push of the planner itself planned nothing (run
47219605144); the push with 27 new recipes planned exactly those per architecture (run
47220783176); the next push planned only the two that had failed plus the new zynthian-desktop
(run 47225374593). Simplifications against nura-builds: no per-package `--force` (a changed recipe
at the same version is rebuilt with a warning to bump pkgrel), no dependents rebuilt
automatically (FORCE_AFTER per set is there, unused so far), the makepkg.conf files aren't part of
the hash. Also: `tools/build.sh` writes namcap's report into the build log; on Arch Linux ARM
namcap can't resolve libraries (every one reported as "uninstalled"), so only the x86_64 report
is useful.

## 7. The factory snapshots' engines and plugins

Convert (skill `apkbuild-to-pkgbuild`) and build in CI the packages in the table above, most used
first; for "In Arch, but convert" ones keep only what differs from Arch's PKGBUILD. Then aeolus.
A meta package for what the factory snapshots need (`zynthian-desktop`, iteration 9, depends on it
or is it).

Done when every engine and plugin of the factory snapshots is installable from the releases on
both architectures.

**Status:** done (2026-12-04), see docs/converter.md for the hand fixes. 29 recipes: 20 LV2 plugins
for both architectures (distrho-ports-lv2, helm-lv2, shiro-lv2, swh-lv2, ykchorus-lv2, dexed-lv2,
mod-mda-lv2, mod-arpeggiator-lv2, fabla-lv2, bolliedelay-lv2, mod-utilities-lv2,
mod-distortion-lv2, mod-caps-lv2, mod-tap-lv2, punk-console-lv2, talentedhack-lv2,
neural-amp-modeler-lv2, ratatouille-lv2, aether-lv2, kr106-lv2), 5 for Arch Linux ARM only
under Arch's names (dpf-plugins-lv2, dragonfly-reverb-lv2, eq10q, artyfx, zam-plugins-lv2),
engines linuxsampler (both, Arch's PKGBUILD + nura-builds' patches), aeolus (zynthian's fork,
both), zynaddsubfx (aarch64 only), clthreads/clxclient (aarch64 only, for aeolus). CI run
47220783176: 22 of 24 (x86_64) and 28 of 30 (aarch64) built at once; aether-lv2 (licence file
name) and neural-amp-modeler-lv2 (CMake 4.5 rejects source_group(<name> <dir> FILES ...) in
three CMakeLists) fixed in the following runs; zynthian-desktop's build, which installs all its
dependencies, found mod-utilities-lv2 installing its switch boxes to /lib/lv2 (r2). Run
47227429752: everything built and published on both architectures. Longest builds: linuxsampler 4.7 / 6.9 min (x86_64 / aarch64, `make -j1` as Arch), helm 3.8 /
1.9, distrho-ports 3.5 / 1.6, kr106 3.5 / 3.4. The meta package is `zynthian-desktop`
(iteration 9). Not done: pd/zynthian-puredata (no factory snapshot uses Pure Data; Arch's `pd` is
installed as zynthian's PD engine), setbfree from Arch as it is.

## 8. The factory snapshot test

`tools/test-snapshots.sh [ARCH]` (and a workflow, both architectures): a fresh container installs
zynthian-ui and what the snapshots need from the releases, starts jackd (dummy driver) and
zynthian as a user (Qt UI, offscreen), loads each factory snapshot in the running zynthian (as
zynthian-ui's `tools/test_factory_snapshots.py` does, injected with `sys.remote_exec`, Python
3.14, as its `tools/zyninject.sh`), sends notes to each chain and measures the peak on zynthian's
main output with a JACK client. Reports per snapshot: loaded / missing engines or plugins / missing
presets / silent chains. The content packs (SFZs: 1.2 GB for the snapshots) are optional
(`--content`), cached.

Done when the test runs on both architectures in CI and its report says which snapshots load and
play, and why the others don't.

**Status:** done (2026-12-04). `tools/test-snapshots.sh` with `tools/snapshot-test/`
(`test_snapshots.py` injected into the running zynthian, `peak.py` the JACK meter, `report.py`),
workflow `test-snapshots` (after each build on main, and by hand): x86_64 and aarch64, each with
jackd (dummy driver) and with PipeWire (`--pipewire`: pipewire-jack, WirePlumber, a null sink, the
user's D-Bus session; there also `--xvfb`: the Qt UI in an X11 window on Xvfb, a screenshot per
snapshot), the content packs cached. The container needs CAP_SYS_PTRACE (remote_exec) and
CAP_SYS_RESOURCE (su's pam_limits sets the realtime group's limits).
**Results** (run 47227980747, all four jobs; zynthian-desktop from the releases, with the content
packs): **15 of 15 factory snapshots load completely and play on every chain that takes MIDI**
(001 7/7 chains audible, 002 5/5, 003 16/16, 004 2/2, 005 4/4, 006 8/8, 007 3/3, 008 6/6, 009 6/6,
010 10/10, 011 6/6, 012 15/15, 013 8/8, 014 6/6, 015 10/10), on x86_64 and aarch64, with jackd and
with PipeWire. Without the content packs (local run, x86_64, jackd): 10 of 15; silent are SFZ
chains of 001, 009, 010, 012, 014 (their instruments are in the packs). Loads take 0.4-7.5 s.
Notes: this zynthian-ui loads LinuxSampler chains with SFZ presets in sfizz
(`zynthian_legacy_snapshot.linuxsampler_sfz_to_sfizz`: LinuxSampler dropped SFZ), so no factory
snapshot runs linuxsampler; it is installed as zynthian's LS engine (GIG). The test's preset check
(zynthian-ui's: `proc.preset_info` empty) didn't flag the missing SFZ files without the packs:
only the silence shows them. A pipewire-jack null sink's ports aren't "physical", so the
PipeWire runs set `ZYNTHIAN_AUDIO_MAIN_OUTPUT` (a desktop's ALSA sink is physical: zynthian's
autoconnect finds it by itself, not tested). The UI stays on its start screen (snapshots are
loaded through the state manager, not the UI); the meters show the audio.
**The meter's timing** (2026-12-14): a flake on aarch64 + PipeWire (001's Obxd chain silent, 2 of
23 runs: its preset has no release and no effect after it) was the harness: a fresh `peak.py` per
chain, the notes after a fixed 0.5 s, so a meter whose start (python, numpy, the JACK client, the
connections, active a few cycles later under pipewire-jack) took longer than ~1.7 s missed the
whole note; once a meter hung (20 s timeout, counted as silent). Now `peak.py` is one long-lived
client (commands on stdin: connect, reset, peak, ports); before each chain's notes it connects to
what feeds the main output and answers `ready` once the connections are listed and three process
cycles ran with them (the ready time per chain is in the results, `meter.ready_s`; the report shows
max/median). A silent chain is measured again after 2 s: audible then = a warning (`warning`,
listed in the report, not a failure); still silent = its processors' JACK connections in the results
(`connections`). A meter that doesn't answer in 10 s or errs is replaced and the measurement
repeated: only a second failure counts. `SNAPSHOT_TEST_METER_FAULTS` (peak.py's
`PEAK_TEST_FAULTS`: delay=S, hang=N, silent=N+M) tests these paths.
**Settle and L/R** (2026-12-14, with zynthian-ui 3356b1702/b359c336d: late PipeWire ports routed,
L/R paired in registration order): after `load_snapshot()` the test polls (0.2 s, up to 10 s) until
nothing is busy, the main output has a source (the meter's `sources`) and, where zynthian-ui has
them (testing from d43d71462; not the release package 67951c080 nor tomita), every processor's
ports are listed (`zynautoconnect.wait_for_ports(..., 0)`) and no deferred autoconnect is pending;
`settle` per snapshot (seconds, when each condition first held, the ports missing at first), max /
median in the report; not settled = a problem with the connections dump. A processor whose engine
process ended (014's Neural Amp Modeler: jalv aborts, "Unable to load model from: ''") is not
waited for: a warning. Per chain `lr`: the mixer strip input a/b fed from the processor's left/right
outputs (by port name) = ok / swapped (a warning) / mono / unconnected / unknown.

## 9. zynthian on a desktop, as a normal user

What an Arch desktop user needs to start zynthian in a window: a launcher and `.desktop` entry
(zynthian-ui's `desktop/zynthian_desktop.sh` and its environment scripts: what they expect), audio
with PipeWire's JACK (`pipewire-jack`, Arch's default) or jack2, realtime limits
(`realtime-privileges`), zynthian's writable paths under `~/.local/share/zynthian` (nura-builds'
desktop mode). A package (`zynthian-desktop`) and `docs/desktop.md`: from a fresh Arch desktop to
a factory snapshot playing. Tested in a container as far as possible (Xvfb or offscreen, PipeWire
in the container), with the list of what to check on a real desktop.

**Status:** done as far as containers go (2026-12-04). `pkgs/zynthian/zynthian-desktop`:
`/usr/bin/zynthian-desktop` (Qt UI by default, JACK check with a notification, PIPEWIRE_LATENCY
256/48000, engine rescan after plugin changes), `zynthian.desktop` with zynthian's logo, depends on
the factory snapshots' engines and plugins, jack, realtime-privileges; the install message says to
add the user to realtime and audio. zynthian-ui's own launcher (`/usr/bin/zynthian`) already keeps
everything under `~/.config/zynthian` and `~/.local/share/zynthian` (nura-builds' desktop mode).
`docs/desktop.md`: the steps from a fresh Arch desktop, where zynthian keeps things,
troubleshooting, and what to check on a real desktop. Tested: the snapshot test runs
zynthian-desktop as a user in the groups realtime and audio, with PipeWire in a D-Bus session and
the Qt UI in an X11 window (Xvfb), on both architectures (iteration 8). Not tested: a real desktop
session (Wayland compositor, an ALSA sink, the menu entry, a MIDI keyboard, real-time scheduling
taking effect).

## 10. The rest of the plugins

The other "convert" rows of `docs/arch-differences.md` (zynthian's 313 enabled plugins), the Pd
externals and `zynthian-puredata`, `zynthian-lv2-plugins` (meta package), in sets.

**Status:** done (2026-12-04), apart from the open points at the end.
- Batch 1 (CI run 47230423930): 14 LV2 recipes without JUCE (abgate, invada, mod-pitchshifter,
  regrader, triceratops, mimid, miniopl3, foo-yc20, granulator, gula-plugins, ams, zynmi,
  amyx-bazzline, lv2-examples) and the Pure Data set (13 externals, zynthian-puredata; Pure Data is
  Arch's pd): 25 of 28 built on x86_64, 24 of 28 on aarch64; lv2-examples (arch-meson's
  auto-features), pd-tb-peakcomp (a GNU grep pattern) and therefore zynthian-puredata failed, fixed
  in 3928a11 and built in run 47234433216.
- Batch 2 (CI run 47230866621): 17 JUCE and data-heavy recipes (byod, six CHOW plugins,
  cloudreverb, ripplerx, monique, roboverb, vaporizer2 + data, surge-xt + data, dusk-audio,
  dusk-audio-juce, fluidplug + data, jv880); musl compatibility removed by a script, vaporizer2
  without libbsd. chow-multitool-lv2 failed on x86_64: GCC 16's LTO streamer crashes on it
  ("internal compiler error: in write_symbol", even without JUCE's LTO flags; the
  -Wsfinae-incomplete messages are warnings): r2 with `!lto` (as Arch Linux ARM builds anyway).
- For Arch Linux ARM, which lacks them (docs/arch-differences.md): rt-tests (Arch's PKGBUILD),
  avldrums.lv2, geonkick-lv2; armadillo (Arch's PKGBUILD without the MKL split, new set `libs`)
  for mod-pitchshifter-lv2, which now builds for aarch64 too (r2); amsynth (Arch's split PKGBUILD
  without the man page: ALARM's amsynth 1.8.0 depends on the gtk2 it no longer has).
- gearmulator-lv2 (Osirus, OsTIrus) and plugdata (standalone and LV2): converted, built and
  published on both architectures (r2: libGL, libX11, libatomic from namcap); not in zynthian's
  default config, so not in the meta package.
- `zynthian-lv2-plugins` (arch any): nura-builds' 70 entries under Arch's names where arch-builds
  uses Arch's packages (calf, guitarix, gxplugins.lv2, infamousplugins, mda.lv2,
  odin2-synthesizer-lv2, x42-plugins-lv2, amsynth-lv2, aida-x-lv2, jc303-lv2, padthv1/samplv1/
  synthv1-lv2, qmidiarp-lv2, artyfx, eq10q, dpf-plugins-lv2, dragonfly-reverb-lv2,
  zam-plugins-lv2, geonkick-lv2), arch-builds' packages for the rest, plus lv2-example-plugins
  (Arch splits the eg-* examples out of lv2; eg-sampler is lv2-examples); fluidplug-lv2 and
  avldrums.lv2 optional, as in nura-builds. No gaps: every entry is installable on both
  architectures (its CI build installs all of them: about 1.5 GB with their dependencies). Built
  in runs 47315221071 (x86_64) and 47321220824 (aarch64; run 47317043120 had a download timeout
  from GitHub).
- zynthian-desktop r2 (with zynthian-puredata) and zynthian-puredata are published on both
  architectures; the snapshot test after it stays at 15 of 15 on all four jobs (runs 47247113993,
  47321823917, 47325627715, 47331211349). One aarch64/jackd run (47316702673) had 005's Fabla
  chain silent (14 of 15) with 122 xruns in jackd's log; the following runs were green again: a
  timing flake on the shared runner (native arm64), not a package problem.
- namcap review of batches 1 and 2: missing runtime depends added (chow-matrix, dusk-audio,
  vaporizer2: libGL, X11, D-Bus, FFTW), licence files for the CHOW plugins, Monique and
  amyx-bazzline (the LXR02 licence); built and published in run 47322362824.
- Licence files (2026-12-04, docs/licences.md has the evidence per package): every package
  namcap asked about now installs its licence texts, and the fields were checked against the
  sources: miniopl3 is GPL-3.0-or-later as a whole (libADLMIDI), fluidplug's code
  LGPL-2.0-or-later and its SoundFonts MIT (Fluid R3), CC-BY-SA-3.0 (AVL Drumkits) and
  GPL-2.0-or-later (AirFont 320), pd-cyclone has a GPL-2.0-or-later object, avldrums.lv2's samples
  are CC-BY-SA-3.0 (not 4.0), dpf-plugins-lv2 as Arch's dpf-plugins. Built and published in run
  47345508268 (namcap: no licence errors left on either architecture).
- Open: granulator-lv2 and pd-plaits' wrapper have no licence upstream (`LicenseRef-unknown`, a
  file with the evidence): ask the authors (e7mac; jnonis, a zynthian developer), or keep them out
  of the published repository (docs/licences.md). The user decided (2026-12-04): both stay
  published until the public announcement of these builds, then revisit.

## 11. armv7h (at the end)

Iteration 4's notes: the arm64 runners run AArch32 natively, ALARM's armv7h makepkg.conf, `uname
-m` inside the container. A set with nura-builds' armv7 list and CFLAGS.

**Status:** to do (after phase 2 and 3, PLAN.md).

## 12. A real desktop in a VM

The user allowed (2026-12-04) host makepkg for quick tests and a VM: an Arch Linux VM with a
PipeWire desktop session tests what the containers can't (docs/desktop.md's checklist: the menu
entry, a Wayland window, an ALSA sink found by zynthian's autoconnect, real-time limits). AGENTS.md
has the conventions agreed with zynthian-ui's qt6-port session (base image in
/mnt/ssd860/qemu/arch-base/, overlays, vm.env, ports 2600+).

**Status:** done (2026-12-04).
- Tools: `tools/vm-base.sh` (create/refresh/list: the Arch cloud image, SHA256 and the arch-boxes
  signature checked, cloud-init seed from `cloud-localds`, then `tools/vm-desktop-setup.sh`: KDE
  Plasma 6 on Wayland with SDDM autologin, PipeWire, the arch-builds repository, no screen
  locking, the 1 ms ALSA sequencer timer, no firewall), `tools/vm-new.sh` (overlays: new, start,
  stop, ssh, screenshot, list, rm), `tools/vm-run.sh` (KVM, OVMF, virgl through egl-headless, Intel
  HDA with its output optionally in a wav file, QMP), `tools/vm-snapshot-test.sh` (the factory
  snapshot test injected into the zynthian running in the session; a screenshot per snapshot),
  `tools/wav-level.py` (the level of the captured sound card output). The host needed
  `cloud-image-utils` (the user installed it; AGENTS.md: missing tools are asked for).
- Base `/mnt/ssd860/qemu/arch-base/arch-base-20261204.qcow2` (2.3 GB, from
  Arch-Linux-x86_64-cloudimg-20261201.633489; Plasma 6.8.3, PipeWire 1.6.12, linux 7.3.6), test VM
  `/mnt/ssd860/qemu/arch-builds-desktop/` (SSH 2600, forwards 8800 and 9000 on 127.0.0.1).
- docs/desktop.md followed as a user (results in its "Tested in a VM"): repository, `pacman -Syu
  pipewire-jack zynthian-desktop` (jack2 had to go: Plasma pulls it in through FFmpeg and
  PortAudio), the groups (`ulimit -r` 98 in the session, engines SCHED_FIFO 83),
  `zynthian-factory-content` (2.1 GB), zynthian from Plasma's menu: its window, its output on the
  sound card's ALSA sink by zynthian's autoconnect, sound at QEMU's sound card (peaks -0.8 dBFS).
- Factory snapshots in the session: 8 of 15 at first, every silent chain a ZynAddSubFX one:
  zynthian starts ZynAddSubFX with `-b <the graph's period>` (1024: PipeWire's minimum in a VM),
  and ZynAddSubFX quits unless its own client asked for the same (the launcher asked for 256).
  zynthian-desktop r3 asks for PipeWire's forced or minimum quantum when larger; then **15 of 15,
  every chain audible** (twice, the second with r3 from the releases). The containers didn't see
  it: PipeWire's minimum is 32 outside a VM, as on a desktop.
- Also fixed: the menu icon (white logo, invisible in Plasma's light theme: r3 puts it on a dark
  tile), a second start while zynthian runs (40 s wait, then a failure on zynthian's ports; r4:
  "zynthian is already running"), the docs (jack2's conflict prompt, the 960x600 window, 2.1 GB of
  content, the period advice, harmless log noise from python-lilv 0.28).
- Closing the window and Plasma's Shut Down: zynthian exits 0, no engine left, the VM off 9 s after
  the click; Plasma's session restore starts zynthian again at the next login.
- CI: build runs 47410238317 (r3) and 47412704794 (r4), published on both architectures; the snapshot
  test after r3 (47410796972) stays at 15 of 15 on all four jobs.
- Not covered (docs/desktop.md's list): real audio hardware at 256 frames, a USB MIDI keyboard,
  GNOME/X11/touch/HiDPI, aarch64 on a desktop.

## 13. zynthian-ui-testing, and the forks' branches followed automatically

User, 2026-12-04: the branch `testing` of hjanetzek/zynthian-ui as its own package next to
zynthian-ui (main), as nura-builds' zynthian-ui-testing (targets/zynthian-testing.sh,
scripts/zynthian-ui-testing.sh), on both architectures, with the snapshot test; and the packages
that pin a commit of a fork's branch updated by CI when the branch moves.

**Status:** done (2026-12-04).
- `pkgs/zynthian/zynthian-ui-testing`: generated from zynthian-ui's PKGBUILD by
  `tools/zynthian-ui-testing.sh` (committed, so that the plan and the recipe hash see it; `--check`
  in the build's plan job): only the name, the description, `provides=("zynthian-ui=$pkgver")`,
  `conflicts=("zynthian-ui")` and the testing branch's `_commit`, pkgver, pkgrel and tarball
  checksum (kept from the file) differ. zynthian-ui r2: the tarball's directory as `_src` for that.
  `tools/ci-plan.py`: a package's own name wins over another recipe's provides (zynthian-desktop
  was ordered after the testing package). A desktop switches with `pacman -S zynthian-ui-testing`
  / `pacman -S zynthian-ui` (docs/desktop.md).
- `tools/test-snapshots.sh --ui zynthian-ui-testing`, the workflow's input `ui` (zynthian-ui,
  zynthian-ui-testing, both); the build workflow starts the test after publishing (pushes, or
  its new input `test`), with ui from what the plan built (test-snapshots had a workflow_run
  trigger for push builds only; the tracker's builds are workflow_dispatch runs). One test run
  per ui at a time.
- `.github/workflows/track.yml` (every three hours at :23, and by hand; `dry_run`) with
  `tools/track-branches.sh`: zynthian-ui main, zynthian-ui-testing testing, zyncoder,
  zynthian-webconf, zynthian-packages nura, zynthian-jalv (jalv nura; now `ease`), drivenbymoss
  (drivenbymoss-rust main; nura-builds pins it by hand). Where a tip (git ls-remote) isn't the
  recipe's `_commit`: `_commit`, pkgver's date (`_git<YYYYMMDD>`, drivenbymoss
  `_p<YYYYMMDDhhmmss>`, the commit's committer date from GitHub's API; a commit that isn't later
  bumps pkgrel instead, so versions only go up) and the tarball's checksum, one commit per recipe,
  pushed with the GITHUB_TOKEN (contents: write); such pushes start no workflow, so the job starts
  the build (packages=plan, publish, test). zynthian-data and zynthian-sys-config follow upstream
  zynthian's repositories at fixed commits: not tracked.
- CI: build run 47425062612 (push: zynthian-ui r2, zynthian-desktop r5, zynthian-ui-testing new;
  both architectures, published), its test job started test-snapshots 47426243792 (ui both:
  all 8 jobs green, 15 of 15 factory snapshots on x86_64 and aarch64, jackd and PipeWire, for zynthian-ui
  r2 and zynthian-ui-testing alike). First track run 47426352272: drivenbymoss had moved (a696beb → 19948f2, one
  commit), committed 48bb0f3 and started build 47426393563 (drivenbymoss built and published on both architectures), whose test
  (47427142585, zynthian-ui) stayed at 15 of 15 on all four jobs.

## 14. The Qt UI on the desktop: what starts, zynthian-desktop-qt

User, 2026-12-04: zynthian-desktop starts the Tk UI (set via environment variables). Verify what
starts in the desktop VM, add a `zynthian-desktop-qt` launcher and a menu entry "zynthian (Qt)"
that start the Qt UI whatever the configuration says, as a desktop window.

**Status:** done (2026-12-04).
- **What starts** (VM `arch-builds-desktop`, zynthian-ui 2610_git20261203-1, zynthian-desktop r4,
  no ZYNTHIAN_UI in the config): the menu entry "zynthian" → `zynthian_qt_main.py` (Qt); Plasma's
  session restore → Qt; `zynthian-desktop` in a shell of the session → Qt; but Plasma's search
  offers **"Run zynthian"** right under the menu entry (KRunner's command line runner), and that
  runs `/usr/bin/zynthian`, zynthian-ui's launcher without our launcher → `zynthian_main.py`, the
  **Tk UI** (window "tk"); so does `zynthian` in a terminal. zynthian-ui's
  `desktop/zynthian_desktop.sh` (start_ui) runs the Qt UI only when `ZYNTHIAN_UI=qt`; nothing in
  zynthian-ui, its envars template (`desktop/zynthian_envars_desktop.sh`) or zynthian-webconf
  writes ZYNTHIAN_UI into the user's config; zynthian-desktop exports `ZYNTHIAN_UI=qt` unless set.
  So: Tk when `/usr/bin/zynthian` is started directly, or when the environment or the config
  (`zynthian_envars.sh`, `zynthian_custom_config.sh`, sourced in each UI start's subshell after
  the environment) says `ZYNTHIAN_UI=tk`. Also easy to mistake: the Qt UI's default theme is
  called "tk" and looks like the Tk UI (zynqt/theme.py); the window title tells them apart
  ("zynthian" vs "tk"). Screenshots: `cache/logs/vm-desktop-qt/` (02: menu → Qt, 04: "Run
  zynthian" → Tk, 05: zynthian-desktop → Qt).
- **Fixed in our packaging:** zynthian-ui r2's `/usr/bin/zynthian` exports
  `ZYNTHIAN_UI=${ZYNTHIAN_UI:-qt}` (when the tree has zynthian_qt_main.py), as nura-builds'
  kiosk; zynthian-desktop r5: `zynthian-desktop --ui qt|tk` and `zynthian-desktop-qt` (= `--ui
  qt`), menu entry "zynthian (Qt)" (`zynthian-qt.desktop`). To win over a ZYNTHIAN_UI in the
  config files, `force-ui.bash` (read through BASH_ENV by zynthian-ui's launcher only, removed at
  once) sets a DEBUG trap (functrace) that sets the forced UI when start_ui runs. As nura-builds'
  zynthian-session.sh for Qt: Tk when zynthian_qt_main.py is missing, ZYNTHIAN_QT_THEME from
  /etc/default/zynthian, QT_QPA_PLATFORM wayland/xcb, the PipeWire period; not its kiosk parts
  (no ZYNTHIAN_FULLSCREEN, decorations kept, no ZYNTHIAN_UI_SCALE=auto: the desktop's scaling).
- **The entry "zynthian" stays** as it was: the UI the configuration chooses, Qt by default. A user
  who sets `ZYNTHIAN_UI=tk` gets what they asked for there, and "zynthian (Qt)" is the explicit
  Qt one; making "zynthian" explicit too would leave no menu entry that follows the
  configuration.
- **Tested in the VM** with r5 and zynthian-ui r2 from the releases (screenshots 10-15 in
  `cache/logs/vm-desktop-qt/`): both menu entries listed (10); with `export ZYNTHIAN_UI=tk` in
  zynthian_custom_config.sh "zynthian" → Tk (11), "zynthian (Qt)" → Qt in a Plasma-decorated
  Wayland window (12; QT_QPA_PLATFORM=wayland, PIPEWIRE_LATENCY 1024/48000, BASH_ENV not in
  zynthian's environment); the factory snapshot test against that Qt zynthian: **15 of 15, every
  chain audible**; without the line "zynthian" → Qt (13) and "Run zynthian" → Qt now (14).
  `pacman -S zynthian-ui-testing` asks "Remove zynthian-ui? [y/N]", then "zynthian (Qt)" runs the
  testing tree's zynthian_qt_main.py (15), snapshot 012: 15 of 15 chains audible; back with
  `pacman -S zynthian-ui`.
- **For zynthian-ui** (not changed here, for the user): `desktop/zynthian_desktop.sh`'s start_ui
  defaults to the Tk UI when ZYNTHIAN_UI is unset, also in trees that have the Qt UI; the desktop
  launcher and `install.sh`'s `/usr/bin/zynthian` could default to qt when zynthian_qt_main.py is
  installed (as nura-builds' kiosk and now arch-builds' package do), and a way to force the UI
  over the config (an option, or the environment winning over the config files for ZYNTHIAN_UI)
  would make the BASH_ENV hook unnecessary.

## 15. Builds dispatched by the sources' CI (zynthian-ui, anton-ctrl)

User, 2026-12-06: pushes to the source repositories build arch-builds packages, as nura-builds
does via repository_dispatch from the sources' CI (zynthian-ui: main and testing; anton-ctrl:
main and testing, the testing builds in a repository of their own).

**Status:** done (2026-12-06), see [ci.md](ci.md) for the sender's side (event types, payload,
run-names, token, what makes a run red).
- `zynthian-release.yml`, `zynthian-testing.yml`, `anton-ctrl-release.yml`,
  `anton-ctrl-testing.yml`; helpers `tools/ci-push.sh` (commit and push with redo on a moved
  main), `tools/ci-run-workflow.sh` (start a workflow, find its run by its title, wait),
  `tools/ci-check-release.sh` (the release has the version), `tools/anton-ctrl-recipe.sh`
  (anton-ctrl's recipe from its own packaging/arch/PKGBUILD at the commit),
  `tools/track-branches.sh --ref` and time versions for zynthian-ui(-testing)
  (`2610_git<YYYYMMDDhhmmss>`), `tools/ci-publish.sh --repo` (anton-ctrl-testing),
  test-snapshots' input `reason`. track.yml stays as the fallback (grace of three hours for the
  dispatched recipes).

## 16. The first phone: Xiaomi Redmi Note 2 (hermes, aarch64)

User, 2026-12-09: the Redmi Note 2 (MT6795T, its mainline port from the redmi-note2 session's
bring-up) as the first phone on Arch Linux ARM: the kernel from the fork's series as a PKGBUILD,
the device package, the boot path (mkinitfs, boot-deploy) for aarch64 in CI, an image script; no
flashing (the phone is redmi-note2's). Then the fork CI's dispatch (user's OK the same day).

**Status:** done (2026-12-09): the full image boots on the phone (redmi-note2's test: SSH at
~20 s, 7.3.6-1-hermes, root grown to 26 GB, charger and sound card up, no failed units; see
[devices/xiaomi-hermes.md](devices/xiaomi-hermes.md), which has the flash procedure and the open
points).
- `tools/kernel-fork-pkgbuild.py` (the PKGBUILD variant of nura-builds' kernel-fork-patches.py:
  the series asset of the fork's release `series/<branch>` into the recipe, `--bump`, `--pkgver`),
  `pkgs/devices/linux-xiaomi-hermes` 7.3.6-1 (fork 3eeaf4f63700, 45 patches, clang; vmlinuz =
  boot shim + Image, gzip, DTB; 16 min on the arm64 runner), `pkgs/devices/device-xiaomi-hermes`
  (deviceinfo, nura-builds' USB network 172.16.45.1/.2 via the initramfs and systemd-networkd,
  hermes-powerkey and hermes-mdt@ as systemd units, UCM, a boot-deploy hook checking LK's
  73-character command line limit).
- Sets `boot` (pkgs/base' boot path, x86_64 and aarch64) and `devices` (aarch64). busybox-initramfs
  r2: ALARM's gcc 16 links `-latomic_asneeded`, which musl-gcc lacks (an empty archive).
- The init without `pmos_*_uuid` (the hermes kernel's command line is built in): tested in QEMU,
  `NO_UUIDS=1 tools/mkinitfs-test/run-vm.sh`: subpartitions and pmOS_boot/pmOS_root by label.
- `tools/image-phone.sh xiaomi-hermes` (ALARM tarball → rootfs container → pmOS-style image,
  sparse pieces for LK), `tools/bootimg-info.py` (boot image layouts compared).
- `kernel-fork.yml`: the fork's CI (job arch-builds, nura-ci strand 400d759) dispatches
  `kernel-fork` with branch, sha, series, recipe, nura_branch, pkgver; run title
  `kernel-fork <branch> <sha>`. Tested: a repository_dispatch with hermes' current series
  (48318698566: title as the fork expects, series checked, recipe at the SHA → no commit, the
  release has 7.3.6-1 → green), a mismatching series by hand (48318921239: red, "the series isn't
  <sha>"); the commit + build path ran locally (tools/kernel-fork-recipe.sh in a worktree with the
  older series 82fd097432c3: 7.3.6-2, commit) but not yet in CI (the next push to the fork's
  branch is its first real run).
- CI: build runs 48314190474 (boot set on x86_64, the kernel on aarch64; busybox-initramfs failed
  there, and the two that need it), 48318574365 (busybox r2, initramfs, device 1-1: all
  published), 48320436219 (device 1-2 on aarch64 published; red: build.yml gave x86_64 the
  aarch64 list when its own was empty, fixed in 13c96e0), 48322313926 (device 1-3). Published:
  aarch64 linux-xiaomi-hermes 7.3.6-1, device-xiaomi-hermes 1-3, postmarketos-mkinitfs 2.12.2-1,
  postmarketos-initramfs 3.12.5-1, busybox-initramfs 1.36.1-2, unudhcpd 0.5.0-2, boot-deploy
  0.25.0-1, generate-kernel-cmdline 1.0-1, mkbootimg-osm0sis 2021.08.06-1; the boot set on x86_64.
- Image found two device package bugs (1-2: the boot-deploy hook failed boot-deploy under its
  set -e; 1-3: android-tools' mkbootimg needs python, which ALARM's android-tools doesn't pull).
  boot.img vs nura-builds' working boot-mainline-106: the same layout (devices/xiaomi-hermes.md).
- Boot-only tests on the phone (our boot.img, Nura's root) found two init robustness gaps with a
  mismatched initramfs-extra: the fsck/iskey endless loop (postmarketos-initramfs r2, iskey
  packaged) and switch_root replaced by an unrunnable binary, a kernel panic (r3: essential tools
  re-linked to busybox); both QEMU-tested, both upstream candidates (mkinitfs-on-arch.md).
- After the first full boot: device-xiaomi-hermes 1-4 (wait-online 10 s, one usb0 address,
  /usr/lib/clock-epoch), sudo without the lecture in the image.

## 17. MicroDexed-touch from mdt

User, 2026-12-09: MicroDexed-touch's packaging from nura-builds (aports/engines/microdexed-touch,
scripts/mdt-recipe.py, mdt-release/mdt-testing) for x86_64 and aarch64; hermes' MDT session
needs it.

**Status:** done (2026-12-09); [engines.md](engines.md) (the package, the dependency mapping, the
smoke test), [ci.md](ci.md) "MicroDexed-touch" (the dispatches, what mdt's side does).
- `pkgs/engines/microdexed-touch` 2.0.13_git20261127-121 (mdt 75ca142c3fb1, as nura-builds' r121),
  set engines; published on both architectures by the push build 48355780815.
- `tools/mdt-recipe.sh` (submodule commits, checksums, version; `--testing`, `--if-newer`,
  `--commit`; `_mdt_alpine` guards the hand adaptation of mdt's Alpine build until mdt has an Arch
  PKGBUILD, then the recipe is generated from it: tested with ours as a stand-in).
- `mdt-release.yml` and `mdt-testing.yml` (repository mdt-testing), mdt's token
  `ARCH_DISPATCH_TOKEN` is set; mdt's CI sends the dispatches. Self-sent dispatches with
  75ca142c3fb1: mdt-release 48356816381 (the recipe at the commit, published already: green
  without a build), mdt-testing 48356817584 (2.0.13_git20261208122803-1 published to
  mdt-testing-x86_64 and -aarch64, prereleases).
- aarch64: the published package installed under qemu runs headless with JACK (SD image, ports
  connected, control port answers).
- device-xiaomi-hermes 1-5: hermes-mdt matched the package as it was (comments only).


## 18. RT kernels for the Raspberry Pi 4 and the ODROID N2 from the kernel fork

User, 2026-12-09: Arch kernel packages for the Raspberry Pi 4 and the ODROID N2 from the kernel
fork's series (branches `linux-raspberrypi-rpi4-6.18.64`, PR #5, and
`linux-hardkernel-odroid-n2-7.2.14`, PR #4), so that a fork push builds them here too (aarch64);
the series tarball pinned in source= rather than per-patch files; no images yet.

**Status:** done (2026-12-10); [devices/rpi4.md](devices/rpi4.md),
[devices/odroid-n2.md](devices/odroid-n2.md), [ci.md](ci.md) "Kernel updates from the kernel fork".
- `tools/kernel-fork-pkgbuild.py` series mode (a `_fork_series=` line: `"$_fork_series"` in
  source=, its sha512 from the local tarball, prepare() applies `patches/`, checks `series.env`);
  hermes' patch mode unchanged (run on its current commit: no diff). The kernel-fork-recipe.sh
  commit path in series mode ran locally (a worktree with the recipe at the parent commit:
  6.18.64-2, commit, the tarball's sum).
- `pkgs/devices/linux-rpi4-rt` 6.18.64-1 (fork fce52fd67c1f, gcc, ALARM's linux-rpi layout:
  kernel8.img, flattened DTBs, 387 overlays, config.txt/cmdline.txt; replaces linux-rpi) and
  `pkgs/devices/linux-odroid-n2-rt` 7.2.14-1 (fork 48a5c61bede6, clang, ALARM's linux-aarch64
  layout: /boot/Image, /boot/dtbs, an extlinux.conf in /usr/share; replaces linux-aarch64). Both:
  `/usr/lib/modules/<release>/vmlinuz`, pkgbase, mkinitcpio presets writing
  `/boot/initramfs-linux.img` (ALARM's names), `depends` on `initramfs`.
- CI: push build 48413803466 (linux-odroid-n2-rt 42 min, linux-rpi4-rt 27 min on the arm64
  runner), both published to the release `aarch64` (signatures checked, contents listed).
  Install test under qemu: linux-rpi4-rt replaces linux-rpi, mkinitcpio's hook builds
  `/boot/initramfs-linux.img` for 6.18.64-1-rpi4-rt; linux-odroid-n2-rt replaces linux-aarch64
  (conflict on `linux`), the hook builds initramfs-linux.img and -fallback.img for
  7.2.14-1-odroid-n2-rt next to /boot/Image and the N2 DTBs.
- kernel-fork receiver: self-sent repository_dispatches with the fork's payload for both tips,
  48426953088 (N2) and 48426961323 (Pi): series checked, recipe at the SHA, published → green
  without a build.
- For the fork's maintainer: `CONFIG_SECURITY_LANDLOCK=y` in both defconfigs, and
  `CONFIG_LSM="landlock"` in bcm2711_rt_defconfig (now empty); pacman 7's sandbox needs it.


## 19. zynthian-ui-tomita: upstream zynthian-ui with nura-builds' port series

User, 2026-12-13: nura-builds' zynthian-ui-tomita (upstream zynthian-ui, branch tomita, the Tk UI,
with the port's patches) here too, with the same upstream commit and the same patch series, kept
identical by a tool; the snapshot test for it.

**Status:** done (2026-12-13); [desktop.md](desktop.md) "zynthian as upstream ships it".
- `pkgs/zynthian/zynthian-ui-tomita` 0_git20261213-2: upstream 606ecf3b, 32 patches from
  nura-builds main a753f319 (`aports/zynthian-upstream/zynthian-ui-tomita`), modelled on
  zynthian-ui's PKGBUILD without the Qt dependencies; provides zynthian-ui, conflicts with
  zynthian-ui and zynthian-ui-testing. Not in track-branches.sh (the series has to fit the commit).
- `tools/zynthian-upstream-sync.sh [NURA_BUILDS | --fetch COMMIT]`: copies the series and rewrites
  the PKGBUILD's sync block (`_nura_commit`, `_commit`, pkgver, pkgrel, patches, checksums) from the
  APKBUILD at a nura-builds commit (the last one that changed the recipe).
- The snapshot test knew only the Qt UI ("QML UI loaded", zynthian_qt_main.py, PySide6's QTimer):
  without a Qt UI it now runs the Tk UI on Xvfb, ready at its websocket server message, and starts
  the test at once; `ui=zynthian-ui-tomita` in test-snapshots.yml, and build.yml starts it when only
  tomita was built. First run (49127561396): 9 of 15, the LinuxSampler/sfizz chains silent: the
  content packs in /var/lib/zynthian/zynthian-data were unknown to upstream's paths; the port's
  ZYNTHIAN_PACKS_DATA_DIR commit became nura-builds' patch 0032. Then (49129489725, after build
  49129027663 published -2 for x86_64 and aarch64): 14 of 15 on all four jobs (x86_64/aarch64,
  jackd/PipeWire). Left: 005's Fabla chain at -80 dB (silent below -70; the Qt UI's run has it at
  -68.5, so it's barely audible there too: its pads point to /usr/share/drmr kits).


## 20. Test VMs for zynthian-ui: the zynthian base and tools/vm.sh

Agreed with zynthian-ui's qt6-port session (2026-12-15; the user plans to move to Arch where
possible): a lean Arch base for zynthian-ui's test workflow, no KDE, next to the desktop base, and a
stable command line for it. The user's decisions (via qt6-port): no firewall and passwordless sudo
in the test VMs, never in device images.

**Status:** done (2026-12-15); [test-vm.md](test-vm.md).
- `tools/vm-zynthian-setup.sh [all|deps] [USER]`: greetd autologin → cage →
  `/usr/local/bin/zynthian-kiosk` (Nura's kiosk environment: first run, audio wait, full-screen
  Qt UI on Wayland, `ZYNTHIAN_UI_WS_BIND=0.0.0.0`) → zynthian-desktop → zynthian-ui's launcher
  with its restart loop; PipeWire + pipewire-jack + WirePlumber, rtkit, realtime/audio groups,
  zynthian-desktop, zynthian-webconf (user service, lingering), uniwidgets, grim, XWayland; key-only
  SSH, sudoers drop-in, password `raspberry` for webconf; firewalls masked; the test dependencies
  (zynthian-ui's setup-deps list in Arch's names, a venv, jack2 unpacked into `/opt/jack` with a
  `jackd` wrapper and `/opt/jack/env.sh`).
- `tools/vm.sh` (base create/refresh/gc/path/list, new, start --headless/--gtk, stop, rm, list,
  ssh, port, setup-deps, screenshot); variants in vm-common.sh (`--variant`,
  `ARCH_BUILDS_VM_VARIANT`); vm-base.sh got `gc`/`path`, 4 vCPUs instead of 8; vm-run.sh `-D gtk`;
  vm-new.sh `--variant`, grim screenshots.
- Base `arch-zynthian-20261215-2` (cloud image 20261215.640028, linux 7.3.8, zynthian-ui
  2610_git20261213181928-1, zynthian-desktop 1-5, webconf 2610_git20261213-1, greetd 0.10.3, cage
  0.3.1, PipeWire 1.6.12, jack2 1.9.22 in /opt/jack): 3.0 GB, 681 packages. Create 254 s, refresh
  47 s.
- Tested on overlays (4 vCPUs): greetd/cage/zynthian Qt UI running (screenshot via screendump and
  grim, 1280x800), PipeWire sink "Built-in Audio Analog Stereo", zynthian's JACK threads at
  SCHED_FIFO 83, RTPRIO limit 98, memlock unlimited; webconf on 0.0.0.0:8080 through WEB_PORT
  (302 → /login, /login 200); the websocket on 0.0.0.0:8370 through WS_PORT (101 Switching
  Protocols); zynthian-ui's restart_ui.py: "PID 571 -> 775, ready after 3.1 s" in the same cage;
  `systemctl restart greetd` and `restart tinydm`: zynthian up again in 2-6 s; setup-deps on a
  running VM 3 s (nothing to do) with its jackd check (48000 Hz, 256 frames); pytest under
  xvfb-run (Tk window) and a JACK-Client client on `/opt/jack`'s `jackd -d dummy`: passed; nft
  ruleset empty, nftables/iptables masked; stop 4 s, rm, gc removed the first version.
- Fixed on the way: greetd runs initial_session once per boot (`/run/greetd.run`): removed before
  each start (drop-in), so a restart logs in again; zynthian-kiosk waits for the old zynthian after
  a session restart (else zynthian-desktop's "already running"); XWayland added (cage logs an error
  without it, the Tk UI needs it). A test command line containing `zynthian_qt_main.py` made
  zynthian-desktop's pgrep think zynthian runs (test-vm.md).
- Not tested: `--gtk` (no desktop session for the agent), zynthian-ui's own test_vm.sh/sync_ui.sh
  against this VM (qt6-port's side), the factory content packs (not in the base).
- Follow-ups from qt6-port (2026-12-15; its suite on this VM matches Nura's numbers with
  drivenbymoss): drivenbymoss in the base (35 tests skipped without it); setup-deps installs only
  the missing packages (no "is up to date -- skipping" per package); `vm.sh new`/`start` print
  only the KEY=VALUE lines on stdout, messages on stderr only (`stop`, `rm` too). Base refreshed to
  `arch-zynthian-20261215-3` with zynthian-desktop 1-6 (the anchored "already running" check: a
  session restart from an SSH command line containing `zynthian_qt_main.py` now works) and
  drivenbymoss 26.1.0_p20261215151109-1 (no "No module named 'drivenbymoss'" in the session's log);
  -2 removed by gc. The refresh had reused the name of the gc'd first version: vm-base.sh now
  numbers after the highest version of the day and `.last-version`, never reusing a name.

## 21. A public zynthian QEMU image (Arch, amd64)

For people outside this machine trying zynthian's Qt UI (uniwidgets' `tools/vm/qt_vm.sh`,
zynthian-ui's `run_qemu.sh`): the test VM's kiosk without its test-only settings, built by CI
without a VM, published as `zynthian-latest/zynthian-arch-amd64.qcow2`.

**Status:** done (2026-12-15); [qemu-image.md](qemu-image.md).

- The kiosk moved into `tools/zynthian-kiosk.sh` (functions), shared by `tools/vm-zynthian-setup.sh`
  (now only the test VM's extras) and `tools/image-qemu/setup.sh`; base refreshed to
  `arch-zynthian-20261215-4` with it, an overlay checked (websocket on 0.0.0.0, the UI up,
  passwordless sudo).
- `tools/image-qemu.sh`: pacstrap + arch-chroot in a privileged archlinux container, GPT disk from
  files, zstd qcow2. Locally 1 min 54 s (cached packages), 1 749 483 520 bytes; without the
  NoExtract of man pages/docs/translations it was 1.90 GB, too close to GitHub's 2 GiB.
- `tools/image-qemu/boot-test.sh`: passed with plain virtio-vga and with virgl, and grown to a 12G
  disk (systemd-repart + `x-systemd.growfs`): SSH with the password after 20-23 s, the UI's
  websocket after 28-30 s, no failed units.
- CI (`zynthian-image.yml`, run 49634477395, by hand): build 2 min, the boot test with KVM on
  ubuntu-24.04 passed (SSH after 13 s), published in 1.5 min to `zynthian-latest`
  (1 749 680 128 bytes). Downloaded again: checksum OK, boot test passed, `pacman -Sy` and signed
  downloads from Arch and arch-builds work in it.
- Follow-ups 2026-12-15 (qt6-port, plugin-widgets on the public image): the session sets the output
  mode from the SMBIOS SKU `nura-screen=WxH` / `zynthian-screen=WxH` under QEMU (else 1280x800;
  `ZYNTHIAN_OUTPUT_MODE` wins), vm-run.sh passes it; no sudo lecture; Nura's kiosk plugin set
  (zynthian-lv2-plugins, eDrumSynth, FM1Player, mdt-va-lv2, anton-ctrl, zynthian-help, jq) in both;
  zynthian-desktop 1-7 rescans the engines at the first start (zynthian-sys-config's defaults: 297
  engines, 41 synths enabled instead of only ZynAddSubFX); noto-fonts out. Image 1.93 GB.

## 22. The kiosk as a package: zynthian-kiosk

The kiosk was written into the image and the test base by `tools/zynthian-kiosk.sh` only, so
existing installs and overlays never got kiosk fixes (qt6-port, 2026-12-17). Now the package
`zynthian-kiosk` (`pkgs/zynthian/zynthian-kiosk`, arch `any`), the Arch counterpart of Nura's
postmarketos-ui-zynthian; [qemu-image.md](qemu-image.md) "The kiosk package".

**Status:** done (2026-12-17).

- Contents: the session scripts in `/usr/lib/zynthian-kiosk/` (not `/usr/local`: the admin's), with
  the latest behaviour (software cursor under QEMU, `/etc/default/zynthian-cage` winning, the
  SMBIOS screen size, the first run, the rescan through zynthian-desktop, `ZYNTHIAN_UI_WS_BIND`,
  the restart race wait); `zynthian-firstrun.service` before webconf (as Nura's);
  `zynthian-kiosk-setup USER`; `/etc/default/zynthian` and `/etc/default/zynthian-kiosk` as
  backup files; `/etc/default/zynthian-cage` not shipped (template in `/usr/share/zynthian-kiosk/`).
- greetd: no drop-in directory, `/etc/greetd/config.toml` is greetd's: decided against editing it
  (backup= of another package's file, or a one-time .install edit that later fixes wouldn't reach).
  A greetd.service drop-in starts greetd with `--config /run/zynthian-kiosk/greetd.toml`, made
  before each start from `KIOSK_USER` (default `user`) in `/etc/default/zynthian-kiosk`; the
  autologin user is a setting, so the package doesn't need to know the machine's user.
- Per machine, still in the scripts: passwords, sudo (the lecture file, the test VM's NOPASSWD),
  SSH, the firewall, the ALSA sequencer timer, the test dependencies.
- Migration: `pacman -Syu zynthian-kiosk && systemctl restart greetd`; the `.install` removes the
  script's files (by its marker) and sets greetd's config back; the old `/etc/default/zynthian` is
  kept (the package's as `.pacnew`; no file conflict for an unowned backup file). Tested on two
  overlays of arch-zynthian-20261217-2 (pacman -U of the local build, then `pacman -Syu
  zynthian-kiosk` from the published repository): the kiosk comes back after `systemctl restart
  greetd` (and `restart tinydm`, a reboot, two quick restarts) with the websocket bind kept.
- Published by build.yml run 49943969365 (`zynthian-kiosk 1-1`, x86_64 and aarch64). Test base
  refreshed to `arch-zynthian-20261217-3` (zynthian-kiosk 1-1; the old base's
  `/etc/default/zynthian` replaced by the package's plus the test VM's `ZYNTHIAN_UI_WS_BIND`), a
  fresh overlay checked (kiosk from `/usr/lib/zynthian-kiosk`, no `/usr/local` leftovers, webconf
  and zynthian-firstrun active, no failed units); gc removed 20261217-2. Public image rebuilt
  (zynthian-image.yml run 49944802680): boot test passed (cage runs
  `/usr/lib/zynthian-kiosk/zynthian-kiosk`, software cursor, websocket on localhost, 1280x800),
  1 929 052 160 bytes.

## 23. Upstream's Tk UI in the test VMs: zynthian-ui-tomita in place of zynthian-ui

zynthian-ui's `tools/qemu_compare.sh` (qt6-port, 2026-12-17) compares the Qt UI with upstream's Tk
UI in arch-zynthian overlays: zynthian-ui-tomita installed in place of zynthian-ui, the kiosk
running it. (zynthian-ui-vangelis was asked for too, then dropped by the user: not packaged.)

**Status:** done (2026-12-17); [test-vm.md](test-vm.md) "Switching the UI".
- Overlay of arch-zynthian-20261217-3: `yes | sudo pacman -S zynthian-ui-tomita` (0_git20261213-2,
  published) removes zynthian-ui (2610_git20261215223711-1) after "Remove zynthian-ui? [y/N]"; the
  dependents (zynthian-kiosk, zynthian-desktop, zynthian-webconf) depend on `zynthian-ui`
  unversioned: nothing to change. `systemctl restart greetd` and a reboot (ZYNTHIAN_UI=qt or tk):
  `python3 ./zynthian_main.py` in cage, screenshot shows the Tk mixer, no tracebacks in
  `journalctl -t zynthian-kiosk`, webconf up; `zynthian-desktop --ui tk` under xvfb-run too.
  `yes | sudo pacman -S zynthian-ui` back ("Remove zynthian-ui-tomita? [y/N]"): the Qt UI again.
- Fixed: zynthian-kiosk 1-2: tomita's tree has no `desktop/zynthian_firstrun.sh`, so
  zynthian-firstrun.service failed at every boot and the kiosk logged "No such file": the service
  has `ConditionPathExists=` (skipped), the kiosk calls it only if present (tomita's launcher runs
  setup_desktop.sh itself). zynthian-desktop 1-8: `--ui tk` warned "zynthian_desktop.sh has no
  start_ui any more" with tomita's launcher: only warned now when the tree has a Qt UI (else
  there's only one UI to start). Both tested in the overlay (local builds, pacman -U).
- Local note: out/x86_64 held a stale zynthian-jalv (20261128) that shadowed the published one
  (fm1player-lv2 needs >= 20261212) in `build.sh --published`: removed from the local repository.


## 24. zynthian-ui-tomita from strand/port

The user (2026-12-17): the Tk UI of the Qt/Tk compare pair built from hjanetzek/zynthian-ui's
branch `strand/port` (upstream tomita + the strands devtools, upstream and port: what we propose
upstream) instead of upstream tomita + nura-builds' patch series, to test the proposals
continuously.

**Status:** done (2026-12-17); [desktop.md](desktop.md), [ci.md](ci.md) "zynthian-ui-tomita".
- pkgs/zynthian/zynthian-ui-tomita 0_git20261215220123-1: strand/port a2a600494b30 as a tarball, no
  patches; tracked by track.yml (`time,forced`: a force push to an older committer time raises
  pkgrel). tools/zynthian-upstream-sync.sh retired (nothing else used the series).
- Compared with the old series (qt6-port: strand/port is a complete Tk tree): in strand/port but
  the ctrldev user driver folders (strand ctrldev, deliberately: not needed for the Tk UI) and the
  three touch-keypad LED patches (0026-0028: they still apply to strand/port, i.e. not there).
- The tree now has `desktop/zynthian_firstrun.sh` (zynthian-kiosk runs it again; the comments in
  zynthian-kiosk about tomita having none are stale, harmless).

## 25. Test VM names, owners and purposes

The user (2026-12-19): test VM names must be descriptive, and each VM must say who runs it and
why (several sessions share `/mnt/ssd860/qemu`; names like `ls`, `pc2`, `test` say nothing).

**Status:** done (2026-12-19); [test-vm.md](test-vm.md) "The CLI".
- `vm.sh new` / `vm-new.sh NAME` require `--owner WHO` (default `$VM_OWNER`; A-Z a-z 0-9 . _ -,
  `OWNER=` in vm.env, kept by `start`) and `--purpose TEXT` (one line, in `NAME/purpose`, read with
  `head -n 1`, never sourced); missing ones fail with an example. New names: 6-40 characters of
  a-z 0-9 -, at least one hyphen, not at either end. Existing VMs keep working (only `new` checks).
- `list`: NAME, OWNER (`?` for older VMs), PURPOSE (40 characters), STATE, CREATED, LAST ACTIVITY
  (newer mtime of serial.log and disk.qcow2), PORTS, aligned. `idle [HOURS]` (default 12): running
  VMs without activity that long; stops nothing. vm-base.sh's work VM: owner `vm-base`.
- Callers: no script or workflow ran `vm.sh new` (vm-snapshot-test.sh takes an existing VM);
  docs (test-vm.md's example, desktop.md, AGENTS.md) updated.
- Tested: `ls`, `pc2`, `test`, `abcdef` refused; missing/invalid owner and purpose refused;
  `vm.sh new --owner device-testing --purpose "vm.sh naming test" vmnames-check`, start (4 vCPUs,
  OWNER kept), list, idle 0 / idle, rm; shellcheck: no new findings beyond the scripts' existing
  `VAR=` style (SC1007).
