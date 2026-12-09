# Plan: an Arch Linux version of nura-builds

Written 2026-12-03 from an analysis of nura-builds at `743f202` (main). nura-builds builds Nura
(postmarketOS, Alpine edge) packages and images: zynthian with its Qt UI, ~100 LV2 plugins, Pure
Data externals and engines, device kernels for phones. This repository is to do the same for Arch
Linux and Arch Linux ARM.

## Goal and scope

1. A pacman repository with zynthian (zynthian-ui, zyncoder, zynthian-data, zynthian-sys-config,
   zynthian-webconf, zynthian-packages, zynthian-jalv, DrivenByMoss) and the plugins/engines
   zynthian uses that Arch doesn't have, for x86_64 and aarch64 first, armv7h at the end of the plan, installable
   on an existing Arch / Arch Linux ARM system: `pacman -S zynthian-ui`.
2. Later: images for QEMU, Raspberry Pi 4 (zynthian kits), ODROID N2, Lenovo IdeaPad Duet.
3. Not planned: the phones (Galaxy S III Neo, S5 mini, Pixel 3). postmarketOS provides what they
   need (deviceinfo, mkinitfs with USB networking and root in userdata, boot-deploy for Android
   boot images, firmware packages, charging/power key conventions); Arch has none of it. They stay
   on nura-builds; their kernel patch stacks could be shared later.
   (2026-12-09: pmOS' mkinitfs and boot-deploy do run on Arch with small patches, tested in
   QEMU: [mkinitfs-on-arch.md](mkinitfs-on-arch.md). The first phone, the Xiaomi Redmi Note 2,
   has packages and an image: [devices/xiaomi-hermes.md](devices/xiaomi-hermes.md), iteration 16.)

## What nura-builds has (where to look)

nura-builds checkout: `~/bastel/github/nura-builds` (read it, don't change it from here; other agents
work there).

| nura-builds | What | Here |
|---|---|---|
| `aports/lv2`, `aports/engines`, `aports/pd`, `aports/zynthian-jalv` | 99 plugin/engine/PD recipes (APKBUILD) | convert, or use Arch's package (26 are in Arch's `extra`, see below) |
| `aports/zynthian/*` | zynthian's own recipes: zynthian-ui, zyncoder(-hw), zynthian-data, zynthian-sys-config, zynthian-hw, postmarketos-ui-zynthian (kiosk) | convert with care; the kiosk package becomes our own session package |
| `aports/qt6`, `aports/pyside6` | Qt 6.12 / PySide6 | not needed: Arch has Qt 6.12.1, PySide6 6.12.1 |
| `aports/mesa` | Mesa with a freedreno a3xx fix (armv7 phone) | not needed (phones out of scope) |
| `aports/kernel` | PREEMPT_RT kernels (linux-rpi-rt, amlogic-rt) | phase 3 |
| `aports/base` | nura-builds-repo, nura-powerkey, nura-qemu-guest | rewrite as needed |
| `sets/*.sh`, `targets/*.sh` | package sets (what, which arches, extra CFLAGS) and targets (source checkouts, stages) | same concept |
| `scripts/plan-packages.py` | decides what to build: recipe hash vs. `manifest.json` and the published index | adapt: pacman `.db` instead of APKINDEX |
| `scripts/publish.sh`, `scripts/apkindex.py` | merge new packages into the published index, sign, upload to the release | rewrite with `repo-add`/`repo-remove`, GPG |
| `scripts/setup.sh`, `build.sh`, `build-set.sh` | pmbootstrap setup and builds (pmbootstrap-specific) | rewrite: clean container builds |
| `scripts/abuild-cpu.conf`/`.sh` | CPU baseline per arch (armv7: NEON/VFPv4) and per-set CFLAGS | same idea in makepkg.conf |
| `scripts/check-updates.py`, `check-abi.py` | weekly upstream-version and soname checks | adapt |
| `.github/workflows/*` | sets.yml, build-set.yml, zynthian.yml, build-target.yml, packages.yml, plugin.yml | same structure |
| `docs/packaging-guide.md`, `docs/lv2-plugins.md` | how recipes are written, plugin state | read before converting |

