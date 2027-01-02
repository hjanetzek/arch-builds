# SuperCollider: develop (3.15.0-dev) and its plugins

Since 2027-01-02 arch-builds builds SuperCollider from its develop branch for norns-ease (the
user's decision; the assessment: zynthian-stuff `research/2027-01-02-supercollider-3.15-dev-for-norns.md`),
Arch only (nura-builds stays at Alpine's 3.14). Everything that builds against SuperCollider's
plugin API comes with it, all pinned to explicit commits and moved together:

| recipe | source | pkgver |
|---|---|---|
| `pkgs/engines/supercollider` | supercollider/supercollider develop at `_commit` | `3.14.99.dev.r<committer time, UTC>.g<sha7>` |
| `pkgs/engines/sc3-plugins` | supercollider/sc3-plugins main at `_commit` | `3.14.1.r<committer time, UTC>.g<sha7>` |
| `pkgs/engines/supercollider-ptr-plugins` | FormantTriPTR, PulsePTR, TrianglePTR (unchanged) | its own, pkgrel + 1 per supercollider move |
| `pkgs/engines/supercollider-portedplugins` | PortedPlugins 0.4.2 (unchanged) | its own, pkgrel + 1 per supercollider move |
| `pkgs/engines/mi-ugens` | mi-UGens 0.0.9 (unchanged) | its own, pkgrel + 1 per supercollider move |

## In place of Arch's packages

`supercollider` and `sc3-plugins` keep Arch's package names and replace Arch's (extra) packages
wherever arch-builds is used, as our jack2 does: `[arch-builds]` comes before `[core]`/`[extra]`
in pacman.conf, so pacman takes ours (it takes a package from the first repository that has it).
Arch's sc3-plugins (built for 3.14's plugin API 3) must not meet a 3.15 scsynth (it refuses those
plugins), hence our sc3-plugins too. The recipes follow Arch's PKGBUILDs (options, depends,
files); the differences are in their headers.

**The version scheme:** `3.14.99.dev.r<YYYYMMDDhhmmss>.g<sha7>` (develop's commit, its committer
time in UTC, as the other git-time versions here). pacman (vercmp) orders it

```
3.14.1-7 (Arch) < 3.14.2 < 3.14.99.dev.r20261227151439.g9311a66 < 3.14.99.dev.r20270115120000.g... < 3.15.0alpha0 < 3.15.0beta1 < 3.15.0rc1 < 3.15.0
```

so a system with Arch's 3.14.1 upgrades to it, develop's commits go up by time, and any 3.15.0
release or pre-release sorts above it. Not `3.15.0dev...`: pacman puts `3.15.0dev` *above*
`3.15.0beta1` ("dev" > "beta"), `3.14.99` is below every 3.15.0 variant; no `~` needed. The base
comes from the commit's `SCVersion.txt` (`3.15.0-dev` → `3.14.99.dev`). sc3-plugins main is past
its last tag (`Version-3.14.1`): `3.14.1.r<time>.g<sha7>`, above Arch's 3.14.1-1, below 3.14.2
and 3.15.0. When SuperCollider 3.15.0 is released (planned September 2027): switch the recipes
to the release tarballs (or drop them for Arch's).

## The plugin API coupling

develop's plugin API (8.0 at 9311a66; plugins are `.scx` on Linux, `.so` still load with a
warning; 3.14's are refused) still changes between commits without a version bump. So:

- every plugin recipe has `_scver` = supercollider's pkgver and
  `depends=("supercollider=$_scver" ...)`: a plugin package built for another supercollider
  commit can't be installed with this one; pacman refuses an upgrade of supercollider alone
  while an old plugin package requires the old one (`breaks dependency 'supercollider=...'`).
- the plugins build against the **installed** supercollider's headers (`/usr/include/SuperCollider`;
  sc3-plugins as in Arch's PKGBUILD, the three small ones through a `$srcdir/sc` tree in the
  layout of SuperCollider's source, with nova-simd and nova-tt at supercollider's gitlinks for the
  supernova plugins), and `prepare()` stops when the installed supercollider isn't `_scver`: no
  SuperCollider source tarball of its own that could be another commit.
- one push builds them all in order: tools/ci-plan.py orders the planned recipes by their
  depends/makedepends, so supercollider first (from the local repository of the run), then the
  plugins against it.

No `FORCE_AFTER` (sets/README.md): a forced rebuild at the same version wouldn't change the
exact dependency (nor would pacman upgrade to it); the version bump below is what makes pacman
take the new packages.

## Moving to a new develop commit

```
tools/supercollider-bump.py [--sc REF] [--sc3-plugins REF] --commit
git pull --rebase && git push
```

REF: a branch, tag or commit (default develop's and main's heads). It moves supercollider
(`_commit`, pkgver, pkgrel 1, the submodule pins from the gitlinks: nova-simd, nova-tt, hidapi,
utf8proc), sc3-plugins (its commit, or pkgrel + 1 at the same commit) and every other plugin
recipe (`_scver`, `_novasimd`/`_novatt`, pkgrel + 1), downloads and hashes the changed sources,
and makes one commit. Versions only go up (an older commit fails). `tools/supercollider-bump.py
--check` (no network) says whether every plugin recipe names supercollider's pkgver. A new
recipe that builds against the plugin API goes into its `PLUGINS` list, with `_scver` and the
exact dependency.

Check the run afterwards: build.yml is green with failed packages (KEEPGOING): look for
"failed on" in the build logs and for the versions in the releases `x86_64` and `aarch64`.
A new develop commit may need source changes in the plugins (removed members and headers):
that's a failed plugin build in the same run.

## What else changes with 3.15 (norns)

- norns-community-scripts/-mods check() (tools/norns-community-recipes.py, identical to
  nura-builds' scripts/norns-community-recipes.py): 3.15's compiler prints `Error:` boxes that
  still compile, followed by "WARNING: From version 3.16.0 onwards the preceding error will be a
  compilation failure" (duplicate identifiers: splnkr, Eastwind): counted and reported as a
  warning, not a failure. An unclosed comment reads "Unclosed string." on 3.15 ("Open ended" on
  3.14): both fail the check.
- norns itself, Engine_SonicPi's v3 FX, stale v2 SynthDefs with LocalOut (a scsynth crash) and
  phonotype's `.asInt` (DeprecatedError): see the assessment.
