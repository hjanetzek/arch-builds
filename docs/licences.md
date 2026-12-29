# Licences

What the packages' `license` fields say and why, for the recipes whose licence needed research
(iteration 10's open point: namcap's "Uncommon license identifiers ... require license files").
Researched 2026-12-04 from the source tarballs at the recipes' pinned commits, the upstream
repositories (GitHub's licence detection via `gh api repos/<owner>/<repo>`), and what Debian, Arch
and the AUR say for the same software.

Rules followed (Arch's package guidelines, namcap's licence check):
- SPDX identifiers; `LicenseRef-<name>` for anything else. A package that combines several
  licences lists each one as its own array entry (Arch's style: entries are ANDed); an `OR` stays one
  entry (`'GPL-3.0-only OR MIT'`, Monique).
- Licences in Arch's common list (`/usr/share/licenses/spdx/`, the `licenses` package: the GPL,
  LGPL, AGPL, MPL, Apache, BSL-1.0, CC-*, ...) need no file. Every other identifier (MIT, BSD-*,
  ISC, Zlib, OFL-1.1, 0BSD, LicenseRef-*) needs its text in `/usr/share/licenses/$pkgname/`, and
  namcap counts: a package with N such identifiers needs at least N files there.
- Where upstream ships no licence file but the licence is clear (file headers, repository
  metadata), the recipe installs a file with the text and where it comes from. Where the licence
  can't be determined, the field says `LicenseRef-unknown`, a file says so with the evidence, and
  nothing is made up.

## The packages

### foo-yc20-lv2: BSD-3-Clause

- `LICENSE` in zynthian's fork (https://github.com/zynthian/foo-yc20, from
  https://github.com/sampov2/foo-yc20): BSD-3-Clause, Sampo Savolainen; the source files carry the
  same notice. README's ChangeLog for 1.4.0: "Change license from GPL to New BSD".
- Debian's foo-yc20 is 1.3.0, before the change: GPL-3+
  (https://metadata.ftp-master.debian.org/changelogs/main/f/foo-yc20/unstable_copyright). The AUR's
  foo-yc20 says BSD.
- Compiled in: Faust 0.9.73's architecture headers (`faust/gui/UI.h`, `dsp.h`, `meta.h`):
  GPL-3.0-or-later with the Faust exception ("you may create a larger work that contains this FAUST
  architecture section and distribute that work under terms of your choice"), so they don't change
  the licence. The Cairo licences in the repository concern the GUI (not built).
- r2: installs `LICENSE`.

### granulator-lv2: unknown (unresolved)

- `granulator.dsp` (Mayank Sanganeria, 2012) from https://github.com/e7mac/faust-code: no LICENSE
  file, no `declare license` in the Faust code, GitHub detects none, the README says nothing. The
  repository's only pull request (#1, a third party's) doesn't touch licensing.
- The same file is in GRAME's online compiler catalogue
  (https://github.com/grame-cncm/onlinecompiler, `catalog/userEffects/src/Granulator.dsp`), also
  without a licence. MOD's modified version (https://github.com/pjotrompet/Freaked, repository
  GPL-2.0) has `doap:license <http://usefulinc.com/doap/licenses/gpl>` in its TTL, and pi-stomp's
  THIRD_PARTY_LICENSES.md copies that "GPL": a third party's statement, not the author's.
- The binary also contains Faust's LV2 architecture (`lv2.cpp`, Albert Gräf, LGPL-3.0-or-later)
  and Boost headers (BSL-1.0).
- r2: `license=('LicenseRef-unknown' 'LGPL-3.0-or-later' 'BSL-1.0')`, and
  `LicenseRef-unknown.txt` with this evidence in `/usr/share/licenses/granulator-lv2/`.
- **Proposal:** ask the author (GitHub e7mac) to add a licence (an issue on e7mac/faust-code; the
  user, not an agent, should open it). Until then the right to redistribute isn't established:
  either accept that for a package zynthian itself ships (ZynthianOS builds it with faust2lv2), or
  keep it out of the published repository (remove it from `sets/` and from
  `zynthian-lv2-plugins`' depends; zynthian's snapshots using it would miss the plugin).
- **Decision** (user, 2026-12-04): keep it published until the public announcement of these
  builds, then revisit (ask the author for a licence, or drop it).

### miniopl3-lv2: GPL-3.0-or-later (as a whole), from ISC, BSL-1.0, GPL-2.0-or-later, LGPL-2.1-or-later, MIT parts

- MiniOPL3's `LICENSE` (https://github.com/jpcima/miniopl3, GitHub: NOASSERTION): ISC, Jean Pierre
  Cimalando. But its plugin sources say `SPDX-License-Identifier: BSL-1.0`, and the plugin's
  `getLicense()` returns `https://spdx.org/licenses/BSL-1.0`: upstream contradicts itself, both are
  listed.
- DPF (https://github.com/DISTRHO/DPF at 4e180a7): ISC.
- libADLMIDI (https://github.com/Wohlstand/libADLMIDI at 75f2f1b; README "License": "in its parts
  LGPL 2.1+, GPL v2+, GPL v3+, and MIT"). The files compiled in (plugins/MiniOPL3/Makefile):
  `adlmidi*.cpp` GPL-3.0-or-later, `chips/dosbox/dbopl.cpp` (DOSBox) GPL-2.0-or-later,
  `chips/dosbox_opl3.cpp` LGPL-2.1-or-later, `wopl/wopl_file.c` MIT.
- So the binary is under the GPL-3.0-or-later; the old field (`ISC AND LGPL-2.1-or-later`)
  missed the GPL parts.
- The presets are generated from three banks in `thirdparty/banks`: "DMXOPL3 by Sneakernets"
  (https://github.com/sneakernets/DMXOPL: MIT) and "2op/4op by The Fat Man" (George Sanger's GM
  patches, distributed with libADLMIDI's and OPL3BankEditor's bank collections; no licence statement
  found). Instrument parameter sets, noted here, not in the field.
- r2: `license=('GPL-3.0-or-later' 'GPL-2.0-or-later' 'LGPL-2.1-or-later' 'ISC' 'BSL-1.0' 'MIT')`;
  installs MiniOPL3's LICENSE, DPF's LICENSE and the WOPL reader's MIT notice (its file header).

### regrader-lv2: MIT, ISC

- `LICENSE` of https://github.com/linuxmao-org/regrader-port (GitHub: MIT): MIT, Igor Zinken and
  Jean Pierre Cimalando; the original https://github.com/igorski/regrader is MIT too. The AUR's
  regrader.lv2-git says MIT. (Debian has no regrader source package.)
- DPF (4e180a7, compiled in): ISC.
- r2: `license=('MIT' 'ISC')`, installs both files.

### zynmi-lv2, zynmi-lv2-ui: MIT, GPL-3.0-or-later

- https://github.com/PatttF/zynMI (GitHub: "Other"; the source is gone from main). The recipe's
  three trees:
  - f09300b: `LICENSE` MIT ("Copyright (c) 2025 Mutated Instruments") with a note that the
    Mutable Instruments code is MIT; `mutated.cpp`, `mutated_ui.cpp` MIT headers;
    `mutated_sequences.cpp` GPL-3.0-or-later ("Copyright (C) 2025 ZynMI").
  - ecab611 (Chaos Engine): `marbles.cpp` etc. MIT headers ("Copyright (c) 2025 zynMI Project");
    `src/eurorack/stmlib/LICENSE` MIT.
  - the tag BraidsPlaitsMarbles (f42c531): `braids.cpp`, `plaits.cpp`, `marbles.cpp` without
    headers (the same files get the MIT header in ecab611); the eurorack code under
    `AudibleInstruments/eurorack` (Emilie Gillet, MIT: `AudibleInstruments/LICENSE-dist.txt`).
    AudibleInstruments' own `src/` (VCV Rack modules, GPL-3.0-or-later) is in the tree but not
    compiled.
- The UI adds Dear ImGui 1.92.5 (MIT, Omar Cornut); zynMI's copy lacks ImGui's LICENSE.txt
  (`imgui.cpp`: "See LICENSE.txt ... (standard MIT License)"): the recipe carries
  `LICENSE-dear-imgui`, the text from https://github.com/ocornut/imgui/blob/master/LICENSE.txt.
- r2: zynmi-lv2 `('MIT' 'GPL-3.0-or-later')`, zynmi-lv2-ui `('MIT')`; both install zynMI's
  LICENSE, LICENSE-eurorack, LICENSE-stmlib; -ui also LICENSE-dear-imgui.

### dusk-audio-lv2: GPL-3.0-or-later, ISC, MIT, OFL-1.1

- https://github.com/dusk-audio/dusk-audio-plugins (GitHub: GPL-3.0; README "License"; SPDX headers
  GPL-3.0-or-later). `plugins/shared-daf/THIRD_PARTY_LICENSES.md` lists what the DAF plugins
  contain: DAF (https://github.com/dusk-audio/DAF, Dusk's DPF fork) and pugl ISC, Dear ImGui MIT,
  and the Barlow Condensed font embedded in five editors, SIL OFL 1.1 (`OFL.txt` next to it). The
  headless Chord Analyzer: GPL-3.0-or-later plus the LV2 headers (ISC; its own
  THIRD_PARTY_LICENSES.md).
- r3: `license=('GPL-3.0-or-later' 'ISC' 'MIT' 'OFL-1.1')`; installs both THIRD_PARTY_LICENSES.md,
  DAF's LICENSE, Dear ImGui's LICENSE.txt and the font's OFL.txt.

### fluidplug-lv2: LGPL-2.0-or-later; fluidplug-lv2-data: MIT, CC-BY-SA-3.0, GPL-2.0-or-later

- The plugin code (`source/FluidPlug.c`, `Exporter.c`, Filipe Coelho): "GNU Library General Public
  License ... either version 2 of the License, or (at your option) any later version" =
  LGPL-2.0-or-later (the TTLs say `doap:license "LGPL"`). The old field said GPL-2.0-or-later.
  falkTX's repository moved to codeberg.org/falkTX/FluidPlug; MOD's copy is
  https://github.com/mod-audio/FluidPlug; zynthian's fork comes from
  https://github.com/ninodewit/FluidPlug.
- The SoundFonts: falkTX's Makefile downloads them from
  https://download.linuxaudio.org/musical-instrument-libraries/sf2/; zynthian's fork contains
  them. Their SoundFont INFO chunks (read with a small RIFF parser) name author and licence:
  - the 17 `Fluid*.sf2`: Fluid R3 GM (Frank Wen), split by family (linuxaudio.org's
    `fluidr3-splitted`). **MIT**: Debian's fluid-soundfont
    (https://metadata.ftp-master.debian.org/changelogs/main/f/fluid-soundfont/unstable_copyright:
    Frank Wen and Toby Smithe, MIT) and Arch's soundfont-fluid (`custom:MIT`). Their INFO comment
    still says "DO NOT REDISTRIBUTE ANY OF THESE SAMPLES", a leftover from before the MIT release
    that Debian and Arch also ship.
  - `AVL_Drumkits_Perc`, `Black_Pearl_4A/4B/5`, `Red_Zeppelin_4/5`: AVL Drumkits 1.1 (Glen
    MacArthur, http://www.bandshed.net/avldrumkits/). **CC-BY-SA-3.0** with an exception (music made
    with them can be licensed freely; forks of the library need another name): INFO `ICOP`
    "CC-BY-SA 3.0" and the bundles' `License.pdf`; Debian's avldrums.lv2 copyright says
    CC-BY-SA-3.0 for the same kits.
  - `AirFont320`: "Airfont 320" (Milton Paredes, 2005, for Musix GNU+Linux).
    **GPL-2.0-or-later**: the bundle's README and linuxaudio.org's `airfont_a340u` archive ("Released
    under GNU GPL v2"), the SoundFont's comment gives the full "version 2 ... or any later" notice.
  - The AUR's fluidplug-git says `CCPL` (too vague).
- r2: the main package `('LGPL-2.0-or-later')`, -data `('MIT' 'CC-BY-SA-3.0'
  'GPL-2.0-or-later')`, with SOUNDFONTS.txt (the list above), LICENSE-FluidR3_GM (MIT, holders as
  in Debian) and LICENSE-AVL-Drumkits (the License.pdf's text) from the recipe directory.

### pd-cyclone: BSD-3-Clause, GPL-2.0-or-later

- `LICENSE.txt` (https://github.com/porres/pd-cyclone, GitHub: BSD-3-Clause): BSD-3-Clause.
  `cyclone_objects/binaries/control/listfunnel.c` comes from maxlib (Olaf Matthes):
  GPL-2.0-or-later, and it is built (`listfunnel.class.sources`). The UTF-8 routines (Jeff
  Bezanson) and pd-lib-builder are public domain.
- Debian's pd-cyclone copyright says exactly that
  (https://metadata.ftp-master.debian.org/changelogs/main/p/pd-cyclone/unstable_copyright).
- r2: `license=('BSD-3-Clause' 'GPL-2.0-or-later')`, installs LICENSE.txt (pd-lib-builder also puts
  it into the library directory).

### pd-plaits: MIT, unknown (unresolved)

- https://github.com/jnonis/pd-plaits: no LICENSE, GitHub detects none, no issue about it. The
  wrapper `plts~.cpp` has only Xcode's template line "Copyright © 2019 jnonis. All rights
  reserved." The Plaits and stmlib code it compiles is Mutable Instruments' (MIT, the file headers:
  "Copyright 2016 Olivier Gillet ... Permission is hereby granted ...";
  https://github.com/pichenettes/eurorack).
- r2: `license=('MIT' 'LicenseRef-unknown')`; installs the MIT notice taken from a source header
  (LICENSE-MutableInstruments) and LicenseRef-unknown.txt with this evidence.
- **Proposal:** the author, Javier Nonis, is a zynthian developer (jnonis: zynthian-ui,
  zynthian-sys, MiniDexed); ask him (the user, not an agent) to add a licence to pd-plaits, most
  likely MIT like the code it wraps. Until then the same choice as granulator-lv2 (keeping it out
  of the published repository would mean dropping it from `zynthian-puredata`'s depends: the
  WeaveZyn patch would miss plts~).
- **Decision** (user, 2026-12-04): keep it published until the public announcement of these
  builds, then revisit (ask the author for a licence, or drop it).

### pd-tb-peakcomp: MIT

- `LICENSE` of https://github.com/twobigears/tb_peakcomp (GitHub: MIT) and the source header: MIT,
  Two Big Ears. r2: installs it.

### lv2-examples: ISC

- lv2 1.18.10's `COPYING` (ISC); eg-sampler's files `SPDX-License-Identifier: ISC`, `.reuse/dep5`
  gives `click.wav` ISC too; Arch's lv2 says ISC. r2: installs COPYING.

## Result

Built and published in run 47345508268
(https://github.com/hjanetzek/arch-builds/actions/runs/47345508268): all 13 x86_64 and 15 aarch64
packages built; namcap reports no licence errors for any of them.

## Other recipes (the general check)

All `license` fields were read (2026-12-04) and compared with namcap's licence errors in the CI
logs of runs 47126424295 to 47322362824 (`namcap: ... E: Uncommon license identifiers`). No
Alpine-only identifiers were left from the conversion (all SPDX). Fixed besides the list above:

- **dpf-plugins-lv2** (aarch64/armv7h only, so it appeared in no x86_64 log): namcap wanted the ISC
  text. The field now follows Arch's dpf-plugins (`GPL-2.0-or-later GPL-3.0-or-later ISC
  LGPL-3.0-only MIT`; DPF-Plugins' LICENSE lists the licence per plugin: DPF and Kars ISC, the ndc
  Plugs MIT, the Mini-Series and Max-Gen LGPL-3.0, MVerb GPL-3.0, Nekobi GPL-2.0). r2 installs the
  top-level LICENSE, DPF's and each built plugin's LICENSE.
- **avldrums.lv2** (aarch64/armv7h): said CC-BY-SA-4.0 for the samples; the kits' `sf2/README` and
  Debian's avldrums.lv2 copyright
  (https://metadata.ftp-master.debian.org/changelogs/main/a/avldrums.lv2/unstable_copyright) say
  CC-BY-SA-3.0 (with the AVL exception). r2: `('GPL-2.0-or-later' 'CC-BY-SA-3.0')`, installs the
  README (its attribution clause asks to keep it).

Already fine: the CHOW plugins, Monique, amyx-bazzline-lv2 (fixed in ce397b6), aether-lv2,
amyboard-usbif (now amyx-usbif), ratatouille-lv2, pd-clocker, pd-ggee, pd-osc, linuxsampler, armadillo,
python-pyalsaaudio, zynthian-jalv (files installed); everything under the GPL/LGPL/BSL-1.0 (common
licences). Not changed: hello-arch-builds and hello-arch-builds-dep (0BSD without a file: test
packages, in no set and not published).

### microdexed-touch: GPL-3.0-or-later, Apache-2.0, MIT (LicenseRef-FatFs until r121)

- mdt's README: "MicroDexed-touch (GPL-3.0), Circle (GPL-3.0), the Teensy Audio library (MIT),
  Synth_Dexed and others"; MicroDexed-touch/readme.md: GPL v3, msfa stays Apache 2.0
  (`LICENSE-GPL3.txt`, `LICENSE-APACHE2.txt`); Circle's LICENSE: GPL-3.0 (its sources say "or any
  later version"). nura-builds' recipe says GPL-3.0-or-later only.
- Compiled in with their own notices: teensy-audio (MIT with PJRC's funding notice, the header of
  `Audio.h`; no LICENSE file), arduino_midi_library (MIT, `LICENSE`), Circle's `addon/fatfs`
  (ChaN's FatFs licence, 1-clause BSD in effect, but its own wording: `LicenseRef-FatFs`).
- r121: installs MIT-teensy-audio (the header), MIT-arduino_midi_library, LicenseRef-FatFs.
- From mdt 848ac000 (r122) the Linux build doesn't use Circle (its SD card is a directory, not a
  FAT image: no FatFs compiled in): LicenseRef-FatFs and its file are gone, the licence is
  GPL-3.0-or-later, Apache-2.0, MIT (mdt's port/packaging/arch/PKGBUILD).

### mi-ugens: GPL-3.0-or-later, MIT, BSD-2-Clause

- v7b1/mi-UGens: the ports (projects/, sc/) GPL-3.0 "or (at your option) any later version" (the
  sources' headers; `gpl-3.0.md`); eurorack/ (Émilie Gillet's Mutable Instruments code, vendored)
  MIT (`eurorack/LICENSE.txt`); the libsamplerate submodule, linked into MiBraids, BSD-2-Clause
  (`COPYING`). Installs MIT-eurorack and BSD-2-Clause-libsamplerate.

### supercollider-ptr-plugins: GPL-3.0-only

- robbielyman/FormantTriPTR (v0.3), pulseptr (8c8d917a), triangleptr (v0.2): each `LICENSE` is the
  GPLv3 text; the sources' headers name only the author, the READMEs no licence, nothing says "or
  any later version": GPL-3.0-only. GPL-3.0 is in Arch's common licences: no text installed.
