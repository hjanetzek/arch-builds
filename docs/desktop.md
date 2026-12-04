# zynthian on an Arch Linux desktop

From a fresh Arch Linux desktop (x86_64; Arch Linux ARM aarch64 works the same way) to zynthian
playing its factory snapshots (the default performances), as a normal user, in a window. What the
package `zynthian-desktop` sets up, and what it doesn't, is below; tested in containers (see "How
this was tested"), not yet on a real desktop.

Short version: add the repository before `[core]`, `pacman -Syu pipewire-jack zynthian-desktop`,
`usermod -aG realtime,audio $USER`, log in again, `zynthian-factory-content`, start "zynthian".

## 1. Audio: PipeWire with its JACK library

zynthian is a JACK application. On a current Arch desktop (GNOME, KDE Plasma, ...) the audio server
is PipeWire; its JACK library comes with `pipewire-jack`, so zynthian and its engines connect to
PipeWire like any JACK program, no jackd needed. If you use jack2 with jackd instead, start jackd
before zynthian and keep `jack2` (the two conflict; pacman asks which one).

## 2. The arch-builds repository

```sh
curl -fsSLO https://raw.githubusercontent.com/hjanetzek/arch-builds/main/keys/arch-builds.asc
sudo pacman-key --add arch-builds.asc
sudo pacman-key --lsign-key 42B659DCF79126CDDCA7F28A78B1BEB69719E799
```

In `/etc/pacman.conf`, **before the `[core]` section** (so that arch-builds' packages win where they
have Arch's name: `linuxsampler` with a PipeWire fix, `aeolus` as zynthian's fork,
`distrho-ports-lv2` with a crash fix, and on aarch64 `zynaddsubfx` with an ARM speedup):

```
[arch-builds]
Server = https://github.com/hjanetzek/arch-builds/releases/download/$arch
```

## 3. Install

```sh
sudo pacman -Syu pipewire-jack zynthian-desktop
```

`zynthian-desktop` pulls in zynthian (`zynthian-ui`, its data, zynthian's jalv), the engines the
factory snapshots use (ZynAddSubFX, LinuxSampler, sfizz, FluidSynth with the FluidR3 GM SoundFont)
and zynthian's other default engines (setBfree, Aeolus, Pure Data), and the 30 LV2 plugin packages
of the factory snapshots (Arch's where Arch has them: Calf, Guitarix, x42, ZAM, DPF, Dragonfly
Reverb, EQ10Q, ArtyFX, synthv1; the others from arch-builds: OB-Xd and the TAL plugins
(distrho-ports-lv2), Helm, Dexed, the MOD plugins, SHIRO, SWH, ...). About 1.5 GB installed.

Optional: `zynthian-webconf` (zynthian's web configuration on http://localhost:8080, as a program
you start: `zynthian-webconf`), `drivenbymoss` (controller drivers for Push, Launchpads, Maschine),
`zynthian-lv2-plugins` (all LV2 plugins zynthian enables by default, as ZynthianOS has them: about
70 packages, the factory snapshots' ones and among others Surge XT, Vaporizer2, the CHOW plugins,
Monique, JV-880, Odin 2, amSynth; `fluidplug-lv2` and `avldrums.lv2` as its optional SoundFont
and drum-kit instruments). Packaged separately, in neither: `gearmulator-lv2` (Osirus and
OsTIrus, with your own Virus ROMs) and `plugdata` (Pure Data with a GUI, standalone and LV2).
zynthian-desktop rescans zynthian's engine list at its next start after plugins were installed.

## 4. Real-time scheduling and the content directory

```sh
sudo usermod -aG realtime,audio $USER
```

then log out and in again. `realtime` (from `realtime-privileges`): real-time priority and
unlimited locked memory for zynthian's engines; `audio`: the content packs' directory
(`/var/lib/zynthian/zynthian-data`, group audio). Check after logging in: `ulimit -r` says 98.

## 5. The factory snapshots' instruments

Several factory snapshots play SFZ instruments (in sfizz; zynthian loads the old LinuxSampler SFZ
chains in sfizz too) from zynthian's content packs, which aren't packages (some licences don't
allow redistribution). As your user, with
network:

```sh
zynthian-factory-content          # about 3 GB download; -l lists, -n is a dry run
```

It installs what ZynthianOS' image comes with into `/var/lib/zynthian/zynthian-data` (the packs
the factory snapshots need: Zynthian Factory SFZs, jRhodes3d, Salamander Drumkit; and the other
factory SF2s, pianos and drum kits). Without it 001, 009, 010, 012 and 014 load, but their SFZ
chains stay silent.

## 6. Start zynthian

From the application menu ("zynthian"), or in a terminal (to see its log):

```sh
zynthian-desktop
```

