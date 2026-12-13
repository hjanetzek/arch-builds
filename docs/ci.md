# CI: what builds when

| Workflow | Started by | Does |
|---|---|---|
| `build.yml` | pushes to main touching `pkgs/`, `sets/`; `track.yml`; the dispatch workflows; by hand | plan (or a given list), build on x86_64 and aarch64, publish to the releases `x86_64`/`aarch64`, then (pushes, `test: true`) the snapshot test |
| `test-snapshots.yml` | `build.yml`, the zynthian dispatch workflows, by hand | the factory snapshot test against the published repository |
| `track.yml` | every 3 hours, by hand | moves the recipes of the forks' branches to their tips (`tools/track-branches.sh`), starts `build.yml` |
| `zynthian-release.yml` | zynthian-ui's CI (repository_dispatch), by hand | zynthian-ui from an exact commit of main; then the release manifest (below) |
| `zynthian-testing.yml` | zynthian-ui's CI, by hand | zynthian-ui-testing from an exact commit of testing |
| `anton-ctrl-release.yml` | anton-ctrl's CI, by hand | anton-ctrl from an exact commit of main |
| `anton-ctrl-testing.yml` | anton-ctrl's CI, by hand | anton-ctrl from an exact commit (testing) into the repository anton-ctrl-testing |
| `mdt-release.yml` | mdt's CI, by hand | microdexed-touch from an exact commit of mdt main, when mdt's packaging has a newer version |
| `mdt-testing.yml` | mdt's CI, by hand | microdexed-touch from an exact commit (testing-* branches) into the repository mdt-testing |
| `kernel-fork.yml` | the kernel fork's CI (hjanetzek/linux, nura-ci strand), by hand | a fork branch's series into its kernel PKGBUILD, built (aarch64) and published |

## Builds dispatched by the sources' CI

As nura-builds does (its workflows of the same names): the source repository's CI, after its own
tests pass on a push, sends the commit it tested, and watches the run here; its job turns red when
the run does.

### What a sender sends

```
POST https://api.github.com/repos/hjanetzek/arch-builds/dispatches
{"event_type": "<type>", "client_payload": {"ref": "<full 40-hex commit SHA>", "arches": "all"}}
```

Answer: 204. `arches` is accepted and ignored (always x86_64 and aarch64), except by mdt-testing
(`x86_64`, `aarch64`, both space separated, or `all`). `ref` must be a full
SHA (a branch name is refused: the run would build whatever the branch is when it starts).

| event_type | workflow file | run-name | package, repository |
|---|---|---|---|
| `zynthian-ui-release` | `zynthian-release.yml` | `zynthian-ui-release <SHA>` | zynthian-ui → releases `x86_64`, `aarch64` |
| `zynthian-ui-testing` | `zynthian-testing.yml` | `zynthian-ui-testing <SHA>` | zynthian-ui-testing → releases `x86_64`, `aarch64` |
| `anton-ctrl-release` | `anton-ctrl-release.yml` | `anton-ctrl-release <SHA>` | anton-ctrl → releases `x86_64`, `aarch64` |
| `anton-ctrl-testing` | `anton-ctrl-testing.yml` | `anton-ctrl-testing <SHA>` | anton-ctrl → releases `anton-ctrl-testing-x86_64`, `-aarch64` |
| `mdt-release` | `mdt-release.yml` | `mdt-release <SHA>` | microdexed-touch → releases `x86_64`, `aarch64` |
| `mdt-testing` | `mdt-testing.yml` | `mdt-testing <SHA>` | microdexed-touch → releases `mdt-testing-x86_64`, `-aarch64` |

The run-names are the same as nura-builds'. A sender finds its run by it:

```
gh run list -R hjanetzek/arch-builds --workflow <file> --event repository_dispatch \
  --created ">=<time of the dispatch>" --json databaseId,displayTitle   # displayTitle contains the SHA
gh run watch -R hjanetzek/arch-builds <id> --exit-status
```

By hand: `gh workflow run <file> -f ref=<SHA>` (event workflow_dispatch, same run-name).

