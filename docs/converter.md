# The converter: tools/apk2pkg.py

```sh
tools/known-packages.sh                       # cache/known-x86_64.txt: Arch's package names + provides
tools/apk2pkg.py --known cache/known-x86_64.txt \
    ~/bastel/github/nura-builds/aports/lv2/foo-lv2 pkgs/lv2/foo-lv2
# review PKGBUILD and CONVERT-NOTES, fix, build with tools/build.sh, delete CONVERT-NOTES
```

It's the mechanical part of the skill `apkbuild-to-pkgbuild`; every converted PKGBUILD gets a hand
review and a container build before it counts as done.

## How it works

- **Parsing:** the APKBUILD is sourced in a clean `bash --noprofile --norc` with `$srcdir`,
  `$pkgdir`, `$startdir`, `$subpkgdir` set to markers and `CARCH=x86_64`; the variables it defines
  are read back NUL-separated (`compgen -v` before/after). No regex parses a value. Function bodies
  are copied verbatim from the file, comments included: bash's `declare -F` under `extdebug` gives
  the line a function starts at, it ends at the next line that is only `}` (one-line functions
  are handled too).
- **Unexpanding:** sourcing expands `$pkgname`, `$pkgver`, `$_commit`; the converter turns
  sources and the builddir back into references (longest value first, `${}` where a character
  would join the name), so a version or commit bump stays a one-line change.
- **Fields:** arrays; `arch="all"` → `x86_64 aarch64 armv7h`, `noarch` → `any`, `armv7` →
  `armv7h`, `!arch` negations, others dropped; `sha512sums` reordered to `source`; `pkgrel` reset
  to 1 (the nura-builds `rN` is in the header comment); `builddir` → a `cd` at the top of each
  function; header comments and the comments directly above each variable are carried over.
