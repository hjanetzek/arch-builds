# Arch test VMs

QEMU/KVM VMs on this machine for testing zynthian on Arch Linux: a read-only **base** per variant
and copy-on-write **overlays** of it, one per test (new in seconds, removed when done). The
conventions are the ones agreed with zynthian-ui's qt6-port session (AGENTS.md "A VM is OK too";
its `tools/vm_base.sh`/`vm_new.sh` are the model), so its port allocator and ours see each other.

**Test VMs only, never a device image:** the zynthian variant has passwordless sudo, a known
password, no firewall and zynthian's websocket on all addresses. The forwarded ports listen on the
host's 127.0.0.1 only. The public image for others is [qemu-image.md](qemu-image.md): the same
kiosk (the package `zynthian-kiosk` and `tools/zynthian-kiosk.sh`, shared), without these settings.

## Variants

| Variant | Base | Setup script | What runs |
|---|---|---|---|
| `zynthian` (the default) | `arch-zynthian` | `tools/vm-zynthian-setup.sh` | greetd → cage → zynthian's Qt UI full-screen; PipeWire, webconf; zynthian-ui's test dependencies |
| `desktop` (base made on demand: `tools/vm.sh base --variant desktop create`; the 2026-12-04 base was deleted 2026-12-25, unused) | `arch-base` | `tools/vm-desktop-setup.sh` | KDE Plasma (Wayland, SDDM autologin), PipeWire; zynthian installed by hand as [desktop.md](desktop.md) |

Both start from the Arch Linux cloud image (checked against `keys/arch-boxes.asc`); cloud-init
creates the user `user` with the host's `~/.ssh/id_*.pub` (public keys only) and passwordless
sudo. Both have the arch-builds repository (key + `[arch-builds]` before `[core]`, as
[desktop.md](desktop.md)), the ALSA sequencer on the 1 ms system timer, cloud-init off after the
first boot.

### The zynthian variant

- **Session**: greetd's `initial_session` logs `user` in (no greeter) and runs
  `/usr/lib/zynthian-kiosk/zynthian-cage` → `cage -d -s -- /usr/lib/zynthian-kiosk/zynthian-kiosk` →
  `zynthian-desktop` → zynthian-ui's launcher (`/usr/bin/zynthian`,
  `desktop/zynthian_desktop.sh`) → `python3 ./zynthian_qt_main.py`. Modelled on nura-builds' kiosk
  (postmarketos-ui-zynthian: `zynthian-session.sh`, `/etc/cage-ui/zynthian.sh`): zynthian's first
  run (`desktop/zynthian_firstrun.sh`), a wait for PipeWire's default sink, `ZYNTHIAN_UI=qt`,
  `ZYNTHIAN_FULLSCREEN=1`, `ZYNTHIAN_UI_SCALE=auto`, `QT_QPA_PLATFORM=wayland`,
  `QT_WAYLAND_DISABLE_WINDOWDECORATION=1`, `ZYNTHIAN_UI_WS_BIND` from `/etc/default/zynthian`
