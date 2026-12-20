# nura-builds' recipes and Arch Linux

Which of nura-builds' plugin, engine, Pure Data and zynthian recipes (`aports/lv2`,
`aports/engines`, `aports/pd`, `aports/zynthian-jalv`, `aports/zynthian`: 107 recipes) Arch's
official repositories already have, which only the AUR has, and which arch-builds converts.
Surveyed 2026-12-03 (nura-builds at `95b8ef1`) with `tools/arch-lookup.py` (raw results:
`cache/arch-lookup.tsv`, not committed): archlinux.org's package search JSON for the name, the name
without `-lv2`, with `.lv2`, with an `lv2-` prefix and known upstream names, a keyword search where
none matched, and the AUR RPC; one request at a time. Every match was then checked by hand
(Arch's file lists with `pacman -Fl` in a container, the recipes' comments and patches): several
name matches are other software (`helm` is the Kubernetes tool, `ams` Alsa Modular Synth, `caps`
and `swh-plugins` are LADSPA, `dexed` is asb2m10's JUCE Dexed without LV2).

Not surveyed: `aports/zynthian-upstream` (zynthian-ui variants), `aports/base`, `aports/qt6`,
`aports/pyside6`, `aports/mesa`, `aports/kernel` (PLAN.md: not needed or later phases).

## Summary

| | Recipes |
|---|---|
| In Arch's repositories, use Arch's package | **21** |
| In Arch's repositories, but convert (a nura-builds patch that matters, or not the same plugin) | **10** |
| AUR only (convert; the AUR's PKGBUILD as a reference, never a dependency) | **15** |
| Convert: in neither | **44** (31 LV2, 13 Pure Data externals) |
| zynthian's and nura-builds' own recipes (convert) | **16** |
| Not a converted package (the postmarketOS kiosk: our session package, phase 2) | **1** |

So 31 recipes are in Arch (the plan's estimate was 26), of which 21 can be used as they are, and
**85 recipes are to convert** (10 + 15 + 44 + 16; five of them are done: iteration 2).

Things to know when using Arch's packages:
- Arch's plugin packages include their GUIs (GTK, X11, OpenGL dependencies); nura-builds builds
  DSP only. That's more to install on a headless device, not a functional difference.
- Arch's x86_64 builds are fine where nura-builds' patches are ARM speedups (kr106, zynaddsubfx);
  for aarch64/armv7h arch-builds builds its own with the patches. Those two are counted under
  "convert" above.
- Arch Linux ARM's versions of these packages may lag behind Arch's (PLAN.md, risks).
- zynthian-ui's runtime dependencies (`aports/zynthian/zynthian-ui` depends, through
  `tools/depmap.tsv`): all in Arch's repositories except `python-pyalsaaudio` and
  `sooperlooper` (AUR only, below), as the plan said. `python-pyalsaaudio` has no nura-builds
  recipe (Alpine packages it): arch-builds needs a new PKGBUILD for it (the AUR's as a
  reference). `py3-lilv` is Arch's `python-lilv`, not
  `lilv`; `lv2ls`/`lv2info` are in `lilv-tools`.
- No Pure Data external from nura-builds is in Arch or the AUR (the AUR has other ones: pd-else,
  pd-lua, ...). Arch's `pd` has the vanilla `extra/` objects.

## Use Arch's package (21)

| Recipe | Group | nura-builds | Arch / AUR | Notes |
|---|---|---|---|---|
| `aida-x-lv2` | lv2 | 1.1.0-r0 | `extra/aida-x-lv2` 1.1.0-2 | same version; Arch's includes the GUI (X11/OpenGL) |
| `artyfx-lv2` | lv2 | 1.3.1_git20260615-r0 | `extra/artyfx` 1.3.1-5 | release 1.3.1 (nura-builds: a 2026-06 snapshot, without GUI and SSE flags) |
| `avldrums-lv2` | lv2 | 0.7.6-r2 | `extra/avldrums.lv2` 0.7.6-1 | same version; with the OpenGL GUI |
| `dpf-plugins-lv2` | lv2 | 1.7-r0 | `extra/dpf-plugins-lv2` 1.7-3 | same version; with GUIs |
| `dragonfly-reverb-lv2` | lv2 | 3.2.10-r0 | `extra/dragonfly-reverb-lv2` 3.2.10-5 | same version; with GUIs |
| `eq10q-lv2` | lv2 | 2.2-r0 | `extra/eq10q` 2.2-8 | same version; nura-builds' patches are Debian's (prefix, flags, pow10, CMake 4, no GUI); Arch's has the GTK GUI |
| `geonkick-lv2` | lv2 | 3.9.1-r0 | `extra/geonkick-lv2` 3.9.0-1 | 3.9.0 (nura-builds 3.9.1) |
| `guitarix-lv2` | lv2 | 0.47.0-r1 | `extra/guitarix` 0.47.0-5 | the LV2 plugins are in `guitarix` (with the GTK program and its dependencies) |
| `gxplugins-lv2` | lv2 | 1.0-r1 | `extra/gxplugins.lv2` 1.0-3 | same version; with GUIs |
| `infamous-lv2` | lv2 | 0.3.2-r0 | `extra/infamousplugins` 0.3.2-2 | same version |
| `jc303-lv2` | lv2 | 0.14.0-r0 | `extra/jc303-lv2` 0.14.1-1 | 0.14.1 (newer than nura-builds' 0.14.0) |
| `odin2-lv2` | lv2 | 2.4.1-r0 | `extra/odin2-synthesizer-lv2` 2.4.1-2 | same version (split package `odin2-synthesizer-lv2`) |
| `padthv1-lv2` | lv2 | 1.5.2-r0 | `extra/padthv1-lv2` 1.5.2-1 | same version |
| `qmidiarp-lv2` | lv2 | 0.7.5-r0 | `extra/qmidiarp-lv2` 0.7.5-1 | same version |
| `samplv1-lv2` | lv2 | 1.5.2-r0 | `extra/samplv1-lv2` 1.5.2-1 | same version |
| `synthv1-lv2` | lv2 | 1.5.2-r0 | `extra/synthv1-lv2` 1.5.2-1 | same version |
| `fluid-soundfont` | engines | 3.1-r0 | `extra/soundfont-fluid` 3.1-5 | Arch installs `/usr/share/soundfonts/FluidR3_GM.sf2` (nura-builds: `/usr/share/sounds/sf2`): zynthian-data's links must point there |
| `libgig` | engines | 4.6.1-r0 | `extra/libgig` 4.6.0-1 | 4.6.0 (nura-builds 4.6.1) |
| `rt-tests` | engines | 2.11-r1 | `extra/rt-tests` 2.11-1 | same version; nura-builds' patch is musl-only |
| `setbfree` | engines | 0.8.17-r0 | `extra/setbfree + setbfree-lv2` 0.8.17-1 | same version; nura-builds drops the SSE flags and the OpenGL UI |
| `puredata` | pd | 0.57.0-r0 | `extra/pd` 0.57.0-1 | same version (Arch's name `pd`; the zynthian engine runs `pd -nogui -jack -alsamidi`); check that the externals' `/usr/lib/pd/extra` layout matches |

## In Arch, but convert (10)

| Recipe | Group | nura-builds | Arch / AUR | Notes |
|---|---|---|---|---|
| `dexed-lv2` | lv2 | 0_git20221116-r1 | `extra/dexed` 1.0.1-2 | Arch's is asb2m10's JUCE Dexed (CLAP/VST3/standalone, no LV2); zynthian uses dcoredump's dexed.lv2. `run-buffer-overflow.patch` matters (heap corruption with periods > 256) |
| `distrho-ports-lv2` | lv2 | 0_git20250914-r5 | `extra/distrho-ports-lv2` 2021.03.15-4 | Arch: the 2021.03.15 release; nura-builds: master (compiler fixes) + `juce5-lv2-message-thread-exit.patch` (JUCE's message thread at plugin unload: matters when zynthian removes chains) |
| `fabla-lv2` | lv2 | 1.4.0_git20251102-r0 | `extra/fabla` 1.4-4 | Arch: OpenAV's 1.4; nura-builds: zynthian's fork (openAV-Fabla), as ZynthianOS |
| `kr106-lv2` | lv2 | 2.5.13-r1 | `extra/ultramaster-kr106-lv2` 2.5.13-1 | same version (found by keyword); nura-builds' four DSP speedups (fewer divisions, precomputed coefficients, idle voices, wavetable init) matter on ARM; Arch's is fine on x86_64; patches: `0001-vcf-fewer-divisions.patch`, `0002-voice-precomputed-coefficients.patch`, `0003-skip-idle-voices.patch`, `0004-wavetable-init-recurrence.patch` |
| `surge-xt-lv2` | lv2 | 1.3.4-r3 | `extra/surge-xt` 1.3.4-7 | Arch builds CLAP, VST3 and standalone, no LV2 |
| `vaporizer2-lv2` | lv2 | 3.5.0_git20240914-r1 | `extra/vaporizer2-lv2` 3.5.0-2 | same release; nura-builds' fix matters on Arch: processBlock() dereferenced an empty `std::optional` playhead position, an abort with `_GLIBCXX_ASSERTIONS`, which Arch's CXXFLAGS have (check whether Arch's package carries it) |
| `aeolus` | engines | 0.10.4_git20240522-r0 | `extra/aeolus` 0.10.4-4 | Arch: Fons Adriaensen's upstream; zynthian uses its fork (with clthreads/clxclient), + `mlock-memlock-limit.patch` (mlockall crashed libpipewire under a memlock limit) |
| `linuxsampler` | engines | 2.5.0-r3 | `extra/linuxsampler` 2.5.0-1 | same version; the two thread patches fix bugs musl exposes (glibc tolerates them), but `jack-port-rename.patch` matters with PipeWire's JACK: `jack_port_set_name()` succeeds without renaming, zynthian's routing doesn't find the outputs |
| `zynaddsubfx` | engines | 3.0.6-r1 | `extra/zynaddsubfx` 3.0.6-7 | same version; `watchpoint-skip-empty.patch` matters on ARM (10 % of a playing ZynAddSubFX on a Cortex-A7); Arch's is fine on x86_64 |
| `zynthian-jalv` | zynthian-jalv | 1.12.1_git20261128-r0 | `extra/jalv` 1.10.0-1 | Arch: jalv 1.10.0; zynthian needs its fork (branch asyncli) installed as `/usr/lib/zynthian/bin/jalv`: with stock jalv a chain load waits forever |

## AUR only: convert (AUR as reference) (15)

| Recipe | Group | nura-builds | Arch / AUR | Notes |
|---|---|---|---|---|
| `abgate-lv2` | lv2 | 1.2.0_git20210810-r0 | AUR: abgate.lv2 1.2.0-1 | AUR `abgate.lv2` |
| `aether-lv2` | lv2 | 1.2.1-r0 | AUR: aether 4.33.0-1; aether.lv2 1.2.1-2 | AUR `aether.lv2` |
| `ams-lv2` | lv2 | 1.2.2-r2 | AUR: ams-lv2 1.2.2-4 | Arch's `ams` is Alsa Modular Synth (the program), not the LV2 port; AUR `ams-lv2` |
| `cloudreverb-lv2` | lv2 | 0.5-r0 | AUR: cloudreverb 0.5-1 | AUR `cloudreverb` |
| `foo-yc20-lv2` | lv2 | 0_git20181025-r0 | AUR: foo-yc20 1.3.0-2 | AUR `foo-yc20` 1.3.0 (nura-builds: a 2018 snapshot) |
| `helm-lv2` | lv2 | 0.9.0-r2 | AUR: helm-synth 0.9.0-11 | Arch's `helm` is the Kubernetes tool; AUR `helm-synth`. nura-builds' patches matter: message-thread exit, equal chunks (9x CPU per sample on a Cortex-A7) |
| `invada-lv2` | lv2 | 1.2.0-r0 | AUR: invada-studio-plugins-lv2 1.2.0-7 | AUR `invada-studio-plugins-lv2` |
| `monique-lv2` | lv2 | 0_git20240730-r1 | AUR: monique 0.8.3-1 | AUR `monique`; nura-builds' `headless-no-display.patch` matters (JUCE's LV2 helper creates the editor at build time) |
| `neural-amp-modeler-lv2` | lv2 | 0.2.3-r0 | AUR: neural-amp-modeler-lv2 0.2.3-1 | AUR, same version |
| `ratatouille-lv2` | lv2 | 0.9.12-r0 | AUR: ratatouille-lv2 0.9.12-1; ratatouille 0.9.12-1 | AUR, same version |
| `ripplerx-lv2` | lv2 | 1.5.19-r0 | AUR: ripplerx-lv2 1.5.20-1; ripplerx 1.5.20-1 | AUR 1.5.20 |
| `string-machine-lv2` | lv2 | 0_git20220219-r2 | AUR: string-machine 0.1.0-4 | AUR `string-machine`; converted in iteration 2 (`bbd-line-clear-used-terms.patch`: 13 % on a Cortex-A7) |
| `triceratops-lv2` | lv2 | 0_git20261025-r0 | AUR: triceratops 0.5.0-2 | AUR `triceratops` |
| `ykchorus-lv2` | lv2 | 0_git20240527-r0 | AUR: ykchorus 0.2.4-3 | AUR `ykchorus` |
| `sooperlooper` | engines | 1.7.9-r0 | AUR: sooperlooper 1.7.9-1 | AUR `sooperlooper` (zynthian-ui depends on it); nura-builds carries Debian's patches (liblo API, no dmalloc, missing ALSA sequencer) |

## Convert (not in Arch or the AUR) (44)

| Recipe | Group | nura-builds | Arch / AUR | Notes |
|---|---|---|---|---|
| `bolliedelay-lv2` | lv2 | 0_git20170613-r0 |  |  |
| `byod-lv2` | lv2 | 1.3.0-r0 |  |  |
| `chow-centaur-lv2` | lv2 | 1.4.0-r0 |  |  |
| `chow-kick-lv2` | lv2 | 1.2.0-r0 |  |  |
| `chow-matrix-lv2` | lv2 | 1.3.0-r0 |  |  |
| `chow-multitool-lv2` | lv2 | 1.1.0-r0 |  |  |
| `chow-phaser-lv2` | lv2 | 1.1.1_git20220223-r0 |  |  |
| `chow-tape-model-lv2` | lv2 | 2.11.4-r0 |  |  |
| `dusk-audio-juce-lv2` | lv2 | 0_git20261108-r0 |  |  |
| `dusk-audio-lv2` | lv2 | 0_git20261108-r0 |  |  |
| `fluidplug-lv2` | lv2 | 0_git20210207-r4 |  |  |
| `gearmulator-lv2` | lv2 | 2.2.27-r0 |  |  |
| `granulator-lv2` | lv2 | 1.0_git20121217-r0 |  |  |
| `gula-plugins-lv2` | lv2 | 0_git20220207-r0 |  |  |
| `jv880-lv2` | lv2 | 1.0.1_git20260904-r0 |  |  |
| `lv2-examples` | lv2 | 1.18.10-r1 |  | Arch's `lv2` ships the specification bundles, `lv2-example-plugins` five of the examples (not eg-sampler, eg-scope); this is eg-sampler |
| `miniopl3-lv2` | lv2 | 0_git20200111-r0 |  |  |
| `mod-arpeggiator-lv2` | lv2 | 0_git20211109-r0 |  | `midibuffer-by-reference.patch`: a 150 KB copy on the audio thread's stack per run() (musl's 128 KB stacks crashed; still a needless copy on glibc) |
| `mod-caps-lv2` | lv2 | 0.9.26_git20200530-r0 |  | Arch's `caps` is the LADSPA suite, not MOD's LV2 port |
| `mod-distortion-lv2` | lv2 | 0_git20191001-r0 |  |  |
| `mod-mda-lv2` | lv2 | 1.1.0_git20230925-r0 |  | Arch's `mda.lv2` is drobilla's, other URIs (both can be installed); zynthian uses MOD's |
| `mod-pitchshifter-lv2` | lv2 | 0_git20261016-r0 |  |  |
| `mod-tap-lv2` | lv2 | 0_git20180221-r0 |  |  |
| `mod-utilities-lv2` | lv2 | 0_git20261016-r0 |  |  |
| `plugdata` | lv2 | 0.9.4_git20261103-r0 |  | `keyboard-layout-eof.patch`; not in zynthian's config |
| `punk-console-lv2` | lv2 | 0_git20170321-r0 |  |  |
| `regrader-lv2` | lv2 | 0_git20200616-r0 |  |  |
| `roboverb-lv2` | lv2 | 1.1.0_git20251217-r0 |  |  |
| `shiro-lv2` | lv2 | 0_git20201109-r1 |  |  |
| `swh-lv2` | lv2 | 1.0.16_git20261021-r1 |  | Arch's `swh-plugins` is the LADSPA version |
| `talentedhack-lv2` | lv2 | 1.92_git20220214-r0 |  |  |
| `pd-abl-link` | pd | 0.6-r0 |  |  |
| `pd-clocker` | pd | 0_git20230601-r0 |  |  |
| `pd-cyclone` | pd | 0.9.5-r0 |  |  |
| `pd-freeverb` | pd | 1.3.0-r0 |  |  |
| `pd-ggee` | pd | 0.28-r0 |  |  |
| `pd-grids` | pd | 0_git20171023-r0 |  |  |
| `pd-hcs` | pd | 0.2.1-r0 |  |  |
| `pd-iemlib` | pd | 1.22.3-r1 |  |  |
| `pd-midifile` | pd | 0.4.4-r0 |  |  |
| `pd-osc` | pd | 0.3.1-r0 |  |  |
| `pd-plaits` | pd | 0_git20190526-r0 |  |  |
| `pd-tb-peakcomp` | pd | 1.0_git20131022-r0 |  |  |
| `pd-unauthorized` | pd | 0.1-r0 |  |  |

## zynthian / nura-builds' own: convert (16)

| Recipe | Group | nura-builds | Arch / AUR | Notes |
|---|---|---|---|---|
| `amyx-bazzline-lv2` | lv2 | 0.3_git20261203-r0 |  | licence LXR02 Open-Source (non-commercial): LicenseRef + licence file |
| `amyx-usbif` | lv2 | 0.5.0_git20261203-r3 |  | converted in iteration 2 (as `amyboard-usbif`; renamed 2026-12-20, `amyboard-dsp-lv2` → `amyx-dsp-lv2`) |
| `edrumsynth-lv2` | lv2 | 0.3.2-r0 |  | converted in iterations 1-2 |
| `mdt-va-lv2` | lv2 | 0.0.1_git20261123-r0 |  | converted in iteration 2 |
| `mimid-lv2` | lv2 | 0_git20260918-r2 |  |  |
| `zynmi-lv2` | lv2 | 0_git20251122-r0 |  |  |
| `zynthian-lv2-plugins` | lv2 | 1-r27 |  | meta package (iteration 10): its depends point at Arch's packages where we use them (calf, guitarix, gxplugins.lv2, infamousplugins, mda.lv2, odin2-synthesizer-lv2, x42-plugins-lv2, amsynth-lv2 / on ALARM amsynth), plus `lv2-example-plugins` (Arch splits the examples out of lv2) |
| `drivenbymoss` | engines | 26.1.0_p20261126114152-r0 |  | built from a checkout in nura-builds (iteration 5) |
| `microdexed-touch` | engines | 2.0.13_git20261127-r119 |  |  |
| `zynthian-puredata` | pd | 1-r0 |  | meta package for the externals |
| `zyncoder` | zynthian | 2610_git20261102-r2 |  | iteration 5 |
| `zyncoder-hw` | zynthian | 2610_git20261110-r0 |  | iteration 5 (hardware variant) |
| `zynthian-data` | zynthian | 2610_git20261030-r5 |  | iteration 5 (330 MB) |
| `zynthian-hw` | zynthian | 1-r8 |  | hardware support files |
| `zynthian-sys-config` | zynthian | 2610_git20261030-r6 |  | converted in iteration 2 |
| `zynthian-ui` | zynthian | 2610_git20261102-r4 |  | iteration 5 |

## Not as a converted package (1)

| Recipe | Group | nura-builds | Arch / AUR | Notes |
|---|---|---|---|---|
| `postmarketos-ui-zynthian` | zynthian | 1-r29 |  | the kiosk/session: our own session package (phase 2) |

## The converter's to-do list

The "convert" rows above, in the order iteration 5 and the plugin sets need them: first
zynthian's own and its runtime dependencies (`zynthian-jalv`, `zyncoder`, `zynthian-data`,
`zynthian-ui`, `python-pyalsaaudio`, `sooperlooper`, `zynthian-puredata` and the Pd externals,
`zynthian-lv2-plugins`), then the plugins zynthian enables by default, then the rest.
Done in iteration 5 (2026-12-03): `zynthian-jalv`, `python-pyalsaaudio` (new, the AUR's as the
reference), `sooperlooper`, `zyncoder`, `zynthian-data` (with `zynthian-help` and
`zynthian-soundfont-fluid`: the FluidR3 links to Arch's `soundfont-fluid`), `zynthian-ui`,
`zynthian-webconf`, `zynthian-packages`, `drivenbymoss`; zynthian-ui's engines from Arch
(fluidsynth, setbfree-standalone, zynaddsubfx, sfizz-standalone, pd, linuxsampler, aeolus) are
optional dependencies until the converted ones with nura-builds' patches exist. Before
converting one, check its row: for "In Arch, but convert" ones, compare with Arch's PKGBUILD
(`pkgctl repo clone` or the GitLab packaging repository) and keep only what differs.

## Arch Linux ARM (aarch64) lacks some of Arch's packages

Checked 2026-12-04 (`pacman -Si` in the ALARM container). Of the "use Arch's package" rows above,
Arch Linux ARM has aida-x-lv2, guitarix, gxplugins.lv2, infamousplugins, jc303-lv2,
odin2-synthesizer-lv2, padthv1-lv2, qmidiarp-lv2, samplv1-lv2, synthv1-lv2 (1.5.0), soundfont-fluid,
libgig, setbfree(-lv2/-standalone), pd; also calf, x42-plugins-lv2, mda.lv2, faust,
sfizz-standalone, fluidsynth, zynaddsubfx, aeolus. It lacks:

| Package | arch-builds |
|---|---|
| dpf-plugins-lv2, dragonfly-reverb-lv2, eq10q, artyfx, zam-plugins-lv2 | built for aarch64 under Arch's name (iteration 7) |
| linuxsampler, clthreads, clxclient | built for both / for aarch64 (iteration 7) |
| avldrums.lv2, geonkick-lv2 (nura-builds' recipes), rt-tests (Arch's PKGBUILD) | built for aarch64 under Arch's names (iteration 10) |
| armadillo (mod-pitchshifter-lv2 needs it) | Arch's PKGBUILD without the Intel MKL split, `pkgs/libs/armadillo`, set `libs` (iteration 10) |
| amsynth-lv2 | Arch Linux ARM has only the unsplit `amsynth` 1.8.0, which depends on gtk2, which it no longer has (not installable): Arch's PKGBUILD (2.0.1, split) built for aarch64 without the man page (no pandoc), `pkgs/lv2/amsynth` (iteration 10) |
| lv2-example-plugins | Arch Linux ARM has it (Arch's lv2 split: eg-amp, eg-fifths, eg-metro, eg-midigate, eg-params; eg-sampler is our lv2-examples) |

zita-convolver and dssi, missing at the first check, are in Arch Linux ARM now (2026-12-04,
zita-convolver 4.0.3-6, dssi 1.1.1-14); zam-plugins and linuxsampler for aarch64 still build
without them (unchanged recipes).
