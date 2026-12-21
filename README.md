# arch-builds

nura-builds for Arch Linux: zynthian and its plugins, engines and tools as pacman packages for
Arch Linux (x86_64) and Arch Linux ARM (aarch64, armv7h), built in clean containers on GitHub
Actions or locally, published as a pacman repository in GitHub releases.

nura-builds (`hjanetzek/nura-builds`) does the same for postmarketOS/Alpine (APKBUILDs,
pmbootstrap). This repository reuses its design (package sets, per-recipe hashes, building only
what changed, a package repository as release files) and its recipes, converted to PKGBUILDs.

Status: phase 1 (packages). zynthian (zynthian-ui with the Qt UI, zyncoder, zynthian-data,
zynthian-jalv, zynthian-webconf, zynthian-packages, DrivenByMoss; the testing branches' zynthian-ui-testing and
zyncoder-testing, pacman group zynthian-testing), the engines and the LV2 plugins
of zynthian's factory snapshots build on CI for x86_64 and aarch64 and are published as a signed
pacman repository; `zynthian-desktop` runs zynthian as a normal user on a desktop. In CI all 15
factory snapshots load and play from it (jackd and PipeWire, both architectures); not yet tried on
a real desktop. The rest of zynthian's ~300 default plugins is still to come. See
[docs/PLAN.md](docs/PLAN.md) for the plan and [docs/iterations.md](docs/iterations.md) for the
iterations. Agents: [AGENTS.md](AGENTS.md).

## Using the repository

```sh
curl -fsSLO https://raw.githubusercontent.com/hjanetzek/arch-builds/main/keys/arch-builds.asc
pacman-key --add arch-builds.asc
pacman-key --lsign-key 42B659DCF79126CDDCA7F28A78B1BEB69719E799
```

and in `/etc/pacman.conf` (x86_64: Arch Linux; aarch64: Arch Linux ARM), before the `[core]`
section (some packages have Arch's name and carry zynthian's patches: linuxsampler, aeolus,
distrho-ports-lv2; pacman takes the first repository's):

```
[arch-builds]
Server = https://github.com/hjanetzek/arch-builds/releases/download/$arch
```

Then `pacman -Syu pipewire-jack zynthian-desktop`: zynthian with the engines and plugins of its
factory snapshots and a desktop launcher. The steps for a desktop: [docs/desktop.md](docs/desktop.md).
