# SuperCollider: Arch's 3.14 in the main repository, develop (3.15.0-dev) in an overlay

Since 2027-01-02 (the user's decision) there are two SuperCollider lines:

- **The main repository** (`[arch-builds]`, releases `x86_64`/`aarch64`): Arch's `supercollider`
  and `sc3-plugins` (3.14.x from `[extra]`; no recipe of ours), and our 3.14 builds of the plugins
  Arch doesn't have (`pkgs/engines/supercollider-ptr-plugins`, `-portedplugins`, `mi-ugens`). norns
  (`pkgs/zynthian/norns`, norns-ease main) and the community bundles run on it.
- **The overlay repository `supercollider-dev`** (releases `supercollider-dev-x86_64`,
  `supercollider-dev-aarch64`, prereleases; database `supercollider-dev.db`; signed with the same
  key as arch-builds): SuperCollider's develop branch for norns-ease (the assessment:
  zynthian-stuff `research/2027-01-02-supercollider-3.15-dev-for-norns.md`; nura-builds stays at
  Alpine's 3.14), everything built against its plugin API, and norns from norns-ease's branch
  `ease-sc-dev`. The recipes are in `overlays/supercollider-dev/` (not under `pkgs/`, in no set:
  build.yml's plan never builds them, and tools that look up recipes by name in `pkgs/` never see
  a second `norns` or `supercollider-ptr-plugins`). No community bundles: those are `any` packages
  of the main repository.

From 2027-01-02 04:26 to the revert the same day the main repository itself had the develop
builds (supercollider 3.14.99.dev.r20261227151439.g9311a66-1 and the plugins built against it):
see "Back to 3.14" below for machines that installed them.

## The overlay's recipes

| recipe (overlays/supercollider-dev/) | source | pkgver |
|---|---|---|
| `supercollider` | supercollider/supercollider develop at `_commit` | `3.14.99.dev.r<committer time, UTC>.g<sha7>` |
| `sc3-plugins` | supercollider/sc3-plugins main at `_commit` | `3.14.1.r<committer time, UTC>.g<sha7>` |
| `supercollider-ptr-plugins` | FormantTriPTR, PulsePTR, TrianglePTR (as the main repository's) | its own, pkgrel + 1 per supercollider move |
| `supercollider-portedplugins` | PortedPlugins 0.4.2 + `fverb-sc315.patch` | its own, pkgrel + 1 per supercollider move |
| `mi-ugens` | mi-UGens 0.0.9 (as the main repository's) | its own, pkgrel + 1 per supercollider move |
| `norns` (norns, norns-desktop) | hjanetzek/norns-ease `ease-sc-dev` at `_commit` | `<update/version.txt>_p<committer time, UTC>` (as main's norns) |

The three small plugin recipes are the main repository's with the develop coupling (below) and a
pkgrel one above the main repository's (20221227-4, 0.4.2-5, 0.0.9-4 at the start), so that
enabling the overlay upgrades them with a plain `pacman -Syu`. Keep it so when a main recipe's
pkgrel goes up. The overlay's norns recipe is main's with `_commit` on ease-sc-dev and
`supercollider>=3.14.99` (it must not be installed with Arch's 3.14): a change to norns' build
goes into both recipes.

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
and 3.15.0. When SuperCollider 3.15.0 is released (planned September 2027): switch the overlay's
recipes to the release tarballs, or drop the overlay once Arch has 3.15.

## The plugin API coupling (overlay)

develop's plugin API (8.0 at 9311a66; plugins are `.scx` on Linux, `.so` still load with a
warning; 3.14's are refused) still changes between commits without a version bump. So:

- every overlay plugin recipe has `_scver` = supercollider's pkgver and
  `depends=("supercollider=$_scver" ...)`: a plugin package built for another supercollider
  commit can't be installed with this one; pacman refuses an upgrade of supercollider alone
  while an old plugin package requires the old one (`breaks dependency 'supercollider=...'`).
- the plugins build against the **installed** supercollider's headers (`/usr/include/SuperCollider`;
  sc3-plugins as in Arch's PKGBUILD, the three small ones through a `$srcdir/sc` tree in the
  layout of SuperCollider's source, with nova-simd and nova-tt at supercollider's gitlinks for the
  supernova plugins), and `prepare()` stops when the installed supercollider isn't `_scver`: no
  SuperCollider source tarball of its own that could be another commit.
- one overlay run builds them all in order: tools/ci-plan.py orders the planned recipes by their
  depends/makedepends, so supercollider first (from the run's local repository), then the plugins
  and norns against it.

## The main repository's plugins (3.14)

`pkgs/engines/supercollider-ptr-plugins` (20221227-3), `supercollider-portedplugins` (0.4.2-4,
unpatched: Fverb's own exports are 3.14's API) and `mi-ugens` (0.0.9-3) build against Arch's
installed supercollider headers as well (nova-simd and nova-tt at `Version-3.14.1`'s gitlinks),
`_scver=3.14.1` checked in `prepare()`, and depend on `supercollider<3.14.99`: never installable
with the overlay's supercollider (whose scsynth refuses them). With Arch's next supercollider
release the build fails in `prepare()`: raise `_scver` (and the nova pins to the new tag's
gitlinks) and pkgrel. The community bundles' compile check (norns-community-scripts/-mods
`check()`, tools/norns-community-recipes.py) runs against Arch's 3.14 in the main repository's
builds; the generator knows 3.14's and 3.15's messages (below). There's no bundle check against
the overlay.

## Builds: supercollider-dev.yml

```
gh workflow run supercollider-dev.yml                       # the plan: what the overlay lacks
gh workflow run supercollider-dev.yml -f packages=all       # everything again
gh workflow run supercollider-dev.yml -f packages="sc3-plugins mi-ugens" -f publish=false
```

`packages`: "plan" (the overlay's recipes whose version `supercollider-dev-<arch>`'s database
doesn't have: `tools/ci-plan.py --plan --dirs overlays/supercollider-dev`), "all", or names or
directories in overlays/supercollider-dev (only those); a publishing run for named ones takes the
plan's along, as build.yml. The builds run in the usual containers with both repositories
(`tools/ci-build.sh --overlay supercollider-dev`: the run's own packages, then
`[supercollider-dev]`, then `[arch-builds]`, then Arch), and publish only into the overlay
(`tools/ci-publish.sh --repo supercollider-dev`, concurrency `publish-supercollider-dev-<arch>`).
One run at a time (group `supercollider-dev`, not build.yml's). Pushes don't start it: after a
bump, start it by hand; norns-release.yml starts it for ease-sc-dev's norns.

As with build.yml, a run with a failed package is red but the others are published; check the
release assets (`gh release view supercollider-dev-x86_64 --json assets`) and the logs' "failed on".

## Moving to a new develop commit

```
tools/supercollider-bump.py [--sc REF] [--sc3-plugins REF] --commit
git pull --rebase && git push
gh workflow run supercollider-dev.yml
```

REF: a branch, tag or commit (default develop's and main's heads). It moves the overlay's
supercollider (`_commit`, pkgver, pkgrel 1, the submodule pins from the gitlinks: nova-simd,
nova-tt, hidapi, utf8proc), sc3-plugins (its commit, or pkgrel + 1 at the same commit) and every
other plugin recipe (`_scver`, `_novasimd`/`_novatt`, pkgrel + 1), downloads and hashes the
changed sources, and makes one commit ("supercollider-dev: ..."). Versions only go up (an older
commit fails). `tools/supercollider-bump.py --check` (no network; also the overlay run's first
step) says whether every plugin recipe names supercollider's pkgver. A new recipe that builds
against the plugin API goes into its `PLUGINS` list, with `_scver` and the exact dependency.
norns needs no rebuild for a supercollider move (it doesn't link it).

A new develop commit may need source changes in the plugins (removed members and headers):
that's a failed plugin build in the same run.

## norns from ease-sc-dev (norns-release channel sc-dev)

norns-ease's CI dispatches `norns-release` with `{"ref": "<sha>", "channel": "sc-dev"}` for pushes
to `ease-sc-dev` that pass its tests (a push changing only linux/community/ dispatches nothing
there; pushes to main dispatch as before, without a channel). norns-release.yml's job `sc-dev`
(title `norns-release <sha> sc-dev`): the commit must be on ease-sc-dev (GitHub's compare of the
commit and the branch: ahead or identical; else red), `overlays/supercollider-dev/norns` is moved
to it with tools/recipe-move.py (`--recipes overlays/supercollider-dev`, the handler "norns"),
committed and pushed to main ("supercollider-dev: norns <version>: ..."), built and published by
supercollider-dev.yml and checked in both overlay releases. An older commit than the recipe's:
green, nothing built. A rebased ease-sc-dev (diverged from the recipe's commit) is moved to when
its version is higher. The main norns recipe, the bundles and the main releases are never
touched; track.yml doesn't follow ease-sc-dev. An unknown channel is red.

**Which norns a machine gets:** pacman takes a package from the first repository that has its
name, not the newest version. With `[supercollider-dev]` above `[arch-builds]`, `pacman -S norns`
and a fresh install take the overlay's norns whatever main's version is. An installed norns is
upgraded by `pacman -Syu` only when the overlay's version is newer than the installed one; the
versions carry the commits' times, so after a newer push to main than to ease-sc-dev, `-Syu` on a
machine that had main's norns says "local (...) is newer than supercollider-dev" and keeps it
(`-Syuu` takes the overlay's). ease-sc-dev is kept on top of main (rebased), so each of its pushes
is newer than main's; the overlay's norns started at main's d8aa797d (same version as main's).

## Enabling the overlay

The key is arch-builds' (`keys/arch-builds.asc`; a machine with `[arch-builds]` has it). In
`/etc/pacman.conf`, above `[arch-builds]` (which is above `[core]`/`[extra]`):

```
[supercollider-dev]
Server = https://github.com/hjanetzek/arch-builds/releases/download/supercollider-dev-$arch
```

then `pacman -Syu`: supercollider and sc3-plugins from the overlay replace Arch's (newer
versions), the plugins too (higher pkgrel); norns as above (`pacman -Syuu` to take the overlay's
when the installed one is newer). **Disabling:** remove the section, then `pacman -Syuu`
(downgrades supercollider and sc3-plugins to Arch's, the plugins to the main repository's, norns
to main's when the overlay's was newer).

## Back to 3.14: machines that had the develop builds

Machines that upgraded from `[arch-builds]` between 2027-01-02 04:26 and the revert have
supercollider 3.14.99.dev.r20261227151439.g9311a66-1, sc3-plugins 3.14.1.r20261222230924.gd79bd21-1
and the plugins built against them (supercollider-ptr-plugins 20221227-2,
supercollider-portedplugins 0.4.2-3, mi-ugens 0.0.9-2). The main repository no longer has
supercollider and sc3-plugins (`sets/removed`: tools/ci-publish.sh took them out of arch-builds.db),
so Arch's 3.14.1 are the candidates, with lower versions. A plain `pacman -Syu` doesn't get
there: it keeps the newer local ones ("local (...) is newer than extra") and the new plugin
packages need `supercollider<3.14.99` (a dependency error). Either:

- back to 3.14: `pacman -Syuu` (downgrades supercollider and sc3-plugins to Arch's, upgrades the
  plugins to the 3.14 builds), or
- stay on develop: enable the overlay (above), then `pacman -Syu`.

## What else changes with 3.15 (norns)

- norns-community-scripts/-mods check() (tools/norns-community-recipes.py, identical to
  nura-builds' scripts/norns-community-recipes.py): 3.15's compiler prints `Error:` boxes that
  still compile, followed by "WARNING: From version 3.16.0 onwards the preceding error will be a
  compilation failure" (duplicate identifiers: splnkr, Eastwind): counted and reported as a
  warning, not a failure. An unclosed comment reads "Unclosed string." on 3.15 ("Open ended" on
  3.14): both fail the check. (The bundles are built against the main repository's 3.14 only.)
- norns itself, Engine_SonicPi's v3 FX, stale v2 SynthDefs with LocalOut (a scsynth crash) and
  phonotype's `.asInt` (DeprecatedError): see the assessment; ease-sc-dev is where norns-ease
  handles them.
