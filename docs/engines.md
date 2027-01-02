# Engines that aren't nura-builds conversions

SuperCollider: Arch's 3.14.x in the main repository with our 3.14 builds of the plugins, and the overlay repository supercollider-dev (develop, 3.15.0-dev, with its plugins and norns): [supercollider.md](supercollider.md).

## MicroDexed-touch (pkgs/engines/microdexed-touch)

MicroDexed-touch (MDT, a Teensy 4.1 synthesizer and groovebox) as a Linux program: the desktop
build of github.com/hjanetzek/mdt's Linux port (`port/host`; since mdt 848ac000 without Circle).
One SDL2 window (480x320, scaled) or MDT's own DRM display (`--display drm`, for phones without
a GPU driver: hermes), audio through JACK (its client `microdexed-touch`, `out_l`/`out_r`
connected to the playback ports) or SDL2, MIDI and HID controllers through the ALSA sequencer and
hidraw, a UDP control port on 127.0.0.1:5000. Until r121 copied from nura-builds' `aports/engines/microdexed-touch` (which
follows mdt's `port/packaging/alpine/APKBUILD`); from r122 generated from mdt's own
`port/packaging/arch/PKGBUILD` (made from ours) by `tools/mdt-recipe.sh` (ci.md
"MicroDexed-touch").

**Sources:** mdt main at `_mdt` and its submodules as GitHub archives at the commits mdt records:
teensy-audio (hjanetzek), arduino_midi_library (FortySevenEffects); `prepare()` (mdt's) puts them
where the submodules are, in `$srcdir/mdt`. mdt's circle-stdlib submodule isn't needed any more
(the Linux build took only FatFs from Circle; its SD card is a directory now, `mdt --sd DIR`,
core/sd_posix.cpp). `tools/mdt-recipe.sh SHA` writes the recipe: the submodule commits, the
checksums, the version and the rest from mdt's PKGBUILD.

**What the package has:** `/usr/lib/microdexed-touch/mdt`; `/usr/bin/microdexed-touch` (mdt's
launcher `port/packaging/alpine/microdexed-touch.sh`, POSIX sh; it finds the binary in
/usr/libexec or /usr/lib): on the first start it copies `/usr/share/microdexed-touch/SD` to the
SD card directory `${XDG_DATA_HOME:-~/.local/share}/microdexed-touch/SD` and runs `mdt --sd` on
it; when the package's sample rate (`/usr/share/microdexed-touch/sample-rate`, 48000) differs from
the card's (`SD.rate`) it copies the package's samples over. An `sd.img` of r121 and older (a
FAT32 image made with dosfstools/mtools) isn't used any more (the launcher says so). The SD
content is resampled to the build's rate at build time (`port/tools/sdcontent.py --resampler
sox`). The udev rule for Native Instruments controllers' hidraw
(`/usr/lib/udev/rules.d/90-microdexed-touch.rules`, group audio, uaccess); the .install triggers
hidraw.

**Differences from the Alpine recipe:** /usr/lib instead of /usr/libexec; the udev rule in
/usr/lib/udev (postmarketOS needed /etc to avoid initramfs rebuilds); no -dbg subpackage (our
makepkg has `!debug`), so no `-g`; `-O3` kept (the phones' audio engine needs it); `!lto` (the
link wraps malloc for zeroed allocations, `--wrap=malloc`, which GCC's LTO doesn't reliably apply
inside LTO objects; mdt isn't built with LTO anywhere); no check() (the host tests drive MDT over
UDP, not run in nura-builds either).

| Alpine (mdt's APKBUILD) | Arch |
|---|---|
| depends none (r121: `dosfstools mtools`, for sd.img) | the libraries: `glibc libgcc libstdc++ sdl2 alsa-lib jack libdrm zlib` (`sdl2`: sdl2-compat provides it; `jack`: jack2 or pipewire-jack) |
| makedepends `cmake samurai python3 ctags sox` | `cmake ninja python ctags sox` (ctags = Universal Ctags: `port/tools/ino2cpp.py` reads its JSON) |
| `sdl2-dev alsa-lib-dev jack-dev libdrm-dev zlib-dev linux-headers` | the runtime packages above (Arch has no -dev splits); linux-headers dropped |
| — | `libebur128`: Arch's sox 14.8.0.1-2 links libebur128.so.1 without depending on it (sox doesn't start without it, 2026-12-09) |

**Licences:** GPL-3.0-or-later (MicroDexed-touch), Apache-2.0 (msfa, Dexed's engine), MIT
(the Teensy Audio library: its header notice; arduino_midi_library: its LICENSE); Circle and its
FatFs (LicenseRef-FatFs) until r121. The MIT texts are installed;
the README of mdt names "Synth_Dexed and others" as well: the identifiers above cover what has
licence files in the trees.

**Smoke test** (r121, x86_64 container, 2026-12-09): `jackd -d dummy -r 48000`, then
`SDL_VIDEODRIVER=offscreen microdexed-touch --audio-driver jack --record out.wav` as a user: the
launcher made sd.img (rate 48000, MDT's folders on it), MDT connected `out_l`/`out_r` to
`system:playback_1/2`, answered `ping`/`status` on its control port, and notes sent as a virtual
MIDI device over the control port (`vmidi attach`, `vmidi send 09903C70...`: USB-MIDI packets)
played: recorded peak 11786 of 32767 after the notes, 1 before. `--headless` exists too (no
window, no audio unless `--audio`); `--display drm` needs a DRM device (not tested here).
Again for mdt 848ac000 (`tools/mdt-recipe.sh --testing`: 2.0.13_git20261212203455-1, x86_64
container, 2026-12-12): the launcher made the directory `SD` (BRAIDS, CUSTOM, DEXED, DRUMS,
PERFORMANCE/0.., SYNTHDRUMS) and `SD.rate` (48000), MDT logged `SD card: .../SD`, `out_l`/`out_r`
on `system:playback_1/2` plus `midi_in`/`midi_out`, `ping` → `pong`, `status` (dropout=0); three
notes over `vmidi`: per-second peaks 0 0 0 0 0 before them, 3449 6787 3736 1762 after.

**The session (pkgs/engines/mdt-kiosk):** MDT as the session a machine boots into, on the DRM
display with PipeWire's JACK, no display manager or compositor (MDT draws into a DRM dumb buffer).
`mdt-kiosk-setup USER` once (groups audio, video, input; `mdt-kiosk@USER.service` enabled), then
it starts at boot. `/usr/lib/mdt-kiosk/mdt-session` starts PipeWire and WirePlumber with a fixed
quantum (`JACK_PERIOD`, default 128), MDT through `pw-jack` (`--audio --display drm --rotate
$MDT_ROTATE`, or `MDT_ARGS`), sets its audio threads (`MDT_THREADS`, default 3) over the control
port and links its outputs to the sink again after a UCM profile switch (headphones in/out). A
device package adds hooks: `/usr/lib/mdt-kiosk/conf.d/*.conf` (defaults under
`/etc/default/mdt-kiosk`), `setup.d/*` (root, `start`/`stop`), `session.d/*` (beside MDT).
Logs: `/tmp/mdt.log`, `/tmp/pipewire.log`, `/tmp/wireplumber.log`; PipeWire's socket is in
`/run/mdt-kiosk` (`XDG_RUNTIME_DIR=/run/mdt-kiosk pw-top`).

**hermes:** `device-xiaomi-hermes` brings its hooks (rotation, governor, backlight, keys):
devices/xiaomi-hermes.md. Tested 2026-12-22 on the phone (Arch, kernel 7.4): boots into MDT,
display, touch, speaker/headphones, keys.