## Decisions (proposed; the user decides where marked)

- **Build environment:** clean containers, never the host. x86_64: the official `archlinux` image
  (devtools' `makechrootpkg` in it, or plain `makepkg` as an unprivileged user in a fresh
  container per package). aarch64/armv7h: an Arch Linux ARM root filesystem imported as a docker
  image (`os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz`, `-armv7-latest`), run
  natively on arm64 runners, under qemu-user (binfmt) locally.
- **Recipes:** one PKGBUILD directory per package under `pkgs/<group>/<pkgname>/` (groups as in
  nura-builds: lv2, engines, pd, zynthian, base). Converted by a script (`tools/apk2pkg.py`) and
  reviewed by hand; the converter is a starting point, not a build step.
- **Use Arch's packages where they exist** (26 of the 99 plugin/engine recipes, often newer), unless
  nura-builds carries a patch that matters (list them in `docs/arch-differences.md`).
- **Repository:** release `<arch>` per architecture with `arch-builds.db.tar.gz`, packages, `.sig`
  files; signed with a CI GPG key (secret). Repository name `arch-builds` (user: final name).
  The key exists (created by the user, 2026-12-03): ed25519, uid "arch-builds CI", fingerprint
  `42B6 59DC F791 26CD DCA7 F28A 78B1 BEB6 9719 E799`; the public key is `keys/arch-builds.asc`,
  the private key (armored, no passphrase) the GitHub secret `ARCH_BUILDS_GPG_KEY`. Publishing
  imports it into a temporary `GNUPGHOME` in the job and signs each package (`.sig`) and the
  database (`repo-add --sign --key 42B659DCF79126CDDCA7F28A78B1BEB69719E799`). Devices trust it
  with `pacman-key --add keys/arch-builds.asc && pacman-key --lsign-key
  42B659DCF79126CDDCA7F28A78B1BEB69719E799`. Creating releases that publish packages still needs
  the user's OK.
- **CPU baseline:** Arch's defaults (x86-64, armv8-a, ALARM's armv7-a with NEON); no x86-64-v3.
  Per-set extra CFLAGS as in nura-builds (the armv7 plugins set: `-funsafe-math-optimizations
  -O3`). LTO as the distribution does it: Arch's x86_64 builds with LTO, ALARM's (aarch64, armv7h)
  without (`!lto` in its makepkg.conf, kept).
  CachyOS' flags and measurements of -O3, fast-math and x86-64-v2/v3 on our plugins:
  [compile-flags.md](compile-flags.md) (2026-12-05: keep this baseline; x86-64-v2 for the DSP sets
  is the cheap option if the user wants it).
- **Remote:** `github.com/hjanetzek/arch-builds` (created by the user, 2026-12-03).

## Recipe conversion (APKBUILD to PKGBUILD)

Most of an APKBUILD maps directly (both are bash with build/check/package functions). Numbers at
`743f202` (134 APKBUILDs):

