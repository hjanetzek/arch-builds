# Engines that aren't nura-builds conversions

## MicroDexed-touch (pkgs/engines/microdexed-touch)

MicroDexed-touch (MDT, a Teensy 4.1 synthesizer and groovebox) as a Linux program: the desktop
build of github.com/hjanetzek/mdt's Circle/Linux port (`port/host`). One SDL2 window (480x320,
scaled) or MDT's own DRM display (`--display drm`, for phones without a GPU driver: hermes), audio
through JACK (its client `microdexed-touch`, `out_l`/`out_r` connected to the playback ports) or
SDL2, MIDI and HID controllers through the ALSA sequencer and hidraw, a UDP control port on
127.0.0.1:5000. Copied from nura-builds' `aports/engines/microdexed-touch` (r121), which follows
mdt's own `port/packaging/alpine/APKBUILD`.

**Sources:** mdt main at `_mdt` and its submodules as GitHub archives at the commits mdt records:
teensy-audio (hjanetzek), arduino_midi_library (FortySevenEffects), Circle (hjanetzek/circle, the
commit circle-stdlib records as libs/circle); `prepare()` puts them where the submodules are, in
`$srcdir/mdt`. `tools/mdt-recipe.sh SHA` updates all four, the checksums and the version
(ci.md "MicroDexed-touch").

**What the package has:** `/usr/lib/microdexed-touch/mdt`; `/usr/bin/microdexed-touch` (mdt's
launcher `port/packaging/alpine/microdexed-touch.sh`, POSIX sh, with the binary's path changed
from Alpine's /usr/libexec): on the first start it makes the SD card image
`${XDG_DATA_HOME:-~/.local/share}/microdexed-touch/sd.img` (a 2 GB sparse FAT32 file:
`truncate`, `mkfs.fat`, `mcopy` of `/usr/share/microdexed-touch/SD`; MDT refuses cards under
1 GB), and when the package's sample rate (`/usr/share/microdexed-touch/sample-rate`, 48000)
differs from the image's (`sd.img.rate`) it copies the package's samples over. The SD content is
resampled to the build's rate at build time (`port/tools/sdcontent.py --resampler sox`). The udev
rule for Native Instruments controllers' hidraw (`/usr/lib/udev/rules.d/90-microdexed-touch.rules`,
group audio, uaccess); the .install triggers hidraw.

**Differences from the Alpine recipe:** /usr/lib instead of /usr/libexec; the udev rule in
/usr/lib/udev (postmarketOS needed /etc to avoid initramfs rebuilds); no -dbg subpackage (our
makepkg has `!debug`), so no `-g`; `-O3` kept (the phones' audio engine needs it); `!lto` (the
link wraps malloc for zeroed allocations, `--wrap=malloc`, which GCC's LTO doesn't reliably apply
inside LTO objects; mdt isn't built with LTO anywhere); no check() (the host tests drive MDT over
UDP, not run in nura-builds either).

| Alpine (mdt's APKBUILD) | Arch |
|---|---|
| depends `dosfstools mtools` | `dosfstools mtools` + the libraries: `glibc libgcc libstdc++ sdl2 alsa-lib jack libdrm zlib` (`sdl2`: sdl2-compat provides it; `jack`: jack2 or pipewire-jack) |
| makedepends `cmake samurai python3 ctags sox` | `cmake ninja python ctags sox` (ctags = Universal Ctags: `port/tools/ino2cpp.py` reads its JSON) |
| `sdl2-dev alsa-lib-dev jack-dev libdrm-dev zlib-dev linux-headers` | the runtime packages above (Arch has no -dev splits); linux-headers dropped |
| — | `libebur128`: Arch's sox 14.8.0.1-2 links libebur128.so.1 without depending on it (sox doesn't start without it, 2026-12-09) |

**Licences:** GPL-3.0-or-later (MicroDexed-touch, Circle), Apache-2.0 (msfa, Dexed's engine), MIT
(the Teensy Audio library: its header notice; arduino_midi_library: its LICENSE), LicenseRef-FatFs
(Circle's FatFs, compiled in: ChaN's BSD-style licence). The MIT and FatFs texts are installed;
the README of mdt names "Synth_Dexed and others" as well: the identifiers above cover what has
licence files in the trees.

**Smoke test** (x86_64 container, 2026-12-09): `jackd -d dummy -r 48000`, then
`SDL_VIDEODRIVER=offscreen microdexed-touch --audio-driver jack --record out.wav` as a user: the
launcher made sd.img (rate 48000, MDT's folders on it), MDT connected `out_l`/`out_r` to
`system:playback_1/2`, answered `ping`/`status` on its control port, and notes sent as a virtual
MIDI device over the control port (`vmidi attach`, `vmidi send 09903C70...`: USB-MIDI packets)
played: recorded peak 11786 of 32767 after the notes, 1 before. `--headless` exists too (no
window, no audio unless `--audio`); `--display drm` needs a DRM device (not tested here).

**hermes:** `device-xiaomi-hermes`' `hermes-mdt@<user>.service` runs it (devices/xiaomi-hermes.md).
