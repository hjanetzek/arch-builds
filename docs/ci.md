# CI: what builds when

| Workflow | Started by | Does |
|---|---|---|
| `build.yml` | pushes to main touching `pkgs/`, `sets/`; `track.yml`; the dispatch workflows; by hand | plan (or a given list), build on x86_64 and aarch64, publish to the releases `x86_64`/`aarch64`, then (pushes, `test: true`) the snapshot test |
| `test-snapshots.yml` | `build.yml`, the zynthian dispatch workflows, `ui-ref-test.yml` (reusable), by hand | the factory snapshot test against the published repository, with runtime checks |
| `test-scenarios.yml` | `zynthian-testing.yml` after each published zynthian-ui-testing (not waited for), by hand | zynthian-ui's scenario tests (tests/scenarios) against the published zynthian-ui-testing; non-blocking |
| `track.yml` | every 3 hours, by hand | moves the recipes of the forks' branches to their tips (`tools/track-branches.sh`), starts `build.yml` |
| `zynthian-release.yml` | zynthian-ui's CI (repository_dispatch), by hand | zynthian-ui from an exact commit of main (built and published; not a release), uniwidgets at master's head with it |
| `ease-release.yml` | zynthian-ease's release (repository_dispatch `ease-release`), by hand | a zynthian-ease release or dry run: the requested commits built, the manifest, the report back (below) |
| `zynthian-testing.yml` | zynthian-ui's CI, by hand | zynthian-ui-testing from an exact commit of testing, uniwidgets at master's head and zyncoder-testing at zyncoder testing's head with it |
| `anton-ctrl-release.yml` | anton-ctrl's CI, by hand | anton-ctrl from an exact commit of main |
| `anton-ctrl-testing.yml` | anton-ctrl's CI, by hand | anton-ctrl from an exact commit (testing) into the repository anton-ctrl-testing |
| `ui-ref-test.yml` | by hand (qt6-port) | zynthian-ui (Tk UI) from any ref of hjanetzek/zynthian-ui built and run through the snapshot test with runtime checks; never published (artifacts only) |
| `drivenbymoss-release.yml` | drivenbymoss-rust's CI, by hand | drivenbymoss from an exact commit of drivenbymoss-rust main (track.yml: the fallback) |
| `norns-release.yml` | norns-ease's CI, by hand | norns from an exact commit of norns-ease main (track.yml: the fallback); with `"channel": "sc-dev"` from ease-sc-dev into the overlay supercollider-dev |
| `supercollider-dev.yml` | `norns-release.yml` (channel sc-dev), by hand (after `tools/supercollider-bump.py`) | the overlay repository supercollider-dev (SuperCollider develop, its plugins, norns from ease-sc-dev; `overlays/supercollider-dev/`) built with both repositories and published only to the releases `supercollider-dev-x86_64`/`-aarch64` ([supercollider.md](supercollider.md)) |
| `ease-mpe-release.yml` | ease-mpe's CI, by hand | ease-mpe from an exact commit of ease-mpe main (track.yml: the fallback) |
| `oscairn-release.yml` | oscairn's fork workflow (`arch-package.yml`, tags `arch-package-*`), by hand | oscairn from an exact commit of hjanetzek/oscairn dev (on request only: track.yml doesn't follow dev) |
| `oscairn-test.yml` | oscairn's fork CI (repository_dispatch `oscairn-test`), by hand | oscairn's ctest suite at an exact commit in Arch containers (`tools/oscairn-test.sh`: one build, 4 test shards); publishes nothing, the logs are artifacts |
| `mdt-release.yml` | mdt's CI, by hand | microdexed-touch from an exact commit of mdt main, when mdt's packaging has a newer version |
| `mdt-testing.yml` | mdt's CI, by hand | microdexed-touch from an exact commit (testing-* branches) into the repository mdt-testing |
| `zynthian-image.yml` | Sundays, after a successful `zynthian-release.yml` (when zynthian-ui or uniwidgets changed), by hand | the public QEMU image (`tools/image-qemu.sh`, no VM), a KVM boot test, published to the release `zynthian-latest` ([qemu-image.md](qemu-image.md)) |
| `duet-usb-image.yml` | by hand | the Lenovo Duet's USB stick image (`tools/image-chromebook.sh google-kukui`, arm64 runner), published to the release `duet-usb-latest` ([devices/google-kukui.md](devices/google-kukui.md)) |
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
| `zynthian-ui-testing` | `zynthian-testing.yml` | `zynthian-ui-testing <SHA>` | zynthian-ui-testing (with uniwidgets, zyncoder-testing) → releases `x86_64`, `aarch64` |
| `anton-ctrl-release` | `anton-ctrl-release.yml` | `anton-ctrl-release <SHA>` | anton-ctrl → releases `x86_64`, `aarch64` |
| `anton-ctrl-testing` | `anton-ctrl-testing.yml` | `anton-ctrl-testing <SHA>` | anton-ctrl → releases `anton-ctrl-testing-x86_64`, `-aarch64` |
| `drivenbymoss-release` | `drivenbymoss-release.yml` | `drivenbymoss-release <SHA>` | drivenbymoss → releases `x86_64`, `aarch64` |
| `norns-release` | `norns-release.yml` | `norns-release <SHA>` | norns → releases `x86_64`, `aarch64` |
| `norns-release` with `"channel": "sc-dev"` | `norns-release.yml` (job sc-dev) | `norns-release <SHA> sc-dev` | norns from ease-sc-dev → releases `supercollider-dev-x86_64`, `-aarch64` (through `supercollider-dev.yml`) |
| `ease-mpe-release` | `ease-mpe-release.yml` | `ease-mpe-release <SHA>` | ease-mpe → releases `x86_64`, `aarch64` |
| `oscairn-release` | `oscairn-release.yml` | `oscairn-release <SHA>` | oscairn → releases `x86_64`, `aarch64` |
| `oscairn-test` | `oscairn-test.yml` | `oscairn-test <SHA>` | none: oscairn's tests (x86_64), green or red; `client_payload` also `repo`, `exclude`, `only` |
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
`ARCH_DISPATCH_TOKEN` in mdt, drivenbymoss-rust, norns-ease, ease-mpe and hjanetzek/oscairn): a
fine-grained personal access token with access to `hjanetzek/arch-builds` only, permissions
**Contents: read and write** (the dispatches endpoint needs it) and **Actions: read** (finding and
watching the run). It doesn't need more: the workflows here push and publish with their own
`GITHUB_TOKEN`.

