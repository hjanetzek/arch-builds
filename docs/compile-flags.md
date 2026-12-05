# Compile flags: CachyOS, Arch, ALARM and ours

The question (2026-12-05): which compile flags does CachyOS use for its x86_64 and aarch64
packages, and is it worth adding them to ours?

Short answer: CachyOS has no special flag set for the same CPU baseline. Its repositories differ
from Arch's in the **CPU level** (separate repositories for x86-64-v3, v4 and Zen 4), and its
rebuilt Arch packages otherwise use Arch's flags (`-O2`, frame pointers, LTO). The `-O3` and
no-frame-pointer settings are only in its own build containers and in the default for local
builds. It doesn't build for aarch64 at all. Measured on our plugins (x86_64, below): `-O3`,
`-funsafe-math-optimizations` and dropping frame pointers gain 0-6 %, so they're not worth a
set-wide change. The CPU level is what matters: **x86-64-v2 gives 1.2-1.27x** on the reverbs
and the string synth, **x86-64-v3 1.3-1.46x**. Both mean packages that crash (SIGILL) on older
CPUs, v3 breaks a JUCE plugin's build, and one ZynAddSubFX effect gets slower. Recommendation:
keep Arch's baseline for now. If dropping CPUs older than about 2009-2011 is acceptable, x86-64-v2
for the plugins and engines sets is the cheap option. A separate v3 repository (CachyOS'
approach) is for later and only worth doing if desktop users ask. Nothing here has been applied
to the published packages.

## What CachyOS uses

Two sources, and they don't agree, so I checked which one the repositories actually come from:

1. **[CachyOS/devtools](https://github.com/CachyOS/devtools)** (fork of Arch's devtools, the
   `makechrootpkg` configs in `config/makepkg/`): `x86_64.conf` is Arch's file;
   `x86_64_v3.conf` is the same with `-march=x86-64-v3`. No v4 or znver4 config in the public
   repository (branches `master`, `cachyos-exp`).
2. **[CachyOS/docker-makepkg](https://github.com/CachyOS/docker-makepkg)** (build containers per
   level, `docker-makepkg{,-v3,-v4,-znver4}/makepkg.conf` and `rust.conf`, last changed 2025-04):
   `-O3`, no frame pointers, `-mpclmul`, `!debug`, Rust `opt-level=3`.

The packages on this machine say which: the `.BUILDINFO` of the `cachyos-*-v3` packages (the
`-N.1` rebuilds of Arch packages: fftw, sdl3, shadow, python-cryptography, perl-xml-parser, ...)
has `buildtool = devtools`, `buildtoolver = 1:1.5.3-2-any` (1.4.0 for older ones) and
`options = debug lto`, and their code has frame pointers (`objdump -d /usr/lib/libfftw3f.so.3`:
`mov %rsp,%rbp` in the function prologues). So the **v3 repositories are built with CachyOS'
devtools, i.e. Arch's flags with `-march=x86-64-v3`**. A few of CachyOS' own packages
(`ripgrep`, `svt-av1`, `cachyos-packageinstaller`) say `buildtool = makepkg 7.1.0`, which fits
the docker-makepkg containers (-O3). The v4/znver4 repositories presumably use the docker-makepkg
settings or an unpublished devtools config; I found no public source that settles it.