- **Dependencies:** `tools/depmap.tsv` (exact names first), then rules: strip
  `-dev`/`-libs`/`-static` and look up again, `py3-x` → `python-x`, otherwise unchanged
  (nura-builds' own packages keep their names). `so:`/`cmd:`/`pc:` must be in the map. With
  `--known`, names that aren't an Arch package or provide are reported.
- **prepare():** `default_prepare` → one `patch -Np1 -i "$srcdir/x.patch"` per patch in `source`
  (or a generated prepare() when there was none).
- **options:** `!check` is dropped (makepkg has no such option; a check() from the APKBUILD is
  kept, see below), `!strip` kept, others (`net`, `!tracedeps`, `pmb:*`) dropped with a note.
- **install scripts:** `$pkg.post-install` etc. → `$pkg.install` with `post_install()` etc.
  (shebang and trailing `exit 0` removed, re-indented); not a source any more; in split packages
  `install=` goes into the owner's package function.
- **replaces:** written as a comment: Alpine's `replaces` lets a package overwrite another's
  files, pacman's means "obsoletes" (`-Syu` would remove the other package).
- **Subpackages:** `-dev`, `-doc`, `-openrc`, `-lang`, `-dbg`, ... with abuild's default
  functions are dropped (their files stay in the main package). Real ones become
  `pkgbase=main; pkgname=(subs... main)` keeping Alpine's model: `_stage()` runs the APKBUILD's
  package() once into `$srcdir/staging` (inside fakeroot, from whichever package function runs
  first), `amove` becomes `_amove` (a `mv` out of the staging directory), `$subpkgdir` → `$pkgdir`,
  and the main package goes last and takes what's left (`cp -a`). `pkgdesc`/`depends`/
  `provides`/`replaces`/`license` string assignments in package functions become arrays
  (`$pkgname=$pkgver-r$pkgrel` → `"$pkgname=$pkgver-$pkgrel"`).
- **CONVERT-NOTES** lists the rest: unknown names, triggers, `pkgusers`/`pkggroups`, `depends_dev`,
  `custom` licences, lines that mention `$CARCH`, musl, `abuild-meson`, `gpep517`, `$JOBS`, cross
  variables, udev rules in `/etc`, postmarketOS, objcopy/`ld -r` tricks (LTO), and always the
  reminder about runtime dependencies.

## What it can't do (the hand review)

1. **Runtime dependencies.** abuild adds shared-library dependencies itself; makepkg doesn't. Every
   converted recipe needs `depends=()` by hand: build, run `namcap` on the package in a container,
   add what it reports. Arch splits `gcc-libs` into `libgcc` and `libstdc++` now; C++ plugins
   need both, C ones only `glibc`.
2. **check() with !check.** nura-builds turned check off almost everywhere. The converter keeps
   the APKBUILD's check(), so the build runs it; if the tests can't run on Arch, remove check()
   and say why. On Arch more tests run than on Alpine: `lv2_validate` is in Arch's `lv2` package
   (it needs `sord` for `sord_validate`), `lv2lint` is in `extra`, so validators that run "where
   installed" do run once they're in `checkdepends`.
3. **LTO.** Arch's makepkg.conf builds with `-flto=auto`; abuild doesn't. Builds that post-process
   objects (objcopy symbol renames, `ld -r` merges) need `options=('!lto')`.
4. **Paths chosen for postmarketOS.** E.g. udev rules in `/etc/udev/rules.d` (to dodge mkinitfs'
   trigger on `/usr/lib/udev`): on Arch they belong in `/usr/lib/udev/rules.d`.
5. **Licences.** Arch requires the licence file for MIT, BSD, ISC, ... (not in its `licenses`
   package) under `/usr/share/licenses/$pkgname/`; namcap reports it as an error.
6. **Comments about dropped dependencies** (e.g. `# bash: ...` above a makedepends without bash):
   the converter notes the dropped name, the comment needs a hand edit.
7. **Variables used as lists** in package functions (`depends="$_depends_dev"`) and assignments
   inside `case` statements: left as they are, with a note.

## Per recipe (iteration 2)

| Recipe | Converter got wrong | Fixed by hand |
|---|---|---|
| `lv2/edrumsynth-lv2` | nothing in the build; no runtime depends | `depends=(glibc)` (namcap); `checkdepends` + `sord lv2lint`: Arch's `lv2_validate` and `lv2lint` make mdt-lv2's validator tests run (14/14 pass, nura-builds ran 13) |
| `lv2/string-machine-lv2` | emitted `options=('!check')` (makepkg: "unknown option"; converter fixed); the `# bash:` comment survived the dropped `bash` makedepend | `depends=(glibc libgcc libstdc++)`; comment; patch kept (nura-builds' own 13 % speedup, not musl). File list identical to nura-builds' armv7 `.apk` |
| `lv2/mdt-va-lv2` | check() failed: `lv2_validate` (Arch's lv2) without `sord_validate` | `checkdepends=(sord lv2lint)` (13/13 pass), `depends=(glibc)` |
| `zynthian/zynthian-sys-config` | `options=('!check')` (as above); `replaces=('zynthian-data')` with pacman's meaning (would remove zynthian-data on -Syu; converter now comments it out) | `replaces` removed with a comment; `depends=(bash)` (the templates include bash scripts). Checked: nura's engine entries merged into `engine_config.json` (1318 engines), nura's keymap entry in `keymaps.json` |
| `lv2/amyboard-usbif` (+ `amyboard-dsp-lv2`; now `amyx-usbif`, `amyx-dsp-lv2`) | global `_staging="$srcdir/staging"` was `/staging` (`$srcdir` isn't set when makepkg sources the PKGBUILD; converter fixed); `.install` re-indentation | `options=('!lto')` (objcopy can't rename symbols in LTO objects); udev rule → `/usr/lib/udev/rules.d` (+ the `.install` comment); `depends` (glibc libgcc libstdc++ alsa-lib rtaudio rtmidi; `amyx-test` didn't start without librtaudio); MIT licence files (amyx's, and stmlib's for the MI code in the LV2 package). 11/11 tests pass |

All five built in a clean container (`tools/build.sh`), installed together from `[arch-builds]`
in a fresh container: `lv2ls` lists the 10 plugins, `amyx-test`/`amyx-dsp` run; namcap is clean
except for noise (`bash`/`sh` "uninstalled dependency" on shell scripts).

## Converting all of nura-builds (smoke test)

Converting all 121 recipes (`aports/*/*/APKBUILD`) and running `makepkg --printsrcinfo` on the results (parsing only, no
build) found two more converter bugs, fixed: a `$builddir` inside an already quoted string
(`"$builddir/$d"`, microdexed-touch) broke the quoting; subpackage `depends="$pkgname=$pkgver-r$pkgrel"`
was single-quoted; `license=` and `replaces=` assignments in the main package() stayed strings.
Now 120 of 121 parse; `qt6-qtwayland` (not needed: Arch has Qt) assigns `depends` inside a `case`
statement, which is left as it is with a note. Parsing isn't building: each recipe still needs
the hand review above.

## zynthian's recipes (iteration 5)

Written by hand (the converter only produced a start for zynthian-jalv): they build from
checkouts in nura-builds (`--src`), which a PKGBUILD replaces by a pinned commit's tarball. Things
that will come up again in converted recipes:
- `-Werror` in upstream CMake files breaks with Arch's `-D_FORTIFY_SOURCE=3` (unchecked
  `fread()`, `write()`: `warn_unused_result`); Alpine's flags don't trigger it. Drop `-Werror` in
  prepare() (a `-Wno-error` in CXXFLAGS loses against `add_definitions(-Werror)`).
- Rust crates that build C code with `cc` (mlua's vendored Lua) and end up in a cdylib: Arch's LTO
  makes the C objects GCC bitcode, which the Rust link drops (undefined symbols at load time):
  `options=('!lto')`. On aarch64/armv7h ALARM builds without LTO anyway.
- `CMAKE_BUILD_TYPE=None` (Arch's flags only) instead of nura-builds' `RelWithDebInfo`/`Release`.
- Alpine triggers become alpm hooks with `NeedsTargets` (the paths come on stdin, relative, without
  the leading slash).

## The factory snapshots' plugins and engines (iteration 7)

Converted in one go (`tools/apk2pkg.py` on 27 recipes, all parsed), reviewed by hand, built in CI.
What came up, beyond the runtime depends every recipe needs:
- **musl compatibility in JUCE recipes** (helm, kr106, distrho-ports, linuxsampler): nura-builds
  adds an `execinfo.h` stub, `-D_LARGEFILE64_SOURCE`, `_NL_IDENTIFICATION_*`/`_NL_ADDRESS_*`
  defines, `#if defined (__GLIBC__)` guards. All dropped on glibc. `-include utility` and
  `-Wno-template-body` (GCC 15) stay.
- **nura-builds' ARM speedups:** kept where they are DSP changes that help everywhere (kr106's four
  patches, helm's equal chunks, zynaddsubfx's watchpoint fix); distrho-ports' inline `floorf`/
  `exp2f` replacements (written against musl's libm on armv7) only on armv7h.
- **"-O3 because abuild's -Os came last"** comments: on Arch the distribution's `-O2` comes last
  the same way, so the explicit `-O3` stays where nura-builds measured it.
- **Packages Arch has but Arch Linux ARM lacks** (dpf-plugins-lv2, dragonfly-reverb-lv2, eq10q,
  artyfx, zam-plugins-lv2, linuxsampler, clthreads, clxclient): built for aarch64/armv7h only under
  Arch's name, so `zynthian-desktop` depends on the same names on both architectures. zam-plugins,
  clthreads, clxclient and linuxsampler come from Arch's PKGBUILDs (`gitlab.archlinux.org/
  archlinux/packaging/packages/<name>`), the others from nura-builds' DSP-only recipes. ALARM also
  lacks zita-convolver and dssi: zam-plugins builds without the former (bundled copy), linuxsampler
  without a DSSI plugin.
- **Packages under Arch's name with our patches** (distrho-ports-lv2, linuxsampler, aeolus; on
  aarch64 zynaddsubfx): pacman takes a package from the first repository that has it, so
  `[arch-builds]` must come before `[extra]` (docs/desktop.md says before `[core]`); the build and
  test containers put it there.
- **aeolus:** zynthian's fork against Arch's `clthreads`/`clxclient` (nura-builds compiled them into
  the recipe, Alpine has neither).