### What a run does

1. **The recipe at the commit.** Release workflows commit it to main (bot commit
   "zynthian-ui 2610_git20261205215128-1: hjanetzek/zynthian-ui commit cf2572b64c26",
   "anton-ctrl 0.1.0.r20261206133754-1: ..."): `tools/track-branches.sh --only <recipe> --ref
   <SHA> --commit` (zynthian-ui, zynthian-ui-testing, drivenbymoss; zynthian-ui-testing's recipe is the one
   `tools/zynthian-ui-testing.sh` generates from zynthian-ui's), `tools/anton-ctrl-recipe.sh
   --if-newer --commit` (anton-ctrl, from anton-ctrl's own `packaging/arch/PKGBUILD` at the
   commit), `tools/mdt-recipe.sh --if-newer --commit` (microdexed-touch, see below). Pushed with `tools/ci-push.sh` (fetch, reset to origin/main, update, commit, push;
   again from the fresh main when the push fails). anton-ctrl-testing doesn't commit its recipe
   (main's recipe is the release's), nor does mdt-testing: written in the jobs' checkouts.
2. **Versions** carry the commit's (committer) time, so that each commit has its own, ordered
   version: zynthian-ui(-testing) `2610_git<YYYYMMDDhhmmss>-1`, anton-ctrl
   `<its pkgver>.r<YYYYMMDDhhmmss>-1`, drivenbymoss `26.1.0_p<YYYYMMDDhhmmss>-1` (a second commit
   with the same time: pkgrel + 1; with `--ref`, track-branches.sh skips a commit older than the
   recipe's). microdexed-touch is the exception (nura-builds' policy, the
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

- Release workflows: one group per workflow (`zynthian-release`, `ease-release`,
  `anton-ctrl-release`, `drivenbymoss-release`, `norns-release` (channel sc-dev: `norns-release-sc-dev`),
  `ease-mpe-release`, `oscairn-release`, `mdt-release`), never
  cancelled; dispatches queue. GitHub keeps one pending run per group: a third dispatch while one
  runs and one waits replaces the waiting one (cancelled); the newer commit contains it.
- Testing workflows: no workflow-level group (it would cancel a publish too). Their build jobs
  (`zynthian-testing-build-<arch>`, `anton-ctrl-testing-build-<arch>`, `mdt-testing-build-<arch>`) and zynthian-testing's test
  job are cancelled by a newer run's; the publish jobs share `publish-<arch>` with build.yml
  (`publish-anton-ctrl-testing-<arch>`, `publish-mdt-testing-<arch>`) and are never cancelled. A publish whose version is older
  than what the release has by then (a newer dispatch was faster) is skipped.
- `build.yml`: one run at a time (`build`); its publish per architecture (`publish-<arch>`).
- `supercollider-dev.yml`: one run at a time (`supercollider-dev`); its publish per architecture
  (`publish-supercollider-dev-<arch>`); independent of build.yml's groups.

### track.yml, the fallback

track.yml still polls every branch (zynthian-ui main and testing too). For zynthian-ui and
zynthian-ui-testing (marked `dispatch` in `tools/track-branches.sh`) it leaves a tip younger than
three hours (`TRACK_GRACE`) to the dispatch, and skips a tip whose version isn't newer than the
recipe's, so it doesn't build what a dispatch built. When zynthian-ui's CI doesn't dispatch (its
tests failed, the token expired), the poll builds the branch after three to six hours, as before.

The forks' branch `nura` (zyncoder, zynthian-webconf, zynthian-packages, jalv) was renamed `ease` on
2026-12-19 (`BRANCHES` follows it): ease names the audio distribution work on Nura and Arch, not only zynthian.

### uniwidgets: master's head, no tags

uniwidgets (zynthian-ui and its variants depend on it) is a tracked recipe since 2026-12-15
(`tools/track-branches.sh`, branch `master`, flag `time`: `pkgver` `0.2.1_git<commit time>`), as
nura-builds builds it from a checkout of master with every zynthian build: plugin-widgets' pushes
to uniwidgets need no tag. It moves (and is built and published) with every zynthian-ui release
and testing build (`zynthian-release.yml`, `zynthian-testing.yml`: `track-branches.sh --only
uniwidgets` before the build, built with zynthian-ui(-testing) when its recipe's version isn't
published), and by `track.yml` within three hours of a push. uniwidgets' own CI dispatches
nothing (yet). The base `0.2.1` stays until raised by hand with uniwidgets' version.

### zyncoder-testing: zyncoder's testing branch

zyncoder-testing (zyncoder from hjanetzek/zyncoder's branch `testing`, where new zyncore work
lands first; `zyncoder` is `ease`, the release branch, which moves only when the matching
zynthian-ui commits reach main) since 2026-12-21. Its recipe is generated from zyncoder's by
`tools/zyncoder-testing.sh` (as zynthian-ui-testing's: `--check` in build.yml's plan and at the end
of track-branches.sh; run it after changing zyncoder's PKGBUILD): `provides=zyncoder=$pkgver`,
`conflicts=zyncoder`, group `zynthian-testing`. zynthian-ui-testing depends on it instead of
zyncoder (`tools/zynthian-ui-testing.sh`). zynthian-ui's and the others' depends on `zyncoder` are
unversioned, so zyncoder-testing satisfies them. A tracked recipe (`tools/track-branches.sh`, branch
`testing`, flags `time,forced`: `pkgver` `2610_git<commit time>`; a force push to an older commit
raises `pkgrel`). zyncoder has no CI that dispatches: it moves (and is built and published) with
every zynthian-ui-testing build (`zynthian-testing.yml`: `track-branches.sh --only
zyncoder-testing` before the build, as uniwidgets) and by `track.yml` within three hours of a push;
a build of it alone runs the snapshot test with zynthian-ui-testing. By hand: `gh workflow run
track.yml`, or `gh workflow run build.yml -f packages=zyncoder-testing -f publish=true`.

zyncoder-hw and zyncoder-hw-testing (since 2026-12-29): the zynthian kits' builds of zyncore (one
`libzyncore.so` per wiring layout in `/usr/lib/zynthian/hw/<LAYOUT>/`, against ALARM's wiringpi),
aarch64 only, from the same branches as zyncoder (`ease`) and zyncoder-testing (`testing`), tracked
the same way. zyncoder-hw-testing is generated from zyncoder-hw's recipe by the same script
(`tools/zyncoder-testing.sh`: `provides=zyncoder-hw=$pkgver`, `conflicts=zyncoder-hw`, depends on
zyncoder-testing, group `zynthian-testing`) and moves and builds with zynthian-ui-testing too
(`zynthian-testing.yml`; `tools/ci-build.sh` skips it on x86_64).

### ease-mpe: main's head, no tags

ease-mpe (the touchscreen MPE instrument, the native library libeasempe and its QML module;
zynthian-ui's Qt6 port is to depend on it) is a tracked recipe since 2026-12-20
(`tools/track-branches.sh`, branch `main`), as nura-builds builds it from a checkout of main with
every zynthian build. Since 2026-12-27 ease-mpe's CI moves it (`ease-mpe-release.yml`, flags
`dispatch,move`: track.yml leaves a tip younger than three hours to the dispatch and is the
fallback). Both move it with `tools/recipe-move.py` (handler `ease-mpe`, scheme `git-time`):
`pkgver` `<base>_git<commit time>`, the base from the source, `native/meson.build`'s `project()`
version (= `ease_mpe.__version__`; 0.8.0 then), so a new ease-mpe version needs no recipe edit.
Not moved with zynthian-ui releases.

### oscairn: dev, dispatched by tag

oscairn (hjanetzek/oscairn, branch `dev`: the engine, the UI, the CLAP tools and the built-in CLAP
plugins; `pkgs/engines/oscairn`) is a tracked recipe since 2026-12-30. Its sender is oscairn's
fork workflow `arch-package.yml`, run on a pushed tag `arch-package-*`, which dispatches
`oscairn-release` with `{"ref": "<full SHA>", "branch": "dev", "repo": "hjanetzek/oscairn"}`
(`branch` and `repo` optional; anything but `dev` and `hjanetzek/oscairn` is refused). Packages
are built on request only (the user: "create package when we need UI"): track.yml doesn't follow
dev (flags `request,move`: moved only with `--ref`, the dispatch or by hand). The dispatch moves it with `tools/recipe-move.py` (handler `oscairn`, scheme `git-time`):
`pkgver` `<base>_git<commit time>`, the base `CMakeLists.txt`'s `project()` VERSION (0.1.0), and
`_samplepack` (oscairn/samplepack, which CMake's FetchContent would clone at configure time) from
its `OSCAIRN_SAMPLEPACK_COMMIT`. The build fetches every cargo workspace's crates in `prepare()`
and runs offline; the pinned Rust (1.95.0, `rust-toolchain.toml` and CMake's check) is set to
Arch's rust there. The separately released plugins are `pkgs/clap/oscairn-<name>`
(`tools/oscairn-recipes.sh`, release tags), each in `/usr/lib/clap/oscairn-<name>/`; oscairn
itself installs `/usr/lib/clap/oscairn-*.clap` and the basic synth's `/usr/lib/clap/Layouts/`.

oscairn's tests run here too (`oscairn-test.yml`, since 2026-12-30), in place of the fork CI's
Ubuntu jobs: dispatched with `{"ref": "<full SHA>", "repo": "hjanetzek/oscairn"}` (optional
`exclude` and `only`, ctest regexes; `^(devices-fantom|ui-)` and `^modular-cargo$` are always left out: its vectors were recorded with Ubuntu's glibc 2.39, whose libm rounds some math apart from Arch's), title
`oscairn-test <SHA>`, one concurrency group per commit (`oscairn-test-<SHA>`, nothing
cancelled: dev pushes and rebase candidates each wait for their own run; never build.yml's). `tools/oscairn-test.sh build` (an Arch container from build.yml's
x86_64 image, `--shm-size=1g`, as the runner's uid) fetches the source archive, samplepack at its
pin and the LV2 examples oscairn's ci.yml pins (their eg-* bundles built with meson: Arch's lv2 has
none), installs the Rust release CMakeLists.txt pins (the commit's `tools/install-rust.sh`,
rustup, toolchains in the work folder), runs the recipe's `prepare()` (the crates) and builds
offline with GCC, as oscairn's ci.yml (Release, `OSCAIRN_LV2`, `_ENGINE`, `_JACK`,
`_DRIVENBYMOSS`; cargo without full LTO): its float results are compared with reference vectors,
so not Arch's rust or clang. The work folder goes to 4 test jobs as an artifact; each runs one
shard (`tools/ci-ctest-shard.sh` with `tools/ci-costs/release.txt`, one test at a time), the HTTPS
tests with a throwaway authority (`trust anchor`, `OSCAIRN_TEST_CA`; a font and unzip installed for
the widget and archive tests), and uploads ctest's output (`oscairn-test-logs-<shard>`). The timing
tests (`control-rust-timing`, `audio-rust-workers`: deadlines against the wall clock) run alone
in a job of their own (`timing`, -j1) whose result the summary reports but which doesn't fail the
run: a shared runner can miss a deadline. The step summary has each shard's counts.

### clapjack: main's head

clapjack (jalv with CLAP plugins, hjanetzek/clapjack; zynthian's CLAP engine offers CLAP plugins
when `clapjack` is on PATH) is a tracked recipe since 2026-12-23 (`tools/track-branches.sh`, branch
`main`, flag `time`: `pkgver` `0.1.0_git<commit time>`). Only track.yml moves it, within three
hours of a push. The base `0.1.0` is clapjack's own version (`rust/Cargo.toml`), not jalv's: raise
it by hand. nura-builds has it as a pinned recipe (`aports/clapjack`, moved by `recipe-move.py`).
The package installs only `/usr/bin/clapjack` and its licences; its CLAP host is a Rust static
library built offline (cargo, the vendored crates in `third_party/oscairn`).

### zynthian-ui-tomita: strand/port, force-pushed

zynthian-ui-tomita (the Tk UI) is built from hjanetzek/zynthian-ui's branch `strand/port` (upstream
tomita with our proposals: the strands devtools, upstream and port; [desktop.md](desktop.md)) since
2026-12-17, a tracked recipe (`tools/track-branches.sh`, flags `time,forced`: `pkgver`
`0_git<commit time>`, before that `0_git20261213` with a patch series). Only track.yml moves it
(no dispatch), within three hours of a push. The branch is force-pushed when its strands are
placed (rebased); the rewritten commits get the current committer time, so the version still goes
up. `forced`: should a head ever have an older committer time than the recipe's (a reset to an
older commit), it's still moved to, `pkgver` stays and `pkgrel` goes up (the log: "a force push:
pkgrel up"); without `forced` such a head is skipped. A force-pushed head isn't a descendant of
the recipe's commit, so the documentation-only check (below; zynthian-ui's patterns) doesn't skip
it.

### Documentation-only commits

A branch head whose commits since the recipe's `_commit` change only documentation isn't moved to
(since 2026-12-16): the package would be the same, a rebuild only costs time (uniwidgets f84d9c0,
README screenshots removed, was a full build). `tools/docs-only.sh REPO OLD NEW` lists the files of
GitHub's compare (renames with their old path) and matches them against the repository's patterns
in `tools/docs-only.conf`; `track-branches.sh` logs `<recipe>: ... changes only documentation
since the recipe's <commit> (...): skipped, not rebuilt`. The commits ride along with the next
change that isn't documentation (the version then follows that commit's time). Only for branch
heads (track.yml, the receivers' uniwidgets move): a commit asked for with `--ref` (dispatches,
ease-release) is always moved to. Configured, because their packages neither install nor build
from those files: uniwidgets (`README*.md` anywhere, `docs/**`, `.claude/**`, top-level `*.md`;
not `LICENSE`: installed), ease-mpe (`README*.md`, `doc/**`, `.claude/**`, top-level `*.md`),
zynthian-ui, zynthian-ui-testing and zynthian-ui-tomita (top-level `*.md`, `docs/**`,
`.claude/**`: READMEs below the top level can be installed), zyncoder and jalv (the default list,
`LICENSE` included: they install neither). Not zynthian-webconf and zynthian-packages (they install
their whole tree, README and docs included) nor drivenbymoss (moved by its dispatch; its tree
vendors libraries with their READMEs, not checked file by file). nura-builds has the same script
(`scripts/docs-only.sh`) with its own configuration for its `--src` checkouts.

