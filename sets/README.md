# Package sets

What CI builds and for which architectures, as in nura-builds' `sets/` (simplified). One file per
set, sourced by `tools/ci-plan.py`; `order` lists the sets (`FORCE_AFTER` can only name sets
before it). A recipe directory belongs to the first set that lists it; recipes in no set (e.g.
`pkgs/base/hello-*`) are only built when asked for by name.

Variables of a set file:
- `ARCHES`: architectures to build for (a recipe whose `arch=()` lacks one is skipped there anyway)
- `DIRS`: every recipe directory below these directories (relative to the repository)
- `PACKAGES`: recipe directory names, in addition to `DIRS`
- `EXCLUDE_<arch>`: recipe directory names left out on an architecture
- `CFLAGS_<arch>`: extra compiler flags for the set's packages (`tools/build.sh --cflags`); part of
  the recipe hash
- `FORCE_AFTER`: sets whose building anything on an architecture rebuilds this whole set there
  (packages linked against them)

`tools/ci-plan.py --plan --arch ARCH` decides what to build against the published repository: see
its docstring and docs/iterations.md (6).

Not in any set: the overlay repositories' recipes in `overlays/<name>/` (e.g. supercollider-dev,
docs/supercollider.md; outside `pkgs/`, so no tool that looks for recipes in `pkgs/` sees them),
built by their own workflows (`tools/ci-plan.py --plan --dirs overlays/<name>`).

`removed`: package names taken out of the main repository's database by tools/ci-publish.sh
while no recipe in `pkgs/` builds them (docs/ci.md "Renamed packages").