| APKBUILD feature | Recipes | PKGBUILD |
|---|---|---|
| `pkgname`, `pkgver`, `pkgrel`, `url`, `license`, `source`, `sha512sums` | all | same names; `arch=('x86_64' 'aarch64' 'armv7h')` or `('any')`; source arrays; `sha512sums=()` |
| `depends`, `makedepends`, `checkdepends` | all | arrays, names mapped: `foo-dev` → `foo`, `py3-x` → `python-x`, `so:libfoo.so.1` → the package, `cmd:x` → the package (a mapping table) |
| `default_prepare` (applies `*.patch` from source) | 71 | makepkg doesn't: explicit `patch -Np1 -i "$srcdir/x.patch"` in `prepare()` |
| `subpackages=` (incl. `-dev`, `-doc`) | 38 | `-dev`/`-doc` usually dropped (Arch ships headers and docs in the package); real splits become `pkgname=(a b)` with `package_a()`/`package_b()`; `amove` (17) becomes explicit `mv` |
| `install=` (post-install etc.) | 10 | `install=pkg.install` with `post_install()`/`post_upgrade()` |
| `triggers=` | 1 | an alpm hook (`/usr/share/libalpm/hooks/*.hook`) |
| `options="!check"` | 130 | `options=(!check)` only where the tests don't run; try enabling check() |
| `replaces=`, `provides=` | 5, 3 | `replaces=()`, `provides=()`, `conflicts=()` |
| musl patches / workarounds | 29 recipes mention musl | drop where they are musl-only (glibc) |
| `CARCH` cases (`armv7`, `aarch64`) | 5 | Arch names `armv7h`, `aarch64`, `x86_64` |
| `pmb:` options, `_pmb_groups` | 7, 1 | postmarketOS-specific: drop, handle in the session package |

## Phases

1. **Packages, x86_64 and aarch64 (no images).** Container build tooling, the converter, the
   zynthian recipes and the plugins Arch lacks, a local pacman repository; then CI (sets, plan,
   publish). Done when `pacman -S zynthian-ui` on a clean Arch container installs zynthian, and
   zynthian starts headless there (`QT_QPA_PLATFORM=offscreen`) with jackd on the dummy driver.
   **Milestone (user, 2026-12-03): zynthian as a normal user on an Arch desktop, playing the
   default performances** (the factory snapshots): their engines and plugins, a test that loads
   each snapshot and checks that it plays, and a desktop package with the steps from a fresh Arch
   desktop (iterations 6-9). Then the rest of the plugins (iteration 10).
2. **The session package** (our kiosk: autologin + cage or niri, PipeWire/JACK, realtime limits)
   and **images** for QEMU, then Raspberry Pi 4 (Arch Linux ARM's `linux-rpi`, then the RT kernel)
   and ODROID N2, then the Duet (Chromebook kpart, `vboot-utils`).
3. The RT kernels, the weekly checks (upstream versions, sonames).
4. **armv7h**, at the end (user, 2026-12-03): Arch Linux ARM's armv7h lags behind and has no
   VFPv4 baseline; what's known so far is in iterations.md (4, 11).

Iterations of phase 1: [iterations.md](iterations.md).

## Risks and open questions

- Arch Linux ARM lags behind Arch (packages, sometimes weeks); aarch64 packages built against it
  need its versions, not Arch's. Build against ALARM for ALARM.
- armv7h on GitHub's arm64 runners: checked 2026-12-03 (Neoverse-N2): they run AArch32 code
  natively; `uname -m` says aarch64 inside the container (iterations.md, 4).
- zynthian-ui's packaging in nura-builds builds from checkouts (`--src`) and seeds bundled Python
  packages (`aports/zynthian/seed-distfiles.sh`): read those before converting.
- Licences: `amyx-bazzline-lv2` is LXR02 Open-Source (non-commercial); keep the licence field and
  file.
- What exists in the AUR (x42, MOD plugins, sooperlooper, python-pyalsaaudio): use as a reference,
  don't depend on the AUR in CI.
- To decide later (the user): `NoExtract` in the phone images' `pacman.conf` for docs and
  translations (`usr/share/doc/*`, `usr/share/man/*`, `usr/share/info/*`, `usr/share/gtk-doc/*`,
  `usr/share/locale/*` except the wanted languages). Arch doesn't split `-doc`/`-lang` (or `-dev`)
  packages as Alpine does: an Arch install is roughly 10-25 % larger on disk than Nura's, mostly
  docs and translations rather than headers. Headers (`usr/include/*`) stay unless nothing is ever
  built on the device (the Pi 2 SDIO bench builds a module against them).