**The token** (secret `ZYNTHIAN_ARCH_DISPATCH_TOKEN` in zynthian-ui and anton-ctrl,
`ARCH_DISPATCH_TOKEN` in mdt): a
fine-grained personal access token with access to `hjanetzek/arch-builds` only, permissions
**Contents: read and write** (the dispatches endpoint needs it) and **Actions: read** (finding and
watching the run). It doesn't need more: the workflows here push and publish with their own
`GITHUB_TOKEN`.

### What a run does

1. **The recipe at the commit.** Release workflows commit it to main (bot commit
   "zynthian-ui 2610_git20261205215128-1: hjanetzek/zynthian-ui commit cf2572b64c26",
   "anton-ctrl 0.1.0.r20261206133754-1: ..."): `tools/track-branches.sh --only <recipe> --ref
   <SHA> --commit` (zynthian-ui, zynthian-ui-testing; zynthian-ui-testing's recipe is the one
   `tools/zynthian-ui-testing.sh` generates from zynthian-ui's), `tools/anton-ctrl-recipe.sh
   --if-newer --commit` (anton-ctrl, from anton-ctrl's own `packaging/arch/PKGBUILD` at the
   commit), `tools/mdt-recipe.sh --if-newer --commit` (microdexed-touch, see below). Pushed with `tools/ci-push.sh` (fetch, reset to origin/main, update, commit, push;
   again from the fresh main when the push fails). anton-ctrl-testing doesn't commit its recipe
   (main's recipe is the release's), nor does mdt-testing: written in the jobs' checkouts.
2. **Versions** carry the commit's (committer) time, so that each commit has its own, ordered
   version: zynthian-ui(-testing) `2610_git<YYYYMMDDhhmmss>-1`, anton-ctrl
   `<its pkgver>.r<YYYYMMDDhhmmss>-1`. microdexed-touch is the exception (nura-builds' policy, the
   user 2026-12-04): its release version is mdt's packaging's pkgver/pkgrel
   (`2.0.13_git20261127-121`), so most mdt commits build nothing; testing builds
   `<pkgver without _git>_git<YYYYMMDDhhmmss>-1`. **A commit whose version isn't newer than the recipe's
   (vercmp) is not built, and the run is green** ("the recipe is past it"): repeated and
   out-of-order dispatches are no-ops. A commit the recipe is already at (e.g. track.yml was
   first) isn't built again when both releases have it; the test still runs.
3. **The build.** Release workflows start `build.yml` for the one package (`gh workflow run`: a
   push with the `GITHUB_TOKEN` starts no workflow) with publish, find its run by its title
   (`build: <dir> (<event-type> <SHA>)`, `tools/ci-run-workflow.sh`) and wait for it; started again
   if it was cancelled while pending (GitHub keeps one pending run per concurrency group). Testing
   workflows build in their own jobs, so that a newer dispatch can cancel them.
4. **Published?** `tools/ci-check-release.sh`: each release must have the package at the run's
   version (or a newer one). A green build isn't enough: a build of several packages is green
   with failed ones.
5. **The snapshot test** (zynthian only): `test-snapshots.yml` with ui zynthian-ui or
   zynthian-ui-testing, title `test-snapshots: <ui> (<event-type> <SHA>)`, waited for. Such runs
   have their own concurrency group: other test runs don't cancel them.

**Red** when the build fails (either architecture), a release lacks the version afterwards, or
the snapshot test fails. **Cancelled**: a testing run replaced by a newer dispatch (zynthian-ui's
CI doesn't count that as a failure).

### Concurrency

- Release workflows: one group per workflow (`zynthian-release`, `anton-ctrl-release`,
  `mdt-release`), never
  cancelled; dispatches queue. GitHub keeps one pending run per group: a third dispatch while one
  runs and one waits replaces the waiting one (cancelled); the newer commit contains it.
- Testing workflows: no workflow-level group (it would cancel a publish too). Their build jobs
  (`zynthian-testing-build-<arch>`, `anton-ctrl-testing-build-<arch>`, `mdt-testing-build-<arch>`) and zynthian-testing's test
  job are cancelled by a newer run's; the publish jobs share `publish-<arch>` with build.yml
  (`publish-anton-ctrl-testing-<arch>`, `publish-mdt-testing-<arch>`) and are never cancelled. A publish whose version is older
  than what the release has by then (a newer dispatch was faster) is skipped.
- `build.yml`: one run at a time (`build`); its publish per architecture (`publish-<arch>`).

### track.yml, the fallback

track.yml still polls every branch (zynthian-ui main and testing too). For zynthian-ui and
zynthian-ui-testing (marked `dispatch` in `tools/track-branches.sh`) it leaves a tip younger than
three hours (`TRACK_GRACE`) to the dispatch, and skips a tip whose version isn't newer than the
recipe's, so it doesn't build what a dispatch built. When zynthian-ui's CI doesn't dispatch (its
tests failed, the token expired), the poll builds the branch after three to six hours, as before.

## Release manifests (zynthian-release.yml)

After a zynthian-ui release (built, published, snapshot test passed), `zynthian-release.yml` writes
what it was built from: `tools/release-manifest.py generate` (a copy of nura-builds'
`scripts/release-manifest.py`; format: nura-builds' `docs/release-manifest.md`). It covers every
recipe in `pkgs/` at main's commit with packages in the releases (source repository, commit,
tag/branch, owned or not) and the packages with their Arch versions from `arch-builds.db` of
`x86_64` and `aarch64`. The manifest goes to the release `ease-manifests` as
`arch-YYYY-MM-DD[-N].json`, with `latest.json` as a copy of the newest. A run that builds nothing
("the recipe is past it") writes none.

**No tags from arch-builds.** nura-builds' release run gets the same dispatch (the same
zynthian-ui commit) and tags the owned source repositories `ease-YYYY-MM-DD[-N]`. Tagging here too
would give a second name for the same release. The two manifests of a release share
`trigger.commit` (the zynthian-ui commit). The other components can differ: track.yml follows the
forks' branches here, while nura-builds pins them on its own. Comparing the components' commits
shows where. A common name for both comes with the release trigger in zynthian-ease (nura-builds'
docs/release-channels.md, a design).

## Kernel updates from the kernel fork (kernel-fork.yml)

The fork's CI (`kernel.yml`, job arch-builds) sends, after it published a device branch's series:

```
POST https://api.github.com/repos/hjanetzek/arch-builds/dispatches
{"event_type": "kernel-fork", "client_payload": {"branch": "linux-xiaomi-hermes-7.3.6",
 "sha": "<40 hex>", "series": "https://github.com/hjanetzek/linux/releases/download/series/<branch>/<branch>-<sha12>.tar.gz",
 "recipe": "pkgs/devices/linux-xiaomi-hermes", "nura_branch": "main", "pkgver": "7.3.6"}}
```

Token: the fork's secret `ARCH_DISPATCH_TOKEN` (arch-builds: Contents read/write, Actions read).
Run title `kernel-fork <branch> <sha>`; the fork's job takes its result. The series must come from
the fork's releases and its series.env must say `SHA=<sha>`. The run writes the series into the
recipe (`tools/kernel-fork-recipe.sh` → `tools/kernel-fork-pkgbuild.py --bump`: pkgrel 1 for a new
pkgver, +1 for a new commit), commits `<pkgbase> <ver>: fork <branch> <sha12> (kernel-fork)` to
main, runs build.yml for it (aarch64, publish) and checks the release `aarch64`. Green without a
build: the recipe at the SHA and published, or at a descendant of the SHA (a late dispatch).
Red: a bad payload, a series that isn't the SHA's, a failed build, the version not published.

Two recipe modes (`tools/kernel-fork-pkgbuild.py`): **patch mode** (linux-xiaomi-hermes) writes the
series as numbered patch files into the recipe; **series mode** (a `_fork_series=` line:
linux-rpi4-rt, linux-odroid-n2-rt) pins the series tarball itself in `source=()` (the asset is
byte-reproducible and never replaced) and the PKGBUILD's prepare() applies its `patches/`; the
update moves `_fork_commit`, `_fork_series` and the tarball's sha512.

| fork branch | recipe (`ARCH_RECIPE=`) | device doc |
|---|---|---|
| `linux-xiaomi-hermes-<ver>` | `pkgs/devices/linux-xiaomi-hermes` | [devices/xiaomi-hermes.md](devices/xiaomi-hermes.md) |
| `linux-raspberrypi-rpi4-<ver>` | `pkgs/devices/linux-rpi4-rt` | [devices/rpi4.md](devices/rpi4.md) |
| `linux-hardkernel-odroid-n2-<ver>` | `pkgs/devices/linux-odroid-n2-rt` | [devices/odroid-n2.md](devices/odroid-n2.md) |

Without `recipe` in the payload, the recipe is the one whose `_fork_branch` is the branch's
device (the branch without its version).

## The repository anton-ctrl-testing

Testing builds of anton-ctrl, in a pacman repository of their own (the main repository's
anton-ctrl stays the release's): releases `anton-ctrl-testing-x86_64` and
`anton-ctrl-testing-aarch64` (prereleases, created on the first publish), database
`anton-ctrl-testing.db`, only the testing packages, signed with the same key as arch-builds
(`keys/arch-builds.asc`). Its dependencies come from arch-builds and Arch. On a device that
already has `[arch-builds]`, add above it:

```
[anton-ctrl-testing]
Server = https://github.com/hjanetzek/arch-builds/releases/download/anton-ctrl-testing-$arch
```

then `pacman -Sy anton-ctrl`. pacman takes a package from the first repository that has it
(not the newest version), so with the testing repository first, anton-ctrl comes from there;
remove the section and `pacman -Syuu` to go back to the release's.

Testing and release builds of the same commit have the same version.

## MicroDexed-touch (mdt-release.yml, mdt-testing.yml)

`pkgs/engines/microdexed-touch` comes from github.com/hjanetzek/mdt: mdt main plus its submodules
teensy-audio and arduino_midi_library as GitHub archives at the commits mdt records
(docs/engines.md; circle-stdlib isn't fetched: since 848ac000 the Linux build doesn't use Circle).
`tools/mdt-recipe.sh SHA` moves it to a commit: the submodule commits (GitHub's API), the
checksums, and the rest from mdt's PKGBUILD (below).

- **Release** (`mdt-release <SHA>`, from mdt's CI on pushes to main): built only when mdt's
  packaging has a newer pkgver/pkgrel than the recipe (vercmp), as nura-builds' mdt-release;
  otherwise green with "nothing to do". The recipe is committed to main
  (`microdexed-touch <ver>: hjanetzek/mdt commit <sha12>`), then build.yml publishes it.
- **Testing** (`mdt-testing <SHA>`, from mdt's CI on pushes to testing-* branches; `arches` in the
  payload): version `<pkgver without _git>_git<commit time>-1`, into the repository mdt-testing
  (releases `mdt-testing-x86_64`, `mdt-testing-aarch64`, database `mdt-testing.db`, prereleases
  made on the first publish; as anton-ctrl-testing above):

  ```
  [mdt-testing]
  Server = https://github.com/hjanetzek/arch-builds/releases/download/mdt-testing-$arch
  ```
- **Where the recipe comes from.** mdt's `port/packaging/arch/PKGBUILD` at the commit (made from
  ours; mdt 279400289e2f on): mdt-recipe.sh generates the recipe from it as anton-ctrl-recipe.sh
  does: its pkgver/pkgrel, pkgdesc, url, arch, license, depends, makedepends, optdepends,
  options, install file, prepare(), build(), package(); ours: `_mdt`/`_teensy`/`_amidi`,
  `source=` (the three archives), checksums. mdt's prepare() may use only those three (it fails
  otherwise: a commit before 848ac000, whose prepare() wants Circle, or a new submodule); commits
  without that file (before 279400289e2f) are refused. Until r121 the recipe was adapted by hand
  from mdt's Alpine APKBUILD (`_mdt_alpine`, `--adapted`: gone).
- **mdt's side**: the token `ARCH_DISPATCH_TOKEN` (arch-builds: Contents read/write, Actions
  read; set), dispatches after its tests pass (`mdt-release` on main, `mdt-testing` on testing-*
  with the full SHA), watching the run by its title; a bumped pkgver/pkgrel in its packaging when
  a release package is wanted.
