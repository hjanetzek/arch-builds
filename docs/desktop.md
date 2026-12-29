# zynthian on an Arch Linux desktop

From a fresh Arch Linux desktop (x86_64; Arch Linux ARM aarch64 works the same way) to zynthian
playing its factory snapshots (the default performances), as a normal user, in a window. What the
package `zynthian-desktop` sets up, and what it doesn't, is below; tested in containers and in a
KDE Plasma session in a virtual machine (see "How this was tested", "Tested in a VM"), not yet on
a desktop computer with real audio hardware.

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

On a desktop installed with KDE Plasma (and others that pull in FFmpeg or PortAudio) `jack2` is
already there: pacman offers it as the first provider of `jack`. pacman then asks
`pipewire-jack and jack2 are in conflict (jack). Remove jack2? [y/N]`: answer **y** (PipeWire's
JACK library replaces jack2's; FFmpeg and PortAudio work with either).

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
zynthian-factory-content          # about 2.1 GB download; -l lists, -n is a dry run
```

It installs what ZynthianOS' image comes with into `/var/lib/zynthian/zynthian-data` (the packs
the factory snapshots need: Zynthian Factory SFZs, jRhodes3d, Salamander Drumkit; and the other
factory SF2s, pianos and drum kits). Without it 001, 009, 010, 012 and 014 load, but their SFZ
chains stay silent.

## 6. Start zynthian

From the application menu, or in a terminal (to see its log):

| Menu entry | Command | UI |
|---|---|---|
| zynthian | `zynthian-desktop` | the one zynthian's configuration chooses: the Qt UI unless `ZYNTHIAN_UI=tk` is set (in the environment, `~/.config/zynthian/zynthian_envars.sh` or `zynthian_custom_config.sh`) |
| zynthian (Qt) | `zynthian-desktop-qt` | always the Qt UI, whatever the configuration says |

```sh
zynthian-desktop
```

(`zynthian` alone, zynthian-ui's own launcher, starts the Qt UI too since zynthian-ui r2, but
without the launcher's JACK check and PipeWire period: use the menu entries or
`zynthian-desktop`. Plasma's search offers "Run zynthian" under the menu entry: that is this one.)

Which UI runs: the Qt UI's window is titled "zynthian", the Tk UI's "tk"; `pgrep -af
zynthian_` shows `zynthian_qt_main.py` (Qt) or `zynthian_main.py` (Tk). The Qt UI's default
theme is called "tk": it looks like the Tk UI on purpose (its colours, font and layout). Other
themes: zynthian's Admin menu → Theme (classic, galactica, enterprise, v4), or
`ZYNTHIAN_QT_THEME=classic zynthian-desktop-qt`.

The first start scans the LV2 plugins (some seconds). zynthian opens a 960x600 window (the Qt
UI; it can be resized and maximised, the UI scales); `ZYNTHIAN_QT_WINDOW_SIZE=1280x800
zynthian-desktop` starts it at another size, `ZYNTHIAN_FULLSCREEN=1 zynthian-desktop` uses the
whole screen. Started from the menu, zynthian's log goes to the journal:
`journalctl --user -t zynthian-desktop`. It runs until you power it off from its menu, close its
window, or stop the launcher (Ctrl-C in the terminal); its engines stop with it. Started again
while it runs, it only says "zynthian is already running". Desktops that restore the last session
(KDE Plasma by default) start zynthian again at the next login if it was running at logout.

To play a factory snapshot: zynthian's main menu → Snapshots → "000" → e.g. "003-FluidR3 GM"
(General MIDI piano and more on channels 1-16) or "012-Introducing V5". Play it with a MIDI
keyboard (USB MIDI devices show up as zynthian MIDI inputs; enable one in the MIDI settings if it
isn't), or zynthian's on-screen keyboard.

## The testing branch: zynthian-ui-testing

`zynthian-ui-testing` is zynthian-ui built from the branch `testing` of
[hjanetzek/zynthian-ui](https://github.com/hjanetzek/zynthian-ui) (work in progress; `zynthian-ui`
is the branch `main`): the same files in the same places, so a desktop has one of them. Switch with

```sh
sudo pacman -S zynthian-ui-testing    # replaces zynthian-ui (pacman asks: answer y)
sudo pacman -S zynthian-ui            # back
```

then start zynthian again. The configuration, snapshots and presets stay. Both packages follow
their branch: a CI job looks for new commits every three hours and builds and publishes them
(their version is the commit's date).

zynthian-ui-testing depends on `zyncoder-testing`, zyncoder (the zyncore library) from the branch
`testing` of [hjanetzek/zyncoder](https://github.com/hjanetzek/zyncoder) (zyncoder is `ease`, the
release branch), which provides and conflicts with `zyncoder`: installing zynthian-ui-testing
replaces zyncoder too. Back: `sudo pacman -S zynthian-ui zyncoder` (zyncoder named as well:
zyncoder-testing provides it, so pacman would keep it). Both are in the pacman group
`zynthian-testing` (`sudo pacman -S zynthian-testing`).

## zynthian's Tk UI as we propose it upstream: zynthian-ui-tomita

`zynthian-ui-tomita` is the Tk UI from the branch `strand/port` of
[hjanetzek/zynthian-ui](https://github.com/hjanetzek/zynthian-ui/tree/strand/port): upstream
zynthian-ui ([zynthian/zynthian-ui](https://github.com/zynthian/zynthian-ui), branch `tomita`,
zynthian's development branch) plus our proposals for upstream: the strands `devtools` (tools/,
tests), `upstream` (fixes of upstream code) and `port` (desktop mode, directories from the
environment, PipeWire, the install script, launcher and first-run script). Not the strands above
it (the Qt UI, tkabs, loadopt, ctrldev, ...). So the Qt/Tk comparisons always run against what we
propose upstream. Built from the branch's commit as a tarball, no patches; track.yml follows the
branch every three hours (`tools/track-branches.sh`, flags `time,forced`: `pkgver`
`0_git<committer time>`; the branch is force-pushed when its strands are rebased, and a head at an
older time would raise `pkgrel` instead, so the version never goes back). Documentation-only
commits aren't followed (as zynthian-ui). Until 2026-12-17 (0_git20261213-2) it was upstream tomita
plus a patch series taken over from nura-builds (`tools/zynthian-upstream-sync.sh`, retired).

It provides `zynthian-ui` and conflicts with zynthian-ui and zynthian-ui-testing; switch as above
(`sudo pacman -S zynthian-ui-tomita`, back with `sudo pacman -S zynthian-ui`). zynthian-desktop
starts its Tk UI (the tree has no Qt UI, so "zynthian (Qt)" falls back to Tk too). In a test VM's kiosk: [test-vm.md](test-vm.md) "Switching the UI". The snapshot
test: `gh workflow run test-snapshots.yml -f ui=zynthian-ui-tomita`.

## A zynthian kit (Raspberry Pi, aarch64): zynthian-hw

On a Pi with a zynthian kit (e.g. the V4 kit: ZynScreen, MCP23017 encoders and switches, HifiBerry
DAC+ ADC Pro) running Arch Linux ARM: `sudo pacman -S zynthian-hw` (with zyncoder-hw: zyncore built
per wiring layout against ALARM's wiringpi, `/usr/lib/zynthian/hw/<LAYOUT>/libzyncore.so`, which
zyncore.py loads for `ZYNTHIAN_WIRING_LAYOUT`), then as the user zynthian runs as:

    zynthian-kit V4        # zynthian-kit list: the kits; -n: only show what would change

It merges only the kit's hardware settings from zynthian-sys' `zynthian_envars_V4.sh` into
`~/.config/zynthian/zynthian_envars.sh` (`ZYNTHIAN_KIT_VERSION`, `ZYNTHIAN_WIRING_*`,
`SOUNDCARD_NAME/CONFIG/MIXER`, `DISPLAY_*`, the display's UI settings; never ZynthianOS' paths such
as `ZYNTHIAN_DIR=/zynthian`) and adds the user to the groups gpio, i2c, spi, audio, realtime, video
and input (log in again afterwards). zynthian-hw's udev rules give those groups `/dev/gpiomem`,
`/dev/gpiochip*`, `/dev/i2c-*` and `/dev/spidev*` (root-only on linux-rpi: wiringPiSetup failed).
The kit's overlays and kernel options are the image's (zynthian-kit prints them). The testing
branch's builds: zyncoder-hw-testing (group zynthian-testing).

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
the Qt UI (`ZYNTHIAN_UI=tk` for the Tk UI; `--ui qt`, which `zynthian-desktop-qt` is, forces the
Qt UI over the configuration, which zynthian-ui's launcher sources after the environment at each
UI start, and starts it as a window: no `ZYNTHIAN_FULLSCREEN`, Qt's Wayland platform in a Wayland
session, `ZYNTHIAN_QT_THEME` from `/etc/default/zynthian` if set there), checks that a JACK server answers, asks PipeWire for a
256-frame period for zynthian (`PIPEWIRE_LATENCY=256/48000`, ZynthianOS' jackd setting), or for
the period PipeWire will actually run: its forced quantum if one is set
(`clock.force-quantum`), else at least its minimum (`clock.min-quantum`: 1024 in a virtual
machine), and rescans zynthian's engine list when LV2 plugins were installed or removed
(zynthian enables new plugins only through that rescan).

## Troubleshooting

- **"no JACK server"**: `pipewire-jack` isn't installed, or PipeWire isn't running in your
  session (`systemctl --user status pipewire`). With jack2: start jackd first.
- **Crackles, xruns**: check `ulimit -r` (98 with the realtime group, after logging in again).
  A larger period for the whole graph: `pw-metadata -n settings 0 clock.force-quantum 512`, then
  start zynthian (the launcher asks for the forced period; `... clock.force-quantum 0` undoes it).
  `pw-top` shows the period (QUANT) and the errors (ERR).
- **ZynAddSubFX chains silent**, and the log says "Can't start engine ZynAddSubFX" / "jack must
  have the same buffer size": ZynAddSubFX only starts when the period its JACK client asks for is
  the graph's. The launcher takes care of that; it breaks when `PIPEWIRE_LATENCY` is set by hand
  to another period than the one PipeWire runs (`pw-top`'s QUANT), or when another program forces
  a smaller one after zynthian started: use `clock.force-quantum` as above instead.
- **A snapshot's chain is silent**: run `zynthian-desktop` in a terminal and look for "not
  installed" / "not found" (a missing plugin or engine) or missing files (content packs, step 5).
- **More log**: `ZYNTHIAN_LOG_LEVEL=10 zynthian-desktop` (debug).
- **Noise in the log** (harmless): `Exception ignored while calling deallocator <function
  UIs.__del__ ...> AttributeError: 'UIs' object has no attribute 'world'`, hundreds of times while
  zynthian scans the LV2 plugins (a bug in Arch's python-lilv 0.28 bindings); "Can't load ctrldev
  driver module 'zynthian_ctrldev_dbm_...' => No module named 'drivenbymoss'" (the controller
  drivers are the optional `drivenbymoss` package); "Can't access temperature sensor" (a
  Raspberry Pi's).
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

What only a real desktop shows (please check; the VM test below covered the menu entry and icon,
a Plasma Wayland window, real-time limits, the content packs, the snapshots through an ALSA sink,
closing and shutting down):
1. Real audio hardware at the 256-frame period (the VM ran at PipeWire's VM minimum of 1024):
   `pw-top` shows QUANT 256 for zynthian's nodes and no growing ERR while 003 and 012 play; they
   sound right (no crackles).
2. A USB MIDI keyboard plays the active chain (it shows up as a zynthian MIDI input).
3. Other desktops: GNOME (Wayland), an X11 session; touch input; HiDPI scaling of the window.
4. zynthian's outputs in the desktop's audio settings and in `qpwgraph` (Helvum), connected to
   the default output.
5. zynthian's own menu: "Power off" quits zynthian, "Reboot" restarts its UI (zynthian-ui's
   desktop launcher; the computer isn't touched): not tried from the menu yet.
6. Arch Linux ARM (aarch64) on a desktop (the VM was x86_64).

## Tested in a VM

2026-12-04: the steps above, as a user, in an Arch Linux VM with **KDE Plasma 6.8.3 on Wayland**
(SDDM logging in by itself) and PipeWire 1.6.12 with WirePlumber 0.5.19: QEMU/KVM, OpenGL through
virgl on the host's GPU, an emulated Intel HDA sound card whose output QEMU wrote to a file. How
to make such a VM: `tools/vm-base.sh create` (the Arch cloud image, the desktop, the repository),
`tools/vm-new.sh --owner WHO --purpose TEXT NAME` (an overlay of it), `tools/vm-snapshot-test.sh NAME` (the factory snapshot
test against the zynthian running in the session). The test VMs (also a lean zynthian variant without KDE): [test-vm.md](test-vm.md).

| Step | Result |
|---|---|
| 2. Repository | as written (key, `[arch-builds]` before `[core]`) |
| 3. Install | Plasma had pulled in `jack2` (FFmpeg and PortAudio need a `jack`, pacman's default provider is jack2): pacman asks "Remove jack2? [y/N]", **y** (now in step 3). 199 packages, 734 MiB download, 1.9 GB installed, 1 minute; the install message names the next steps |
| 4. Groups | after `usermod` and logging in again: `ulimit -r` 98, locked memory unlimited, in the graphical session too (plasmashell's limits); zynthian's and the engines' JACK threads run SCHED_FIFO 83 (PipeWire's data loop); no real-time warnings (only KDE's "Failed to load RealtimeKit property": rtkit isn't installed, not needed) |
| 5. Content | `zynthian-factory-content`: 10 packs, 2.1 GB download in 1.5 minutes, 2.2 GB in /var/lib/zynthian/zynthian-data |
| 6. Start | the menu (Meta, "zynth"): "zynthian, Synthesizer"; Enter: the window (960x600, KWin's decorations, a taskbar entry) after about 30 s at the first start (the LV2 scan: 10 s); maximised, the UI scales |
| Audio | zynthian's main output connected itself to the sound card's sink (zynthian's autoconnect: the ALSA sink's ports are physical; no `ZYNTHIAN_AUDIO_MAIN_OUTPUT` as in the container test); at QEMU's sound card: peaks of -0.8 dBFS while the snapshots played, sound in every 20 s window |
| Snapshots | first run: 8 of 15, every silent chain a ZynAddSubFX one, loads of 20-50 s: ZynAddSubFX didn't start (below); with zynthian-desktop r3: **15 of 15, every chain audible**, loads 0.5-3.6 s |
| Closing | Alt+F4 (the window's close button): zynthian ends at once ("zynthian exit status: 0"), zynthian-ui's launcher stops the engines it left (21 processes), none left |
| Shutdown | Plasma's Shut Down with zynthian running (21 engine processes): zynthian ended during the logout (exit status 0, no stop timeouts), the VM was off 9 s after the click. At the next login Plasma's session restore started zynthian again (Plasma's default for running applications) |
| Twice | the menu entry again while zynthian runs: zynthian-ui's launcher waited 40 s, then the second zynthian failed on its ports; with zynthian-desktop r4 a notification "zynthian is already running" |

What differed from the steps, and what changed:
- **ZynAddSubFX silent in a VM** (fixed, zynthian-desktop r3): the launcher asked PipeWire for a
  256-frame period, but PipeWire's minimum is 1024 in a VM (its rule for `cpu.vm.name`), so the
  graph ran at 1024. zynthian starts ZynAddSubFX with `-b <the graph's period>`, and ZynAddSubFX
  quits ("jack must have the same buffer size") unless its own JACK client asked for the same.
  The launcher now asks for PipeWire's forced or minimum quantum when that is larger than 256.
  Not seen in the containers (not a VM: PipeWire's minimum is 32 there, as on a desktop).
- **The menu icon** was zynthian's logo, white on transparent: next to invisible in Plasma's
  light theme. r3 has the logo on a dark tile (it shows after logging in again: Plasma caches
  icons).
- **A second start** (the menu again, or session restore plus the menu) waited 40 s and failed
  (fixed, zynthian-desktop r4: "zynthian is already running").
- **jack2** already installed on Plasma: step 3 now says to answer y.
- The docs said a 1024x600 window and a 3 GB download: 960x600 (`ZYNTHIAN_QT_WINDOW_SIZE`),
  2.1 GB.
- Harmless noise in zynthian's log (now in Troubleshooting): python-lilv's
  `UIs.__del__ ... has no attribute 'world'` (360 times per LV2 scan; Arch's python-lilv 0.28),
  the missing `drivenbymoss` drivers, the temperature sensor.

Screenshots and logs of the run (on the test machine): `cache/logs/vm-desktop/`,
`cache/logs/vm-snapshot-test-arch-builds-desktop/`.

Later on 2026-12-04, which UI starts (the user had seen the Tk UI): the menu entry, Plasma's
session restore and `zynthian-desktop` started the Qt UI, but Plasma's search shows "Run zynthian"
right under the menu entry, which ran zynthian-ui's own `/usr/bin/zynthian`: the Tk UI, as did
`zynthian` in a terminal (zynthian-ui's launcher starts Qt only with `ZYNTHIAN_UI=qt`). zynthian-ui
r2 makes Qt the default there; zynthian-desktop r5 adds "zynthian (Qt)" / `zynthian-desktop-qt`.
Then, with r5 and zynthian-ui r2 from the releases:

| Test | Result |
|---|---|
| `ZYNTHIAN_UI=tk` in `zynthian_custom_config.sh`, menu "zynthian" | Tk UI (`zynthian_main.py`, window "tk"): the configuration is followed |
| the same, menu "zynthian (Qt)" | Qt UI (`zynthian_qt_main.py`), a Wayland window with Plasma's decorations; the factory snapshot test against it: 15 of 15, every chain audible |
| no ZYNTHIAN_UI in the configuration: "zynthian", "Run zynthian" | Qt UI, both |
| `pacman -S zynthian-ui-testing` | "Remove zynthian-ui? [y/N]" y; "zynthian (Qt)" runs the testing tree's Qt UI, snapshot 012 plays (15 of 15 chains); `pacman -S zynthian-ui` back |

Screenshots: `cache/logs/vm-desktop-qt/`.