| | CachyOS repositories, rebuilt Arch packages (devtools) | CachyOS docker-makepkg (own packages, v4, znver4) | CachyOS user default (`/etc/makepkg.conf` from its `pacman`) |
|---|---|---|---|
| `-march` | `x86-64` ([cachyos]) / `x86-64-v3` (`*-v3`), `-mtune=generic` | `x86-64`, `x86-64-v3 -mpclmul`, `x86-64-v4 -mpclmul`, `znver4 -mpclmul` | `-march=native` |
| `-O` | `-O2` | `-O3` | `-O3` |
| frame pointers | `-fno-omit-frame-pointer -mno-omit-leaf-frame-pointer` (as Arch) | none | none |
| hardening | Arch's (`-fno-plt -fexceptions -D_FORTIFY_SOURCE=3 -fstack-clash-protection -fcf-protection`, `-D_GLIBCXX_ASSERTIONS`) | same | same |
| `LDFLAGS` | `-Wl,-O1 --sort-common --as-needed -z relro -z now -z pack-relative-relocs` (Arch's) | same | same |
| LTO | `lto`, `-flto=auto` | same | same |
| `RUSTFLAGS` | `-C force-frame-pointers=yes -C link-arg=-Wl,--icf=safe` (no target-cpu) | `-C opt-level=3 -C target-cpu=<level> -Clink-arg=-z -Clink-arg=pack-relative-relocs` (znver4: `x86-64-v4`) | `-C opt-level=3 -C target-cpu=native` |
| debug packages | `debug` | `!debug` | `!debug` |

Not used anywhere in the public configs: `-ffast-math`/`-funsafe-math-optimizations`,
`-fno-semantic-interposition`, mold, `-fipa-pta`, Graphite. **PGO and BOLT** are per package,
in the PKGBUILDs ([CachyOS-PKGBUILDS](https://github.com/CachyOS/CachyOS-PKGBUILDS): python,
llvm/clang, nodejs, php, sqlite, xz, zstd, lz4, bash, zsh, nginx, svt-av1, ...; the
[kernel](https://github.com/CachyOS/linux-cachyos) with Clang AutoFDO/Propeller); the wiki
([optimized repositories](https://wiki.cachyos.org/features/optimized_repos/)) says only that
PGO, LTO and BOLT are used "depending on the need" and claims 5-20 % from x86-64-v3. No audio
package is PGO'd.

**aarch64: CachyOS doesn't build for ARM at all.** No aarch64 repository or config; the forum
threads ("[ARM future for CachyOS](https://discuss.cachyos.org/t/arm-future-for-cachyos/727)",
"[Please make an arm64 version](https://discuss.cachyos.org/t/please-make-an-arm64-version/28549)")
and a 2026 Linux Magazine review say there is none, and the team would base one on Arch's own
(future) ARM port, not ALARM. So for aarch64 there is nothing to copy from CachyOS.

## What Arch, ALARM, nura-builds and we use

| | Arch x86_64 (`archlinux` image, pacman 7.1) | ALARM aarch64 (rootfs 2026-12) | nura-builds (Alpine abuild) | arch-builds today |
|---|---|---|---|---|
| CFLAGS | `-march=x86-64 -mtune=generic -O2 -pipe -fno-plt -fexceptions -Wp,-D_FORTIFY_SOURCE=3 -Wformat -Werror=format-security -fstack-clash-protection -fcf-protection -fno-omit-frame-pointer -mno-omit-leaf-frame-pointer` | `-march=armv8-a -mno-omit-leaf-frame-pointer -O2 -pipe -fstack-protector-strong -fno-plt -fexceptions -Wp,-D_FORTIFY_SOURCE=3 -Wformat -Werror=format-security -fstack-clash-protection -fno-omit-frame-pointer` | abuild's `-Os -fstack-clash-protection ...`; armv7 adds `-mfpu=neon-vfpv4 -mtune=cortex-a7` (`scripts/abuild-cpu.conf`); the plugins set on armv7 `-funsafe-math-optimizations -O3` (`sets/plugins.sh`) | the distribution's, plus `ARCH_BUILDS_CFLAGS` per set (`conf/makepkg-*.conf`; none set yet) |
| LDFLAGS | `-Wl,-O1 --sort-common --as-needed -z relro -z now -z pack-relative-relocs` | same | Alpine's | same |
| LTO | yes (`-flto=auto`) | no (`!lto`, `LTOFLAGS=""`) | no | as the distribution |
| RUSTFLAGS | `-C force-frame-pointers=yes` | empty | `-Ctarget-cpu=cortex-a7` on armv7 | as the distribution |

So on the **same baseline**, CachyOS' repository flags are Arch's: the difference is the
`-march` level. The `-O3` and frame-pointer-less settings are what CachyOS' own containers and
its default for local builds use, not what its rebuilt Arch packages get.

What our packages get in practice (grep of `pkgs/*/PKGBUILD`): the build system often overrides
`-O`:

- **CMake `Release`** (the JUCE plugins: chow-*, byod, surge-xt, monique, ripplerx, vaporizer2,
  jv880, kr106, gearmulator, neural-amp-modeler, plugdata, cloudreverb, dusk-audio*, geonkick,
  roboverb, aether; about 20): `-O3 -DNDEBUG` comes after `$CFLAGS`, so these are **already
  -O3**; kr106 also `-ffp-contract=fast -fno-math-errno`.
- **DPF with `NOOPT=true`** (dragonfly-reverb, string-machine, shiro, dpf-plugins, miniopl3,
  mimid, triceratops, ykchorus, regrader, mod-arpeggiator; NOOPT so DPF doesn't add x86 flags):
  DPF's `BASE_OPTS` becomes `-O2 -ffast-math -fdata-sections -ffunction-sections`, then our
  `-O2`: **-O2 with -ffast-math** (upstream's default is `-O3 -ffast-math`).
- **CMake `None`, meson plain, plain Makefiles** (zynaddsubfx, artyfx, eq10q, edrumsynth,
  mdt-va, amyx-bazzline, the mod-* Makefiles with NOOPT, ...): **-O2**, the distribution's.
- Own fast-math: avldrums (`-ffast-math -fno-finite-math-only -O3`), foo-yc20 (`-ffast-math`),
  fluidplug (removed together with the x86 flags), DPF (above). amyx' DSP code
  (amyboard-usbif's dsp-host) forces strict FP (`-fno-fast-math ...` after `$CFLAGS`) on
  purpose, so a set-wide math flag reaches only libamyx and the tools there.

## Measurements

x86_64 only: aarch64 under qemu says nothing about timing, and GitHub's arm64 runners (Neoverse)
don't stand in for a Cortex-A72/A73 either, so aarch64 is unmeasured here (nura-builds' armv7
numbers are in `scripts/abuild-cpu.conf` and `sets/plugins.sh` there).

**Method** (`tools/bench/`): each recipe is built in a clean Arch container
(`arch-builds-bench`, the `arch-builds-x86_64` image, our `conf/makepkg-x86_64.conf`) once per
flag variant, the variant's flags appended to Arch's CFLAGS/CXXFLAGS through `ARCH_BUILDS_CFLAGS`
as a set's flags would be (so a later `-O`/`-march` wins). Then **lv2bench-midi** runs each
plugin: lilv 0.28's `lv2bench` with white noise on the audio inputs instead of silence, a 4-note
chord every 0.5 s on the MIDI input (synths play 4-8 voices), a synchronous LV2 worker
(dragonfly and ZynAddSubFX need one), and a fix for upstream's argument parsing (it ignored the
URI and benchmarked every plugin). Arch's `lilv` has no `lv2bench`, so it's built from source in
the container. Settings: 256-frame blocks at 48 kHz, 480000 frames (10 s), 4 blocks of warm-up,
the process pinned to one core (`taskset`). 7 rounds with the variants interleaved, so the median
of 7 per cell. Host: Ryzen Threadripper 3960X (Zen 2: AVX2/FMA, no AVX-512), GCC 16.2.1,
`powersave` governor. Most cells spread less than ±2 %, so differences under about 3 % are
noise. ChowCentaur's B and C columns match A (it's already -O3), which shows the noise floor.

Plugins: dragonfly-reverb (DPF; Hall, Room, Plate, Early Reflections), string-machine (DPF; the
synth and its stereo chorus), ZynAddSubFX (CMake `None`; the synth with its default patch plus
its Reverb and Chorus LV2 effects), ChowCentaur (JUCE, CMake `Release`). The first number is the
mean time per 256-frame block (the real-time budget is 5333 µs); the others are speed-ups over it
(higher is better):

| plugin | A: Arch default (-O2) | B: -O3 | C: -O3 -funsafe-math-optimizations | F: -O2, no frame pointers | G: -O2 -march=x86-64-v2 | H: -O2 -march=x86-64-v3 | D: -O3 -march=x86-64-v3 | E: D + unsafe-math |
|---|---|---|---|---|---|---|---|---|
| dragonfly Hall | 81.5 µs | 1.02x | 1.01x | 1.01x | 1.27x | 1.40x | 1.46x | 1.46x |
| dragonfly Room | 71.0 µs | 1.00x | 1.00x | 0.99x | 1.20x | 1.32x | 1.32x | 1.32x |
| dragonfly Plate | 10.5 µs | 1.04x | 1.04x | 1.00x | 1.00x | 0.99x | 1.04x | 1.04x |
| dragonfly Early Reflections | 12.5 µs | 1.01x | 1.01x | 1.01x | 1.01x | 1.04x | 1.05x | 1.05x |
| string-machine (synth) | 275.9 µs | 1.02x | 1.02x | 1.00x | 1.20x | 1.22x | 1.23x | 1.23x |
| string-machine chorus stereo | 53.3 µs | 1.06x | 1.06x | 1.03x | 1.10x | 1.09x | 1.18x | 1.19x |
| ZynAddSubFX (synth) | 28.6 µs | 1.00x | 1.00x | 0.99x | 1.01x | 1.04x | 1.05x | 1.05x |
| ZynAddSubFX Chorus | 7.6 µs | 1.00x | 1.00x | 0.99x | 1.06x | 1.06x | 1.06x | 1.06x |
| ZynAddSubFX Reverb | 17.5 µs | 1.00x | 1.00x | 1.00x | 1.00x | **0.91x** | **0.91x** | **0.91x** |
| ChowCentaur | 115.5 µs | 1.00x | 1.00x | 0.97x | 1.00x | **build fails** | **build fails** | **build fails** |

(G and H were measured in a second session together with A and D: A and D agreed with the
first session within 3 %; string-machine chorus D came out at 1.15x instead of 1.18x.)

What the numbers say:

- **-O3 is worth almost nothing here**: the JUCE plugins already build at -O3 (CMake `Release`),
  and GCC 12 and later already vectorise at -O2 (the "very cheap" cost model). Up to 6 % on
  string-machine's chorus, 0-2 % elsewhere.
- **-funsafe-math-optimizations adds nothing on x86_64** for these plugins. The DPF ones are
  already built with `-ffast-math` (DPF's `NOOPT` options), and ZynAddSubFX's hot loops don't
  change. armv7 is different: NEON isn't IEEE there, so without the flag GCC doesn't vectorise
  float code at all; that's why nura-builds' armv7 plugins set uses it (1.22x, up to 3.1x on the
  S III Neo). On aarch64 and x86_64 the SIMD units are IEEE, and the flag only allows
  reassociation (reductions, reordering).
- **Frame pointers cost 0-3 %** (F). Arch and ALARM keep them for profiling (`perf`, eBPF); not
  worth diverging for.
- **The CPU level is the gain, and most of it comes from x86-64-v2 already.** In the dragonfly
  Hall binary, v2 replaces the SSE2 float-to-int sequences that `floorf`/`ceilf` compile to
  under `-ffast-math` (64 `cvtt*` instructions) with SSE4.1 `roundss` (21 `roundss` plus 43
  `cvtt*`), and those calls sit in the inner loops (delay-line interpolation). v3 adds FMA
  (227 `vfmadd*`) and AVX2 (87 instructions with `ymm` registers) for another 10 %.
  string-machine's synth gets 1.20x of its 1.23x from v2. In code without `-ffast-math`,
  `floorf` is a libm call at the baseline and an inline `roundss` from v2 on, so the effect
  should be similar there. This gain has no
  aarch64 counterpart: armv8-a already has `frintm` and IEEE NEON with FMA.
- **x86-64-v3 has costs beyond the CPU requirement**: ChowCentaur doesn't build (with `__AVX__`
  defined, JUCE's `dsp::SIMDRegister<float>` becomes `__m256`, and the bundled chowdsp_utils
  converts it to `__m128`: `cannot convert ... __m256 to __m128`; the same class of problem
  should hit the other chowdsp/JUCE plugins of that age). ZynAddSubFX's Reverb is 9 % slower.
  At x86-64-v2 ChowCentaur builds and runs as before (1.00x).

On x86_64 several of the measured plugins (ZynAddSubFX, dragonfly-reverb) come from Arch's own
packages (arch-builds builds those recipes for aarch64/armv7h only), i.e. Arch's flags, whatever
ours are. A different baseline would only reach the packages we build.

## Assessment

**(a) Flags that change the CPU baseline** (`-march=x86-64-v2`/`-v3`, `-mcpu` on aarch64):
the only real gain (1.2-1.46x on the reverbs and string-machine, about 1.05x on ZynAddSubFX, none on
the JUCE plugin). The cost is that packages die with SIGILL on CPUs below the level: no error at
installation (CARCH stays `x86_64`), a crash when the plugin is loaded.

- x86-64-v2 (SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, CMPXCHG16B) leaves out Intel Core 2 and older,
  the netbook Atoms before Silvermont (until about 2013), AMD K8/K10 (Athlon 64, Phenom, Athlon
  II, until about 2012) and Bobcat (E-350). Everything Intel since Nehalem (2008) and AMD since
  Bulldozer and Jaguar (2011-2013) has it. RHEL 9 uses this baseline. For "zynthian on an
  older laptop" that's laptops from about 2010 on.
- x86-64-v3 (AVX, AVX2, FMA, BMI1/2, F16C, MOVBE) leaves out much more: every Intel CPU before
  Haswell (2013), and **Intel's Pentium/Celeron/Atom lines until about 2022** (Goldmont, Goldmont
  Plus and Jasper Lake, e.g. the Celeron N4000/N4120/J4105/N5105 of many cheap laptops and mini
  PCs, have no AVX; the N100 and other Alder Lake-N chips do), and AMD before Excavator (2015).
  CachyOS can require it because its installer picks the repositories per machine, and its pacman
  fork ([CachyOS/pacman](https://github.com/CachyOS/pacman), `config_add_architecture()`) expands
  `Architecture = auto` to the CPU's levels (`x86_64_v3`, ...), so v3 packages install only where
  the CPU supports them. Upstream pacman's `auto` is `uname -m`, so Arch would need `Architecture
  = x86_64 x86_64_v3` set by hand.
- aarch64: ALARM's `-march=armv8-a` already includes what made the x86 difference (NEON with
  IEEE semantics, FMA, `frint*`). Raspberry Pi 4 (Cortex-A72) and ODROID N2 (Cortex-A73 +
  A53) are armv8.0-a plus CRC; `-march=armv8-a+crc` would only help checksums. The Pi 5
  (Cortex-A76) is armv8.2-a (`dotprod`, `fp16`, LSE atomics), and requiring that would leave out
  the Pi 4. `-mtune=cortex-a72` changes no instructions (safe), but `-mtune`/`-mcpu=cortex-a72`
  measured no gain on kr106 (note in `pkgs/lv2/kr106-lv2/PKGBUILD`). Not worth it without a
  measurement on the hardware.

**(b) Free wins on the same baseline:** none worth a set-wide change.

- `-O3`: 0-6 % (above). About 20 of our plugins already get it from CMake `Release`. Adding it to
  a set does no harm, but it also does little.
- `-fno-semantic-interposition`: matters for shared libraries that call their own exported
  functions through the PLT. Our plugins export one symbol (`lv2_descriptor`,
  `-fvisibility=hidden` in DPF/JUCE), so there's nothing to gain there. For our few real
  libraries (libzyncoder, ...) it's not on a hot path. CachyOS doesn't use it either (Arch's
  python does, per package).
- Linker flags: ours are already Arch's (`-O1`, `--sort-common`, `--as-needed`,
  `-z pack-relative-relocs`, relro/now), same as CachyOS. mold only makes linking faster, not
  the code.
- LTO on aarch64: ALARM builds without it, and we do the same. Most of our DSP is one plugin
  `.so` built from a few translation units, and the JUCE plugins already add `-flto` themselves
  (`juce_recommended_lto_flags`, visible in the build log), so little is left to gain. It does
  carry a risk: the armv7 lto1 internal compiler error in chow-centaur. Not measured; not
  proposed.
- PGO/BOLT: per package with a training workload. CachyOS does it for compilers and
  interpreters, not for audio code. A plugin would need a representative training run per
  plugin; not worth it.

**(c) Math flags:** not set-wide. On x86_64/aarch64 they gave nothing measurable here. They
change results: `-ffast-math` implies `-ffinite-math-only`, which breaks NaN/Inf checks
(avldrums adds `-fno-finite-math-only` for that reason), and reassociation changes
rounding. Before GCC 13, a `-ffast-math` shared object also set FTZ/DAZ for the whole host
process through `crtfastmath.o`. Several upstreams choose for themselves: DPF `-ffast-math`,
avldrums, foo-yc20, kr106 `-ffp-contract=fast -fno-math-errno`. amyx' DSP forces strict FP on
purpose, and a set-wide flag would override what the authors decided. Where it pays (armv7 NEON,
or a plugin measured like kr106's 6 %), it belongs in that package's PKGBUILD with the
measurement in a comment, as nura-builds does.

**CachyOS' approach applied to us** (a second repository `[arch-builds-v3]` with
`arch=('x86_64_v3')` packages; Arch users would add `x86_64_v3` to pacman's `Architecture` by
hand, since only CachyOS' pacman detects it): no package crashes, and v3 machines get the
1.3-1.46x. The costs: twice the x86_64 CI builds and repository size, a v3
build fix for each plugin that breaks (ChowCentaur and probably its chowdsp siblings), and a
desktop zynthian rarely runs out of CPU on a machine new enough for v3. That's the case where
the gain matters least. Worth it later only if users of old-but-v3 machines report xruns.

## Proposal (not applied)

Nothing below is applied; `conf/makepkg-*.conf` and the sets stay as they are.

1. **Keep Arch's and ALARM's flags as the default** (docs/PLAN.md "CPU baseline" stands). Don't
   copy CachyOS' local `-march=native -O3` or its containers' `-O3`: measured 0-6 %.
2. **Optional, the user decides: x86-64-v2 for the DSP sets on x86_64.** About 1.2x on
   floor-heavy DSP (reverbs, delay lines, string-machine) for leaving out CPUs from before about
   2009-2011:

   ```sh
   # sets/plugins.sh and sets/engines.sh
   CFLAGS_x86_64="-march=x86-64-v2"   # appended after Arch's -march=x86-64; -mtune=generic stays
   ```

   `tools/ci-plan.py` includes the set's CFLAGS in the recipe hash, so every recipe in the set
   would be rebuilt. To go with it: a line in the README/desktop docs ("x86_64 packages need an
   x86-64-v2 CPU: Intel since 2008, AMD since 2011"), and possibly a check in zynthian's
   launcher that names the problem instead of a SIGILL (`grep -qw sse4_2 /proc/cpuinfo`).
   Before switching: build the whole set at v2 once (ChowCentaur builds at v2; the other
   recipes haven't been tried).
3. **Later, if wanted: an x86-64-v3 variant** the way CachyOS does it (a second repository or
   `x86_64_v3` packages), only for the plugins set, with the v3 build failures fixed or those
   packages left at the baseline. Not before a user needs it.
4. **Math flags stay per package**, with a measurement in a comment (kr106, avldrums,
   foo-yc20 as examples). No set-wide `-ffast-math`/`-funsafe-math-optimizations` on x86_64 or
   aarch64. armv7h, if it gets built, gets nura-builds' `-funsafe-math-optimizations -O3`
   (`CFLAGS_armv7h`), where it measurably pays.
5. **aarch64: nothing to change** until there's a measurement on a Pi 4 / N2.
   `-mtune=cortex-a72` (no ISA change) would be the first thing to try. LTO stays off, as in
   ALARM.

Reproducing the measurements:

```sh
tools/bench/flags-bench.sh setup
tools/bench/flags-bench.sh build pkgs/lv2/dragonfly-reverb-lv2        # all variants, or name some
tools/bench/flags-bench.sh run 7 5 urn:dragonfly:room > cache/bench/room.tsv
tools/bench/summarize.py cache/bench/room.tsv
tools/bench/flags-bench.sh stop
```