The first start scans the LV2 plugins (some seconds). zynthian opens a 1024x600 window (the Qt
UI); `ZYNTHIAN_FULLSCREEN=1 zynthian-desktop` uses the whole screen. It runs until you power it
off from its menu or close the launcher (Ctrl-C in the terminal: zynthian saves its state and
stops its engines).

To play a factory snapshot: zynthian's main menu → Snapshots → "000" → e.g. "003-FluidR3 GM"
(General MIDI piano and more on channels 1-16) or "012-Introducing V5". Play it with a MIDI
keyboard (USB MIDI devices show up as zynthian MIDI inputs; enable one in the MIDI settings if it
isn't), or zynthian's on-screen keyboard.

## Where zynthian keeps things

| What | Where |
|---|---|
| configuration (zynthian_envars.sh, engine list, MIDI profiles) | `~/.config/zynthian` |
| your snapshots, presets, recordings ("my-data") | `~/.local/share/zynthian/my-data` |
| your LV2 plugins, widgets | `~/.local/share/zynthian/plugins` |
| content packs (system data) | `/var/lib/zynthian/zynthian-data` |
| zynthian itself, factory data | `/usr/share/zynthian`, `/usr/lib/zynthian` |

`zynthian-desktop` is a small script around zynthian-ui's own desktop launcher
(`/usr/bin/zynthian` → `/usr/share/zynthian/zynthian-ui/desktop/zynthian_desktop.sh`): it chooses
the Qt UI (`ZYNTHIAN_UI=tk` for the Tk UI), checks that a JACK server answers, asks PipeWire for a
256-frame period for zynthian (`PIPEWIRE_LATENCY=256/48000`, ZynthianOS' jackd setting; override it
in the environment), and rescans zynthian's engine list when LV2 plugins were installed or removed
(zynthian enables new plugins only through that rescan).

## Troubleshooting

- **"no JACK server"**: `pipewire-jack` isn't installed, or PipeWire isn't running in your
  session (`systemctl --user status pipewire`). With jack2: start jackd first.
- **Crackles, xruns**: check `ulimit -r` (98 with the realtime group, after logging in again).
  A larger period: `PIPEWIRE_LATENCY=512/48000 zynthian-desktop`. PipeWire's graph follows the
  smallest client period; for the whole graph: `pw-metadata -n settings 0 clock.force-quantum 256`.
- **A snapshot's chain is silent**: run `zynthian-desktop` in a terminal and look for "not
  installed" / "not found" (a missing plugin or engine) or missing files (content packs, step 5).
- **More log**: `ZYNTHIAN_LOG_LEVEL=10 zynthian-desktop` (debug).
- **Start over**: remove `~/.config/zynthian` (the configuration; my-data stays).

## How this was tested

In containers, not on a desktop (arch-builds' host isn't an Arch desktop):
`tools/test-snapshots.sh` (and the CI workflow `test-snapshots`, x86_64 and aarch64) installs
`zynthian-desktop` from the published repository in a fresh Arch (Arch Linux ARM) container, adds
a user in the groups realtime and audio, installs the content packs the snapshots need, starts
jackd with the dummy driver and `zynthian-desktop` with Qt's offscreen platform, loads every
factory snapshot in the running zynthian, plays notes on each chain and measures zynthian's
output with a JACK client; once with jackd (dummy driver), once with PipeWire, pipewire-jack and
WirePlumber in the user's D-Bus session and zynthian's Qt UI in an X11 window (Xvfb). Result
(2026-12-04): all 15 factory snapshots load completely and every chain that takes MIDI is audible,
on x86_64 and aarch64, with both audio setups (docs/iterations.md, 8).

What only a real desktop shows (please check):
1. The menu entry and icon appear; zynthian's window opens on Wayland (GNOME, Plasma) and X11, at
   a usable size, and responds to mouse, touch and keyboard.
2. With PipeWire: zynthian's outputs show up in the desktop's audio settings / `pw-top` and play
   through the default output; `qpwgraph` (or Helvum) shows zynthian's chains connected to it.
3. `ulimit -r` is 98 after logging in again, and zynthian's log has no "Cannot use real-time
   scheduling".
4. A USB MIDI keyboard plays the active chain; a factory snapshot (003, 012) sounds right, without
   xruns at the 256-frame period (`pw-top` shows the quantum and errors).
5. Closing the window / Ctrl-C stops zynthian and its engines (no `zynaddsubfx`, `linuxsampler`,
   `jalv` processes left: `pgrep -a 'jalv|zynaddsubfx|linuxsampler|sfizz|fluidsynth'`).
6. `zynthian-factory-content` downloads the packs into /var/lib/zynthian/zynthian-data, and the
   SFZ snapshots (001, 002, 006, 009-014) play after a restart of zynthian.
