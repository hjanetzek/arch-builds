---
name: apkbuild-to-pkgbuild
description: Convert a nura-builds recipe (Alpine/postmarketOS APKBUILD under ~/bastel/github/nura-builds) into an Arch PKGBUILD for arch-builds - field mapping, dependency names, patches, split packages, install scripts, and the checklist before a conversion counts as done. Use whenever porting, converting or updating a recipe from nura-builds.
---

# APKBUILD → PKGBUILD

The converter `tools/apk2pkg.py` (once it exists) does the mechanical part; this is what it does
and what you check by hand. Read the nura-builds recipe and its comments first: they explain *why*
a patch or a flag is there, and that decides whether it's still needed on Arch (glibc, newer
toolchain, Arch's own packages).

## 0. Does Arch already have it?

Check `docs/arch-differences.md`, or Arch's package search
(`https://archlinux.org/packages/search/json/?name=NAME`; also the name without `-lv2`, with
`.lv2`, with an `lv2-` prefix). If Arch has it and nura-builds carries no patch that matters, use
Arch's package and don't convert. Patches that matter are noted in the nura-builds recipe's
comments (e.g. armv7 speedups, zynthian-specific fixes).

## 1. Fields

| APKBUILD | PKGBUILD |
|---|---|
| `pkgname=foo` | `pkgname=foo` (a split: `pkgname=(foo foo-extra)`, see 4) |
| `pkgver`, `pkgrel` | same; Alpine `_git2026...` versions: keep, they sort fine in pacman (`0.5.0_git20261203`; pacman compares like vercmp: check with `vercmp`) |
| `pkgdesc`, `url` | same |
| `arch="all"` / `"noarch"` / list | `arch=('x86_64' 'aarch64' 'armv7h')` / `arch=('any')`; Alpine `armv7` = Arch `armv7h`; drop `x86`, `riscv64`, `ppc64le`, `s390x`, `loongarch64` |
| `license="GPL-3.0-or-later"` | `license=('GPL-3.0-or-later')` (SPDX, as Arch uses since 2023) |
| `depends`, `makedepends`, `checkdepends` (strings) | arrays, names mapped (2) |
| `source="name::url ..."` | `source=("name::url" ...)` (same `::` syntax) |
| `sha512sums="<sum>  <file>"` | `sha512sums=('<sum>' ...)`, in `source` order, no file names |
| `builddir="$srcdir/x"` | no builddir: `cd "$srcdir/x"` (or `cd x`) at the top of each function |
| `options="!check"` | `options=('!check')` only if the tests really can't run; nura-builds turned check off almost everywhere, try with it on |
| `install="$pkgname.post-install ..."` | `install=foo.install` with `post_install() {}` / `post_upgrade() {}` / `pre_remove() {}` |
| `triggers="foo.trigger=/usr/lib/lv2/*"` | an alpm hook file installed to `/usr/share/libalpm/hooks/foo.hook` (`[Trigger] Type = Path, Target = usr/lib/lv2/*`) |
| `replaces=`, `provides=` | arrays; add `conflicts=()` with `provides` when they replace each other |
| `_commit=` pins | keep, same pattern |

## 2. Dependency names

The map lives in `tools/depmap.tsv` (Alpine → Arch, `-` = drop); extend it when you find a new one.
Common rules:
- `foo-dev` → `foo` (Arch has no `-dev` split); `foo-libs` → `foo`
- `py3-foo` → `python-foo`; `python3` → `python`; `python3-tkinter` → `tk`
- `so:libfoo.so.1` → the package that ships the library (`pacman -F libfoo.so.1` in a container
  with `pacman -Fy`)
- `cmd:foo` → the package with the command
- build tools: `samurai` → `ninja`, `build-base` → drop (`base-devel` is implied), `linux-headers`
  → drop (glibc has them via `linux-api-headers`)
- `musl-*`, `libexecinfo`, `argp-standalone`, `fts`, `libucontext` → drop (glibc)
- `qt6-qtbase-dev` → `qt6-base`; `qt6-qtdeclarative-dev` → `qt6-declarative`; `lv2-dev` → `lv2`;
  `jack-dev` → `jack2` or (better) the virtual `jack`

## 3. prepare(), patches

Alpine's `default_prepare` applies every `*.patch` listed in `source`; makepkg doesn't. Write it:

```bash
prepare() {
	cd "$srcdir/foo-$pkgver"
	local p
	for p in "${source[@]}"; do
		p=${p%%::*}; p=${p##*/}
		[[ $p == *.patch ]] && patch -Np1 -i "$srcdir/$p"
	done
}
```

Then decide per patch: musl-only fixes (look at the patch header / the recipe comment) → drop the
patch. Fixes for the newer GCC/clang Alpine edge has → probably still needed on Arch (also
current). nura-builds' own fixes (performance, zynthian) → keep.

## 4. Split packages

- Alpine `-dev`, `-doc`, `-dbg`, `-openrc`, `-lang` subpackages: usually drop the split (Arch keeps
  headers and docs in the main package); OpenRC scripts: drop.
- Real splits (e.g. `amyboard-usbif` → `amyboard-dsp-lv2`): `pkgname=(main other)`, one
  `package_main()` / `package_other()` each; install into the build dir once (`DESTDIR="$srcdir/staging"`
  in build() or the first package function) and move the parts. `amove usr/lib/lv2` → `mkdir -p
  "$pkgdir"/usr/lib; mv "$srcdir"/staging/usr/lib/lv2 "$pkgdir"/usr/lib/`.
- Subpackage-specific `depends`/`pkgdesc`/`install` go into the `package_x()` function.

## 5. Other differences

- `$CARCH` values: `x86_64`, `aarch64`, `armv7h`.
- abuild's `amove`, `default_dev`, `default_doc`: no equivalents.
- postmarketOS bits (`pmb:` options, `_pmb_groups`, `/usr/share/deviceinfo`, `postmarketos-*`
  depends, mkinitfs paths): drop; anything the session needs goes into our session package (phase 2).
- udev rules: `/usr/lib/udev/rules.d` is fine on Arch (no mkinitfs trigger like postmarketOS has).
- Python: Arch has no `py3-` prefix and builds with `python -m build`/`installer` where upstream
  uses pyproject; keep nura-builds' approach if it installs files by hand.

## 6. Done checklist

- [ ] `makepkg --printsrcinfo` works (host is fine for this)
- [ ] builds in a clean container (skill `arch-container-build`), check() run or `!check` justified
- [ ] `namcap` on the PKGBUILD and the package (in the container): no missing dependencies
- [ ] the package's file list looks like nura-builds' `.apk` (`tar -tzf` of the release asset or
      the recipe's `package()`) minus Alpine-only parts
- [ ] patches dropped or kept, each with a reason (commit message / `docs/converter.md`)
- [ ] `tools/depmap.tsv` extended with any new names