## Renamed packages

A recipe that renames its packages (`git mv` of the directory, new `pkgbase`/`pkgname`) gives
each new package `replaces=`, `conflicts=` and `provides=` its old name (`provides` with the
version, `old=$pkgver-$pkgrel`), and continues the old `pkgrel` (the version doesn't go down).
`pacman -Syu` then offers the new package on installed systems ("Replace old with new?"), and
dependencies on the old name stay satisfied. When the new packages are published,
`tools/ci-publish.sh` removes the old names from the database (`repo-remove`), and their files from
the release with the next publication (see below): the names a new package `replaces=` that no recipe builds any more
(`tools/ci-plan.py --unbuilt`). A name that a recipe still builds stays (a `-testing` package
that replaces the release's). `ci-plan.py --update-manifest` drops manifest entries whose
pkgbase has neither a recipe nor a package in the database. Example: `amyboard-usbif` ->
`amyx-usbif` (with `amyboard-dsp-lv2` -> `amyx-dsp-lv2`), 2026-12-20; nura-builds does the
same with Alpine's `provides`/`replaces` and its `sets/dropped.sh`.

**Removed recipes** (no successor package): their names go into `sets/removed`; each publication
to the main repository takes the listed names that no recipe in `pkgs/` builds out of the
database the same way (names it doesn't have are skipped, so they can stay listed). Example:
`supercollider` and `sc3-plugins`, 2027-01-02 (Arch's 3.14 again; the develop builds are the
overlay supercollider-dev's, docs/supercollider.md). Installed systems keep such a package (pacman
doesn't remove it); a downgrade to another repository's older version needs `pacman -Syuu`.

Publication order (`tools/ci-publish.sh`): the new package files (+ `.sig`) are uploaded first,
then the database, then the package files the database has no longer listed for at least an
hour (`KEEP_SUPERSEDED`, 3600 s) are deleted. When a file left the database is in the release's
asset `arch-builds.superseded` (`<unix time> <file>` per line, for `--repo NAME`:
`NAME.superseded`), which every publication updates. What a publication replaces (an older
version, a dropped name) thus stays at least an hour, across any number of quick publications: a
client that synced an earlier database (`pacman -Sy`, then `-S` minutes later; a snapshot test, a
VM check) still finds its files (until 2026-12-23 they stayed only until the next publication,
and two publications minutes apart deleted a file test-snapshots 51259201535 still wanted). The
files go with the first publication after that hour; the snapshot test's `pacman -S` also retries
once after `pacman -Syu` when a download fails.

## zynthian-ease releases (ease-release.yml)

Releases are cut in hjanetzek/zynthian-ease (`releases/release.yml`; how, the secrets, the merged
release file: its `releases/README.md`). Its workflow resolves every component to a commit and
dispatches `ease-release` to nura-builds and here with `{release, key, dry_run, spec, report_to,
components: {name: {repo, ref, commit}}, builder: {name, arches, images}}`. `ease-release.yml`:

1. **Moves the recipes**: the tracked ones (`tools/track-branches.sh`'s `BRANCHES`: zynthian-ui, zyncoder,
   zynthian-webconf, zynthian-packages, zynthian-jalv, uniwidgets) to the requested commits with
   `track-branches.sh --ref`, one commit each. A real release pushes them to `main`
   (`tools/ci-push.sh`). A dry run pushes them to the temporary branch `ease-dry-run/<key>`,
   which the run deletes at the end. A requested commit whose version isn't newer than the
   recipe's (for zynthian-ui: an older commit) isn't moved: versions only go up. In the same
   step, the **recipe-pinned** components (fm1player-lv2, edrumsynth-lv2, mdt-va-lv2,
   anton-ctrl) are moved by `tools/recipe-move.py` (a copy of nura-builds'
   `scripts/recipe-move.py`, keep the two alike; schemes and handlers: nura-builds'
   `docs/release-manifest.md`, "Recipe moves"): `_commit`, `pkgver` in the recipe's scheme
   (the mdt-lv2 plugins with the version of their
   `CMakeLists.txt`, fm1player-lv2 with its firmware archives from `firmware-sources.txt`,
   anton-ctrl by `tools/anton-ctrl-recipe.sh`), `pkgrel` 1 for a new `pkgver`, else + 1, and the
   checksums of the new archives. One commit each,
   `<pkg> <version>: <repo> commit <sha> (ease-release <key>)`. A commit older than the recipe's
   fails the run: versions only go up (no rollbacks).
2. **Checks every component** (`tools/release-manifest.py pins`): its recipe (directory name =
   component name) must now pin exactly the requested commit, with a tag resolved. A recipe at
   another commit (one without a `recipe-move.py` handler) fails the run before building.
3. **Builds** the components whose recipe version isn't published yet (`ci-check-release.sh`):
   `build.yml` with `reason "ease-release <key>"`, on the dry run's branch if there is one
   (`CI_REF` in `tools/ci-run-workflow.sh`), with `publish` unless it is a dry run. A real release
   that built something then runs the published check and the factory snapshot test.
4. **The manifest** (`tools/release-manifest.py generate`, a copy of nura-builds'
   `scripts/release-manifest.py`; format: nura-builds' `docs/release-manifest.md`): every recipe in
   `pkgs/` at the commit of step 1 with packages in the releases, and the packages with their
   Arch versions from `arch-builds.db` of `x86_64` and `aarch64`. A dry run's moved components
   are listed with their published (older) packages and a note. The manifest goes to the release
   `ease-manifests` as `<key>.json`: `ease-YYYY-MM-DD[-N].json`, or for a dry run
   `<name>.dry-<run id>.json`.
5. **Reports back** to zynthian-ease (repository_dispatch `ease-built`: `{release, key, builder,
   status, manifest_url, run_url, dry_run}`), also when the run failed or was cancelled. The
   secret is **`EASE_REPORT_TOKEN`**: a fine-grained PAT, owner hjanetzek, with **Contents: read
   and write** on `hjanetzek/zynthian-ease`. Without it the run ends red.

**No tags from here.** zynthian-ease tags the source repositories and arch-builds itself
(`ease-YYYY-MM-DD[-N]` at the recipe commit of step 1) once both builders reported success. Images
in the request are ignored (warning): arch-builds builds none in releases. Builds that aren't
releases continue as before: zynthian-ui `main` pushes (`zynthian-release.yml`) and `track.yml`
still build and publish into the same repository, but they are no releases (confirmed by the user,
2026-12-13: releases only via zynthian-ease). `zynthian-release.yml` no longer writes a
manifest. The older `arch-2026-12-13.json` / `latest.json` in `ease-manifests` came from it, and
`latest.json` isn't updated any more.

By hand, to test this builder alone (empty `report_to`: no report):

```sh
gh workflow run ease-release.yml -R hjanetzek/arch-builds -f payload="$(cat payload.json)"
```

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
| `linux-google-kukui-<ver>` | `pkgs/devices/linux-google-kukui` | [devices/google-kukui.md](devices/google-kukui.md) |
| `linux-google-blueline-<ver>` | `pkgs/devices/linux-google-blueline` (series mode; base: sdm845-mainline's tag, its GitLab tarball) | [devices/google-blueline.md](devices/google-blueline.md) |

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

## The repository supercollider-dev

An overlay repository as anton-ctrl-testing, for SuperCollider's develop branch (3.15.0-dev):
releases `supercollider-dev-x86_64` and `supercollider-dev-aarch64` (prereleases, created on the
first publish), database `supercollider-dev.db`, the same key. Its recipes are
`overlays/supercollider-dev/*` (supercollider, sc3-plugins, supercollider-ptr-plugins,
supercollider-portedplugins, mi-ugens, norns from norns-ease's ease-sc-dev), built by
`supercollider-dev.yml` with `[supercollider-dev]` before `[arch-builds]` in the build container
(`tools/ci-build.sh --overlay`) and published with `tools/ci-publish.sh --repo supercollider-dev`.
Its norns is moved by norns-release.yml's channel sc-dev. Above `[arch-builds]`:

```
[supercollider-dev]
Server = https://github.com/hjanetzek/arch-builds/releases/download/supercollider-dev-$arch
```

Details, the bump procedure, which norns a machine gets and the way back:
[supercollider.md](supercollider.md).

## Testing a zynthian-ui ref (ui-ref-test.yml)

For zynthian-ui branches that no recipe follows (qt6-port's split rebases: `strand/next/<name>`,
top `strand/next/loadopt`, still the Tk UI): the tree built as zynthian-ui-tomita builds
strand/port, then the factory snapshot test on it.

```
tools/ui-ref-test.sh strand/next/loadopt          # resolves the ref here: title "REF @ <commit>"
gh workflow run ui-ref-test.yml -R hjanetzek/arch-builds -f ref=strand/next/loadopt
    [-f zyncoder-ref=testing] [-f arches=x86_64|aarch64] [-f only=003] [-f label=TEXT]
```

- **resolve**: the ref (branch, tag or commit) to its commit, once; the summary names it, and
  every job builds and tests that commit (the build jobs' titles carry it).
- **build** (x86_64, aarch64): `tools/ui-ref-recipe.sh` writes `pkgs/zynthian/zynthian-ui-ref`
  from zynthian-ui-tomita's PKGBUILD (`_commit` = the commit, `pkgver=0_git<committer time>`,
  provides zynthian-ui, conflicts with zynthian-ui, zynthian-ui-testing and zynthian-ui-tomita;
  same build, bundled Python packages and paths) in the job's checkout (gitignored, never
  committed). With `zyncoder-ref` other than `ease` also `zyncoder-ref` (zyncoder's PKGBUILD at
  that ref; provides zyncoder) and zynthian-ui-ref depends on it; with `ease` the published
  zyncoder. Built by `tools/ci-build.sh` against the published repository.
- **Where the packages go: nowhere public.** They provide zynthian-ui (and zyncoder) and would
  replace installed packages, so they never go into the releases `x86_64`/`aarch64` or any
  other repository: they're the run's artifacts `ui-ref-packages-<arch>` (the packages and their
  local `arch-builds.db`, 7 days; `gh run download RUN -R hjanetzek/arch-builds -n
  ui-ref-packages-x86_64` to install one by hand with `pacman -U`). The workflow has no
  `contents: write` and no signing key.
- **test**: `test-snapshots.yml` as a reusable workflow (`workflow_call`: `ui`,
  `packages-artifact`, `runtime-checks`, `arches`, `reason`): per architecture jackd and
  PipeWire legs, the artifact as `--local` repository before the published one, `--ui
  zynthian-ui-ref` (Tk UI in Xvfb), the content packs from the cache. Everything else is
  zynthian-desktop from the published repository, as in every snapshot test.
- **Runtime checks** (tools/snapshot-test/runtime.py, reported in every snapshot test; with
  `--runtime-checks`, as here, a failed one fails the leg): zynthian starts and logs no traceback
  in the 10 s after; still running after the snapshots; the autoconnect (zynthian's mixer feeds
  the main output: `system:playback_*` with jackd, the null sink with PipeWire); a clean shutdown
  on TERM to the launcher (gone within 45 s without the launcher's kill, no traceback meanwhile,
  no process of zynthian's left, an exit status that isn't a signal's: a segfault in a native
  library's teardown after "Exit with code 101" shows as 139; seen once in four legs of the
  published zynthian-ui-tomita, test-snapshots 51081158801, x86_64 PipeWire). The audio path is the snapshot table's audible chains. Both
  tables in the job summary; logs, `runtime.json` (the port connections at the end) and
  screenshots in the artifacts `snapshot-test-<arch>-<audio>-zynthian-ui-ref`.

Runs don't cancel each other. A ref of another repository than hjanetzek/zynthian-ui isn't
supported (push it there as a branch).

### Known issues in the snapshot test

- **zynthian crashes while loading a snapshot** (SIGSEGV, once a glibc "corrupted double-linked
  list"): 6 of 428 legs between 2026-12-20 and 12-22, on aarch64 and x86_64, jackd and PipeWire,
  mostly right after a snapshot's convert_state. Suspected: zynseq frees its sequences without
  its lock (zynseq.cpp reset()/setState() → g_seqMan.init() without lockSeq) while the JACK
  callback and the state manager's slow thread read them; passed to electra-engine. Native
  crashes now come with a backtrace (crash-<thread>.<pid>.txt in the leg's artifacts: core dumps
  through tools/snapshot-test/cores.sh, PYTHONFAULTHANDLER in zynthian.log). The "ZynMidiRouter
  client open failed" after such a crash is the launcher restarting zynthian while jackd still
  cleans up, not the cause.
- **sfizz_jack hits SIGTRAP in an atexit handler** every time an engine stop ends it (4-5 cores
  per full run, counted in the "native crashes" row): an sfizz bug, harmless for the test (low
  priority).

## Scenario tests (test-scenarios.yml)

Started automatically since 2026-12-23 (the user's go) by `zynthian-testing.yml` after each published
zynthian-ui-testing, without waiting: PipeWire on x86_64 and aarch64 (about 10 runner-minutes per
build); the jackd leg only by hand (`-f audio=jackd` or `both`). The testing build's result never
depends on it.

zynthian-ui's end-to-end scenarios (`tests/scenarios/` on dev/testing, electra-engine; its
README): real chains built through the UI's own code paths in a **running** zynthian, played by
a JACK MIDI device registered as a physical port, the output checked against concrete numbers
(arp notes, MPE member channels, recorded positions, ...). Here against the **published
zynthian-ui-testing**, in a fresh container per leg, as the snapshot test runs zynthian
(`tools/test-snapshots.sh --scenarios DIR`):

- zynthian-desktop, zynthian-ui-testing, zynthian-test-plugins (AMYX's modal_res_synth; the MOD
  arpeggiator comes with zynthian-desktop), openssh, sudo; no content packs. zynthian started as
  user `zyn` (PipeWire + Xvfb or jackd's dummy driver), 10 s idle, then
- the scenarios as against a device: sshd on 127.0.0.1 (its sessions get zyn's
  `XDG_RUNTIME_DIR` by `SetEnv`: no logind, PipeWire's socket is there), zyn's own key in its
  `authorized_keys`, passwordless sudo (zyninject.sh's `sudo python3` for `sys.remote_exec`; the
  container has CAP_SYS_PTRACE), `run_scenarios.sh -H 127.0.0.1 -u zyn -e -r /out/scenarios` as
  zyn, from a sparse checkout of hjanetzek/zynthian-ui (`tests/scenarios`, `tools`) mounted
  read-only;
- then the runtime checks (still alive, autoconnect, clean shutdown; reported, not counted) and
  the native-crash capture (core dumps' backtraces, faulthandler) as in the snapshot test.

```
gh workflow run test-scenarios.yml -R hjanetzek/arch-builds          # the published zynthian-ui-testing, both arches, PipeWire
    [-f ref=<SHA|branch>]     # the scenarios from this zynthian-ui commit (default: the one the published package was built from)
    [-f version=<pkgver-pkgrel>]   # the zynthian-ui-testing expected installed; another one: the leg is skipped
    [-f arches='["x86_64"]'] [-f audio=jackd|pipewire|both] [-f only="010 04"]
```

- **resolve**: without `ref`, the highest zynthian-ui-testing in the release `x86_64` and the
  `_commit` of the newest recipe commit with that version; a branch is resolved to its commit
  once (the summary names it).
- **The legs** (arch × audio): exit status of run_scenarios.sh: 0 all passed, 1 a check failed,
  2 a scenario didn't run (its build, the device, the player); 3 zynthian didn't start; all but 0
  red. **Version guard**: with `version`, a leg whose installed zynthian-ui-testing is another
  one (published since the run started) tests nothing and is green ("skipped: newer build").
- **Results**: report.md (per scenario: check, measured, expected) in the job summary; the
  artifact `scenario-test-<arch>-<audio>` (cache/logs/scenario-test-<arch>[-pipewire]/:
  `scenarios/` with each scenario's spec, built .zss, captures, MIDI as text, stats,
  `result.json`; zynthian.log, sshd.log, runtime.json, crash-*.txt).
- **Cost** (the first runs, 2026-12-23: 51241375032, 51242408194, 51243364742, jackd
  51244606454): 5–5.5 min per x86_64 leg, 5.5–6.5 min per aarch64 leg (install and start
  ~2 min, the 15 scenarios 176–196 s on both). The version guard's skip: ~1.5 min.
- **Non-blocking**: its own workflow; nothing waits for it. Concurrency group `test-scenarios`:
  a newer run cancels a running one (also runs by hand: dispatch them one after the other).
  Not yet started by `zynthian-testing.yml` (first runs by hand, to see the flakiness); the step
  for later, in its test job after "Published?" (needs `actions: write`, which the job has):

  ```
  - name: Scenario tests (test-scenarios.yml, not waited for)
    run: gh workflow run test-scenarios.yml -R "$GITHUB_REPOSITORY" -f ref="$REF" -f version="${{ needs.recipe.outputs.version }}"
  ```
- `workflow_call` with `packages-artifact` (unpublished packages as `--local`, as
  test-snapshots.yml) is there for ui-ref-test.yml; not used yet.

Known risks: the scenarios measure timing (frames, ticks, settle times) on shared, busy CI
runners: a check may fail by timing alone (compare repeats before calling it a regression); the
runner's ssh round trips (one per poll/inject) add latency that a device doesn't have. jackd
(dummy driver) is less proven than PipeWire here (one x86_64 run so far: 15/15).
Seen: 1 of 7 legs (51241375032, x86_64 PipeWire) 012-arp-midi-chain-note-range didn't build
(make_performance: "per-note modulation running: starting" after 30 s; zynthian.log "The
modulation renderer has no MPE expander left for chain 1"): a zynthian-ui race, exit status 2.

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