(the test VMs: `0.0.0.0`; unset in the public image); zynthian-desktop adds the
  JACK check, PipeWire's period (in a VM PipeWire's minimum, 1024; Nura forces 256) and the engine
  rescan at the first start and after plugin changes. Output scale 1 at the VM's screen size
  (`vm.sh start -R`, default 1280x800): `vm-run.sh` passes it as the SMBIOS SKU
  `nura-screen=WxH`, which the session applies with `wlr-randr --custom-mode` unless
  `ZYNTHIAN_OUTPUT_MODE` is set (QEMU's GTK window would otherwise start at 640x480; as Nura's
  kiosk and zynthian-ui's `run_qemu.sh -R`; `zynthian-screen=WxH` works too; no SKU: 1280x800). Settings: `/etc/default/zynthian` (`ZYNTHIAN_UI`, `ZYNTHIAN_OUTPUT_SCALE`,
  `ZYNTHIAN_OUTPUT_MODE`, `ZYNTHIAN_OUTPUT_TRANSFORM`, `ZYNTHIAN_QT_THEME`, `ZYNTHIAN_UI_WS_BIND`),
  read at each session start. cage's own environment (set in `zynthian-cage` before cage starts):
  under QEMU `WLR_NO_HARDWARE_CURSORS=1` (a software cursor: virtio-gpu's cursor plane showed
  upside down or not at all in QEMU's GTK window with `gl=on` on some hosts), then
  `/etc/default/zynthian-cage` if present (absent by default, template in
  `/usr/share/zynthian-kiosk/`; `VAR=value` lines, exported; its
  values win, e.g. `WLR_NO_HARDWARE_CURSORS=0`; skipped after a syntax error).
  Log: `journalctl -t zynthian-kiosk` (cage, the launcher and zynthian).
  The kiosk is the package **`zynthian-kiosk`** (session scripts in `/usr/lib/zynthian-kiosk/`,
  greetd's drop-in `60-zynthian-kiosk.conf` with the generated `--config`, the autologin user
  `KIOSK_USER` in `/etc/default/zynthian-kiosk`, `zynthian-kiosk-setup`; details and the migration
  of older installs: [qemu-image.md](qemu-image.md), "The kiosk package"), so `pacman -Syu` in an
  overlay brings kiosk fixes; the per-machine part (`zynthian-kiosk-setup user`, the password, the
  sequencer timer) is `tools/zynthian-kiosk.sh`, shared with the public image;
  `tools/vm-base.sh` and `vm.sh setup-deps` send it in front of `tools/vm-zynthian-setup.sh`,
  which keeps what only test VMs have (below). Overlays of bases up to arch-zynthian-20261217-2
  have the script's kiosk: `sudo pacman -Syu zynthian-kiosk && sudo systemctl restart greetd`
  takes over.
- **Audio**: PipeWire with pipewire-jack and WirePlumber (user services, lingering: running from
  boot), rtkit, `user` in `realtime` and `audio`; greetd's service has Nura's real-time limits
  (RTPRIO 95, MEMLOCK unlimited). QEMU's sound card is an Intel HDA without host output
  (`-A wav` writes it to `NAME/audio.wav`).
- **Packages** (arch-builds repository; `zynthian-kiosk` and its dependencies, as the public
  image: Nura's kiosk plugin set, zynthian-lv2-plugins, eDrumSynth, FM1Player,
  mdt-va-lv2, anton-ctrl): zynthian-desktop (zynthian-ui, uniwidgets, zynthian-jalv,
  the engines and LV2 plugins of the factory snapshots, zynthian's default engines),
  drivenbymoss (controller drivers, as Nura's image: without it zynthian-ui's suite skips 35
  tests), zynthian-webconf (user service, all users, on 8080), grim, wlr-randr, XWayland (for
  `ZYNTHIAN_UI=tk` and X11 plugin windows; cage starts it). Not in the base: the
  factory content packs (`zynthian-factory-content`, 2.1 GB: the SFZ chains of 001, 009, 010, 012,
  014 stay silent without them), the optional plugin sets.
- **Access**: SSH key login only (password login off); `user`'s password is `raspberry` (as Nura's
  images) for the webconf login; passwordless sudo (`/etc/sudoers.d/90-test-vm-user`), no sudo
  lecture.
- **Firewall**: none. Arch enables none by default; the setup stops, disables and masks
  nftables, iptables, ip6tables, firewalld and ufw where installed and flushes nftables' rules,
  so 22, 8080 and 8370 are reachable through the forwards.
- **Test dependencies** (zynthian-ui's `tools/test_vm.sh setup-deps`, in Arch's names):
  base-devel, cmake, pkgconf, python-pip, python-pytest(-timeout, -cov), ruff, git, rsync,
  xorg-server-xvfb (with `xvfb-run`), xorg-xauth, ttf-dejavu, mesa, the headers (pipewire-jack for
  JACK, alsa-lib, liblo, libsndfile, libsamplerate, rubberband, fftw, nlohmann-json),
  python-cffi, python-cairosvg, python-jsonschema, tk; a venv `~/zyntest-venv`
  (`--system-site-packages`, a `.pth` for `/usr/share/zynthian/python`, moderngl-window and
  pyopengltk from PyPI); `/etc/profile.d/zyntest.sh` puts the venv on `PATH` for login shells.
  Run pytest as `python3 -m pytest` from the venv: `/usr/bin/pytest` is the system Python's and
  doesn't see the modules zynthian-ui vendors (JACK-Client, pyliblo3, ...).
- **A private jackd**: jack2 conflicts with pipewire-jack (both provide `libjack.so.0`), which
  zynthian needs, so jack2's package (signature checked) is unpacked into `/opt/jack`, not
  installed. `/usr/local/bin/jackd` is a wrapper that runs it with its own libraries
  (`jackd --no-realtime -n NAME -d dummy -r 48000 -p 256`). Clients that should connect to it
  need jack2's libjack: `. /opt/jack/env.sh` (`LD_LIBRARY_PATH=/opt/jack/usr/lib`,
  `JACK_DRIVER_DIR`); without it they load pipewire-jack's libjack and talk to PipeWire. It is not
  global (unlike Nura's test VM, `/etc/ld-musl-x86_64.path`) because the kiosk's zynthian runs on
  PipeWire's JACK. glibc's getopt parses `-r 48000 -p 256` correctly: no option rewriting as on
  musl.

## The CLI: tools/vm.sh

```
tools/vm.sh base [--variant zynthian|desktop] create|refresh|gc|path|list
tools/vm.sh new [--variant zynthian|desktop] --owner WHO --purpose TEXT [-U VID:PID]... NAME
                                                      # overlay of the current base; not started
tools/vm.sh start NAME [--headless|--gtk] [-m MEM] [-c CPUS] [-R WxH] [-U VID:PID|none]...
tools/vm.sh usb NAME list
tools/vm.sh usb NAME add|del VID:PID [--save]         # hot-plug (running VM); --save: vm.env too
tools/vm.sh stop NAME
tools/vm.sh rm NAME
tools/vm.sh list
tools/vm.sh idle [HOURS]                              # running, no activity for HOURS (default 12)
tools/vm.sh ssh NAME [CMD...]
tools/vm.sh port NAME ssh|web|ws
tools/vm.sh setup-deps NAME                           # zynthian variant, running
tools/vm.sh screenshot NAME FILE.png
```

- Names, owner and purpose (the user, 2026-12-19: several sessions share the VM root, and each VM
  must say who runs it and why). `new` requires:
  - `--owner WHO`: the session or agent that runs it (e.g. `qt6-port`, `device-testing`; default
    `$VM_OWNER`), A-Z a-z 0-9 `.` `_` `-`, at most 40 characters; stored as `OWNER=` in vm.env.
  - `--purpose TEXT`: one line, at most 200 characters (default `$VM_PURPOSE`); stored in
    `NAME/purpose`, which is only read (`head -n 1`), never sourced, so any text is safe.
  - a descriptive NAME: 6-40 characters of `a-z`, `0-9` and `-`, with at least one hyphen (not first
    or last), e.g. `qt6-compare-tk`, `kiosk-boot-test`; `ls`, `pc2`, `test` are refused. A path
    (`DIR/NAME`, e.g. zynthian-ui's test_vm.sh / qemu_compare.sh with `-d DIR`): the VM goes to
    that directory, the rule applies to its last part.

  Existing VMs keep working: `start`, `stop`, `ssh`, `rm`, `port`, `screenshot` don't check the
  name, and VMs without an owner show `?` in `list`. `start` keeps `OWNER=` when it rewrites
  vm.env. vm-base.sh's work VM has owner `vm-base`.
- `list`: NAME, OWNER, PURPOSE (cut at 40 characters), STATE (running/stopped), CREATED (vm.env's
  `CREATED=`), LAST ACTIVITY (the newer mtime of `serial.log` and `disk.qcow2`), PORTS; plain text,
  aligned. `idle [HOURS]`: the same columns for running VMs without activity for HOURS (default
  12); it stops nothing (ask the owner, or stop your own).
- Output: `new` and `start` print only `SSH_PORT=`, `WEB_PORT=`, `WS_PORT=` on stdout (one each,
  eval-able); every human message (progress, "running", errors; also `stop`, `rm`) goes to
  stderr only. `list`, `port`, `ssh`, `base path`/`list` print their result on stdout. `new` writes `$VM_ROOT/NAME/vm.env` (`BASE=`, `SSH_PORT=`, `WEB_PORT=`,
  `WS_PORT=`, `CREATED=`, `VARIANT=`, `OWNER=`, `USB_DEVICES=`) and `NAME/purpose`. An overlay keeps its base version: a later `base refresh`
  doesn't change it.
- `start`: headless by default (virgl through `egl-headless` on the host's render node), `--gtk` a
  window (`gtk,gl=on`, needs a desktop session); 4 vCPUs, 6G, 1280x800 by default; waits for SSH.
  Ports kept from vm.env while free, else new ones.
- `stop`: `sudo systemctl poweroff`, killed after 90 s. `rm`: kills and deletes.
- `ssh`: `user@127.0.0.1` with BatchMode, no host-key checks.
- `base create`: the cloud image, first boot with the seed, the setup, a second boot as an overlay
  (the session starts; zynthian's first run and LV2 scan land in the base), flattened, read-only;
  `refresh`: the setup again on the current version (`pacman -Syu`), a new version. `gc` deletes
  versions that aren't current and that no overlay under `$VM_ROOT` uses; `path` prints the
  current version's file. One create/refresh per variant at a time (a lock).
- `setup-deps`: `tools/vm-zynthian-setup.sh deps` in the running VM: the test packages, `/opt/jack`
  (again only when jack2's version changed), the venv, and the check (a dummy jackd at
  48000/256 and a JACK-Client client on it).
- `screenshot`: QEMU's screendump; virgl scanouts have no surface for it, then `grim` in the
  session (Plasma: spectacle).

- `-U`, `usb`: USB passthrough, below.

`tools/vm-base.sh [--variant V] ...` and `tools/vm-new.sh [--variant V] ...` keep working (their
default is still `desktop`); `vm.sh` wraps them.

## USB passthrough

A host USB device (a controller such as the Maschine JAM, `17cc:1500`) in the VM, as QEMU's
`usb-host` (libusb). The model is zynthian-ui's `tools/run_qemu.sh -U`.

- Devices are `VID:PID` as `lsusb` shows them (4 hex digits each, any case; stored lower case).
  The user's devices are read/write for the logged-in user (uaccess), so no root and no udev rule;
  without access QEMU can't open it (it gives up after 3 tries until the device is replugged).
  Needs QEMU's usb-host module (Arch: `qemu-hw-usb-host`; vm-run.sh checks when `-U` is given).
- Every start (also the base's work VM) adds an xHCI controller, `-device qemu-xhci,id=xhci`
  (bus `xhci.0`); there was no USB controller before (`-nodefaults`; tablet and keyboard are
  virtio-pci), so it conflicts with nothing. Each device is
  `-device usb-host,bus=xhci.0,vendorid=0xVID,productid=0xPID,id=usb-VID-PID`.
- `new ... -U VID:PID` (repeatable) stores the list in vm.env as `USB_DEVICES="17cc:1500 ..."`;
  `start` passes the stored devices through. `start NAME -U ...` replaces the stored list (and
  stores it), `-U none` clears it. `start` of a running VM changes nothing (a message to use
  `usb add`).
- A device that isn't plugged in doesn't stop QEMU: the `usb-host` device waits on the bus (`usb
  list`: `waiting (not on the host)`), and QEMU takes it when it shows up.
- `usb NAME add VID:PID` / `del VID:PID`: QMP `device_add` (driver `usb-host`, bus `xhci.0`, id
  `usb-VID-PID`) / `device_del` on the running VM's `qmp.sock`. Without `--save` only the running
  VM changes (the next start passes vm.env's list); `--save` also adds it to / removes it from
  `USB_DEVICES=`, and for a stopped VM it changes only vm.env. VMs started before this have no
  xHCI controller: `add` says so; stop and start them.
- `usb NAME list`, tab-separated: `VID:PID`, the QEMU id, the state (`attached`: the guest has it;
  `waiting (not on the host)`; `not in the VM`: stored but removed with `del`), `stored` / `not
  stored`. Stopped VM: the stored ones, state `stopped`. The state is QOM's `attached` property of
  `/machine/peripheral/usb-VID-PID`; `info usb` (human-monitor-command) lists waiting devices too.
- While the VM holds a device it is gone from the host (QEMU detaches the host's kernel driver; the
  host's ALSA/MIDI port disappears) until `usb del` or the VM stops.
- Replugging needs no `del`/`add`: QEMU's usb-host (hw/usb/host-libusb.c, checked in QEMU 11.2's
  source) scans the host's devices every 2 seconds (`usb_host_auto_check`) and opens every
  matching one that it doesn't hold; a device that is gone is closed (unplugged in the guest).
  So unplugging and replugging the JAM during a test brings it back in the guest within about 2 s.
  Only matching by vendor/product id does this for any port; the guest sees a new device each
  time (new USB address, the driver probes again). Two devices with the same VID:PID: one
  `usb-host` takes one of them (each id once: `usb-VID-PID`).

Tested (2026-12-26) without real devices: VID:PIDs not connected (1234:5678, abcd:ef01): QEMU
starts and waits, `info qtree` has the `usb-host` devices on `xhci.0`, `add`/`del`/`list` on the
running VM, `--save`, stop/start keeping vm.env's list, `-U none`. Not tested here: attaching a
real device and the replug (the source above).

## Paths and ports

| What | Where |
|---|---|
| VM root | `$ARCH_BUILDS_VM_ROOT`, default `/mnt/ssd860/qemu` |
| zynthian base | `arch-zynthian/arch-zynthian-YYYYMMDD[-N].qcow2` + `.info`, `.packages`; `arch-zynthian-current` |
| desktop base | `arch-base/arch-base-YYYYMMDD[-N].qcow2` + `.info`, `.packages`; `arch-base-current` |
| locks | `PREFIX/.lock` (create/refresh/gc), `arch-base/.lock.ports` (port allocation, both variants) |
| an overlay | `NAME/disk.qcow2`, `vm.env`, `qemu.pid`, `qmp.sock`, `serial.log`, `run.log` |
| base work VM | `arch-builds-zynthian-work` / `arch-builds-base-work` (only while create/refresh run) |

Host ports (127.0.0.1): SSH **2600+N** → guest 22, webconf **8800+N** → guest 8080, websocket
**9000+N** → guest 8370, with the first N where all three are free and in no other `*/vm.env`
under the VM root (qt6-port's VMs use 2400-2599/8200-8399/8600-8799; the fixed VMs are below 2400
and 8370-8499). Never host 8080 or 8370. Guest services listen on all addresses (QEMU's forward
connects to 10.0.2.15): webconf on 0.0.0.0:8080, zynthian's websocket through
`ZYNTHIAN_UI_WS_BIND=0.0.0.0` (its default is localhost only).

## Restarting zynthian

| What | How (in the guest) | What happens |
|---|---|---|
| restart the UI | `python3 - [TIMEOUT] < restart_ui.py` (zynthian-ui `tools/restart_ui.py`; from the host: `tools/vm.sh ssh NAME python3 - < .../tools/restart_ui.py`), or the CUIA `RESTART_UI` over OSC (UDP 1370) or the websocket | as on Nura: zynthian exits with 102, zynthian-ui's launcher loop starts it again inside the running cage; restart_ui.py waits for idle (`/STATUS/BUSY`), sends RESTART_UI, waits for the old PID to end and the new one to answer idle |
| restart the session | `sudo systemctl restart greetd` (also `sudo systemctl restart tinydm`: an alias, so zynthian-ui's `sync_ui.sh -r` works unchanged) | a new greetd: the autologin again (its once-per-boot run file is removed before each start), cage, the launcher, zynthian; reads `/etc/default/zynthian` |
| code from a checkout | zynthian-ui's `sync_ui.sh` into `/usr/share/zynthian/zynthian-ui` as on Nura, then one of the above | |

Scripts that look for zynthian with `pgrep -f zynthian_qt_main.py` (zynthian-desktop's "already
running" check, restart_ui.py) also match a shell whose command line contains that text, e.g.
`vm.sh ssh NAME 'pgrep -f zynthian_qt_main.py; ...'`: zynthian-desktop then refuses to start
after a session restart. Write such patterns as `zynthian_qt_main[.]py` or pipe the script in
(`vm.sh ssh NAME bash -s < script`).

## Switching to the testing branches (zynthian-ui-testing, zyncoder-testing)

The pacman group `zynthian-testing` has the packages built from the `testing` branches:
`zynthian-ui-testing` (hjanetzek/zynthian-ui `testing`) and `zyncoder-testing` (hjanetzek/zyncoder
`testing`, since 2026-12-21: new zyncore work lands there first, `ease` is the release branch).
Each provides its release package and conflicts with it; zynthian-ui-testing depends on
zyncoder-testing, so installing it brings zyncoder-testing along. In the guest:

```sh
yes | sudo pacman -S zynthian-ui-testing     # replaces zynthian-ui and zyncoder (both "Remove ...? [y/N]": y)
sudo systemctl restart greetd
yes | sudo pacman -S zynthian-ui zyncoder    # back; name zyncoder too: zyncoder-testing provides
sudo systemctl restart greetd                # zyncoder, so pacman -S zynthian-ui alone keeps it
```

(`sudo pacman -S zynthian-testing` installs the whole group, interactively.)

## Switching the UI: the Tk UI (zynthian-ui-tomita)

`zynthian-ui-tomita` (the Tk UI: upstream tomita with our proposals, hjanetzek/zynthian-ui
`strand/port`; [desktop.md](desktop.md) "zynthian's Tk UI as we propose it upstream") provides `zynthian-ui` and conflicts with it, so it replaces the
Qt UI in an overlay; zynthian-kiosk, zynthian-desktop, zynthian-webconf and uniwidgets depend on
`zynthian-ui` without a version and accept it. In the guest (`tools/vm.sh ssh NAME`):

```sh
sudo pacman -S zynthian-ui-tomita     # "Remove zynthian-ui? [y/N]": y (--noconfirm answers N: use `yes |`)
sudo systemctl restart greetd         # the kiosk starts the Tk UI (this tree has no zynthian_qt_main.py)
sudo pacman -S zynthian-ui            # back: "Remove zynthian-ui-tomita? [y/N]": y
sudo systemctl restart greetd
```

Non-interactively: `yes | sudo pacman -S zynthian-ui-tomita`. The kiosk falls back to Tk by
itself; `ZYNTHIAN_UI=tk` in `/etc/default/zynthian` isn't needed (and with zynthian-ui installed it
starts zynthian-ui's own Tk UI). Outside the kiosk (greetd stopped, an X server):
`zynthian-desktop --ui tk`, e.g. `xvfb-run -s "-screen 0 1280x800x24" zynthian-desktop --ui tk`.
The process is `python3 ./zynthian_main.py` (the Qt UI's is `zynthian_qt_main.py`); the log is the
same (`journalctl -t zynthian-kiosk`). Configuration and snapshots stay across the switch.

## A test run, for example

```sh
eval "$(tools/vm.sh new --owner qt6-port --purpose "pytest suite on the Qt UI" qt6-pytest-run)"
tools/vm.sh start qt6-pytest-run >/dev/null   # about 20 s to SSH; zynthian up about 10 s later
tools/vm.sh ssh qt6-pytest-run '. /etc/profile.d/zyntest.sh; . /opt/jack/env.sh;
    cd ~/zynthian-ui-test/TREE && xvfb-run -a python3 -m pytest -q'
curl -s http://127.0.0.1:$WEB_PORT/login >/dev/null && echo webconf OK   # login: user / raspberry
tools/vm.sh ssh qt6-pytest-run python3 - 120 < ~/bastel/github/zynthian-ui/tools/restart_ui.py
tools/vm.sh screenshot qt6-pytest-run /tmp/qt6-pytest-run.png
tools/vm.sh stop qt6-pytest-run && tools/vm.sh rm qt6-pytest-run
```

## Measured

2026-12-15, [iterations.md](iterations.md) 20: base `arch-zynthian-20261215-3` 3.0 GB allocated
(681 packages, 40 GB virtual disk); `create` about 4 minutes, `refresh` under a minute when
nothing changed; an overlay boots to SSH in about 20 s (systemd: 11 s), zynthian's Qt UI is up
shortly after; RESTART_UI 3 s, a greetd restart 2-6 s; `stop` 4 s.
