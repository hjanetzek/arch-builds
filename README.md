# arch-builds

nura-builds for Arch Linux: zynthian and its plugins, engines and tools as pacman packages for
Arch Linux (x86_64) and Arch Linux ARM (aarch64, armv7h), built in clean containers on GitHub
Actions or locally, published as a pacman repository in GitHub releases.

nura-builds (`hjanetzek/nura-builds`) does the same for postmarketOS/Alpine (APKBUILDs,
pmbootstrap). This repository reuses its design (package sets, per-recipe hashes, building only
what changed, a package repository as release files) and its recipes, converted to PKGBUILDs.

Status: planning. See [docs/PLAN.md](docs/PLAN.md) for the plan and
[docs/iterations.md](docs/iterations.md) for the current iterations. Agents: [AGENTS.md](AGENTS.md).
