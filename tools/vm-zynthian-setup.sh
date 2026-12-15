#!/bin/bash
# Inside the VM, as root: the lean zynthian test VM base (tools/vm-base.sh --variant zynthian runs
# it over SSH at create and refresh; idempotent). FOR TEST VMs ONLY, never for a device image:
# passwordless sudo, a known password, no firewall, the websocket on all addresses.
#
#   vm-zynthian-setup.sh [all|deps] [USER]
#
#   all   (default) everything below
#   deps  only the test dependencies (packages, /opt/jack, the venv): tools/vm.sh setup-deps NAME
#
# What "all" makes (docs/test-vm.md):
#   - no KDE/SDDM: greetd logs USER in by itself (initial_session) into cage, which runs
#     zynthian-desktop (zynthian-ui's launcher desktop/zynthian_desktop.sh with its restart loop:
#     RESTART_UI restarts zynthian inside the running cage) with the Qt UI full-screen on Wayland,
#     as nura-builds' kiosk session (postmarketos-ui-zynthian: zynthian-session.sh, /etc/cage-ui/
#     zynthian.sh): the first run, the audio wait, ZYNTHIAN_FULLSCREEN, ZYNTHIAN_UI_SCALE=auto,
#     QT_QPA_PLATFORM=wayland, no window decorations, ZYNTHIAN_UI_WS_BIND=0.0.0.0 (the forwarded
#     websocket port reaches the UI)
#   - `systemctl restart greetd` (or `tinydm`, an alias: zynthian-ui's sync_ui.sh -r) restarts the
#     whole session; greetd's once-per-boot run file is removed before each start
#   - PipeWire with pipewire-jack and WirePlumber, rtkit, the realtime and audio groups
#   - zynthian-desktop (zynthian-ui, uniwidgets, the engines and plugins of the factory snapshots),
#     drivenbymoss (controller drivers, as Nura's image), zynthian-webconf as a user service
#     (port 8080, lingering: from boot), grim, from the
#     arch-builds repository (key + [arch-builds] before [core], as docs/desktop.md)
#   - sshd key login only; passwordless sudo for USER (sudoers.d); USER's password "raspberry"
#     (as Nura's images: the webconf login); no firewall (nftables/iptables/firewalld masked)
#   - the ALSA sequencer on the 1 ms system timer, cloud-init off after the first boot
#   - the test dependencies ("deps")
set -euo pipefail
mode=${1:-all}
user=${2:-user}
home=$(getent passwd "$user" | cut -d: -f6)
[ -n "$home" ] || { echo "no user $user" >&2; exit 1; }

# zynthian-ui's test suite (tools/test_vm.sh setup-deps, Alpine's list there) in Arch's names.
# pipewire-jack has the JACK headers and jack.pc; tk for tkinter
test_packages=(base-devel cmake pkgconf python python-pip python-pytest python-pytest-timeout
	python-pytest-cov ruff git rsync xorg-server-xvfb xorg-xauth ttf-dejavu mesa
	pipewire-jack alsa-lib liblo libsndfile libsamplerate rubberband fftw nlohmann-json
	python-cffi python-cairosvg python-jsonschema tk)
# Not packaged in Arch, not vendored by zynthian-ui (the Tk UI's audio file widget): PyPI, in the venv
pip_packages=(moderngl-window pyopengltk)

add_repo() {
	grep -q '^\[arch-builds\]' /etc/pacman.conf && return 0
	curl -fsSL -o /tmp/arch-builds.asc https://raw.githubusercontent.com/hjanetzek/arch-builds/main/keys/arch-builds.asc
	pacman-key --init >/dev/null 2>&1 || true
	pacman-key --add /tmp/arch-builds.asc
	pacman-key --lsign-key 42B659DCF79126CDDCA7F28A78B1BEB69719E799
	sed -i '0,/^\[core\]/s//[arch-builds]\nServer = https:\/\/github.com\/hjanetzek\/arch-builds\/releases\/download\/$arch\n\n[core]/' /etc/pacman.conf
}

deps() {
	# only what's missing (pacman -S --needed prints "is up to date -- skipping" for every other one)
	mapfile -t missing < <(pacman -T "${test_packages[@]}" || true)
	[ ${#missing[@]} -eq 0 ] || pacman -S --noconfirm --needed "${missing[@]}"

	# A private jackd for the native tests (jackd -d dummy): jack2 conflicts with pipewire-jack (both
	# provide libjack.so.0), which zynthian depends on, so jack2's package is unpacked into
	# /opt/jack, not installed. Nothing uses it unless asked: /usr/local/bin/jackd (a wrapper) runs
	# it with its own libraries, and clients that should talk to it need /opt/jack/env.sh
	# (LD_LIBRARY_PATH=/opt/jack/usr/lib; else they load pipewire-jack's libjack and talk to PipeWire)
	t=$(mktemp -d)
	url=$(pacman -Sddp jack2 | tail -n 1)
	f=${url##*/}
	if [ "$(cat /opt/jack/.pkg 2>/dev/null)" != "$f" ]; then
		curl -fsSL -o "$t/$f" "$url"
		curl -fsSL -o "$t/$f.sig" "$url.sig"
		pacman-key --verify "$t/$f.sig" "$t/$f" >/dev/null 2>&1 || { echo "$f: bad signature" >&2; exit 1; }
		rm -rf /opt/jack
		mkdir -p /opt/jack
		bsdtar -xf "$t/$f" -C /opt/jack --exclude .PKGINFO --exclude .BUILDINFO --exclude .MTREE --exclude .INSTALL
		echo "$f" >/opt/jack/.pkg
	fi
	rm -rf "$t"
	test -x /opt/jack/usr/bin/jackd
	[ -e /opt/jack/usr/lib/libjack.so ] || ln -s libjack.so.0 /opt/jack/usr/lib/libjack.so
	cat >/opt/jack/env.sh <<'EOF'
# jack2 unpacked from its Arch package (tools/vm-zynthian-setup.sh deps), not installed: it conflicts
# with pipewire-jack. Source this for JACK clients that should use a private jackd
# (jackd -d dummy) instead of PipeWire: jack2's libjack first.
export LD_LIBRARY_PATH=/opt/jack/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
export JACK_DRIVER_DIR=/opt/jack/usr/lib/jack
EOF
	cat >/usr/local/bin/jackd <<'EOF'
#!/bin/sh
# jackd of the test VM (tools/vm-zynthian-setup.sh): jack2 unpacked into /opt/jack (it conflicts
# with pipewire-jack). Clients that should connect to it: . /opt/jack/env.sh first.
. /opt/jack/env.sh
exec /opt/jack/usr/bin/jackd "$@"
EOF
	chmod 755 /usr/local/bin/jackd
	# its libraries must all resolve (jack2's dependencies that pipewire-jack doesn't pull in)
	missing=$(LD_LIBRARY_PATH=/opt/jack/usr/lib ldd /opt/jack/usr/bin/jackd /opt/jack/usr/lib/jack/jack_dummy.so | grep 'not found' || true)
	[ -z "$missing" ] || { echo "/opt/jack: $missing" >&2; exit 1; }

	# The venv of the test runs: the system's modules, the ones zynthian-ui vendors
	# (/usr/share/zynthian/python, a .pth) and from PyPI what neither has
	runuser -u "$user" -- bash -c '
		set -e
		[ -x ~/zyntest-venv/bin/python3 ] || python3 -m venv --system-site-packages ~/zyntest-venv
		echo /usr/share/zynthian/python >"$(~/zyntest-venv/bin/python3 -c "import sysconfig; print(sysconfig.get_path(\"purelib\"))")/zynthian.pth"
		~/zyntest-venv/bin/pip install -q --disable-pip-version-check '"${pip_packages[*]}"'
		~/zyntest-venv/bin/python3 -c "import jack, pyliblo3, oyaml, lilv, numpy, PySide6, tkinter, pytest, moderngl_window"'
	cat >/etc/profile.d/zyntest.sh <<'EOF'
# zynthian-ui test VM (tools/vm-zynthian-setup.sh): the venv with the system's modules and the ones
# zynthian-ui vendors. Not jack2's libjack: for a private jackd, . /opt/jack/env.sh as well.
export VIRTUAL_ENV=$HOME/zyntest-venv
export PATH=$VIRTUAL_ENV/bin:$PATH
EOF

	# The check: a dummy jackd and a JACK-Client client on it, both with jack2's libjack
	runuser -u "$user" -- bash -c '
		. /opt/jack/env.sh
		rm -rf /dev/shm/jack_db-$(id -u) /dev/shm/jack-$(id -u)
		jackd --no-realtime -n zyntest_setup -d dummy -r 48000 -p 256 >/tmp/zyntest_setup_jackd.log 2>&1 &
		timeout 60 ~/zyntest-venv/bin/python3 - <<EOF
import time, jack
jack.set_error_function(lambda msg: None)
for _ in range(100):
    try:
        c = jack.Client("probe", servername="zyntest_setup", no_start_server=True)
        break
    except jack.JackError:
        time.sleep(0.05)
else:
    raise SystemExit("no jackd")
print("jackd OK: %d Hz, %d frames per period" % (c.samplerate, c.blocksize))
assert (c.samplerate, c.blocksize) == (48000, 256)
c.close()
EOF
		r=$?; kill $! 2>/dev/null; wait 2>/dev/null; exit $r'
	echo "test dependencies done"
}

if [ "$mode" = deps ]; then
	pacman -Sy --noconfirm >/dev/null
	deps
	pacman -Scc --noconfirm >/dev/null 2>&1 || true
	exit 0
fi
[ "$mode" = all ] || { echo "usage: vm-zynthian-setup.sh [all|deps] [USER]" >&2; exit 2; }

sed -i 's/^#\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
locale-gen >/dev/null
echo LANG=en_US.UTF-8 >/etc/locale.conf
hostnamectl hostname arch-zynthian 2>/dev/null || echo arch-zynthian >/etc/hostname

add_repo
# pipewire-jack named: zynthian-desktop's "jack" would otherwise be offered as jack2
pacman -Syu --noconfirm --needed \
	greetd cage xorg-xwayland grim wlr-randr qt6-wayland mesa noto-fonts socat \
	pipewire pipewire-alsa pipewire-jack wireplumber rtkit alsa-utils realtime-privileges \
	zynthian-desktop zynthian-webconf uniwidgets drivenbymoss

# The user: real-time and audio groups (zynthian-desktop's docs), the password for the webconf
# login (Nura's images: raspberry), passwordless sudo (cloud-init's too, here as a file of ours)
usermod -aG realtime,audio,video,input "$user"
echo "$user:raspberry" | chpasswd
cat >/etc/sudoers.d/90-test-vm-user <<EOF
# tools/vm-zynthian-setup.sh: a TEST VM only (never a device image): passwordless sudo
$user ALL=(ALL) NOPASSWD: ALL
EOF
chmod 440 /etc/sudoers.d/90-test-vm-user
visudo -cq

# sshd: keys only (the password is for webconf); every connection comes from QEMU's NAT gateway
# (10.0.2.2): no per-source penalties
cat >/etc/ssh/sshd_config.d/10-arch-builds-vm.conf <<'EOF'
# tools/vm-zynthian-setup.sh: key login only; all connections come from QEMU's NAT gateway
PasswordAuthentication no
KbdInteractiveAuthentication no
PerSourcePenalties no
EOF
systemctl enable sshd.service

# The kiosk session: cage runs /usr/local/bin/zynthian-kiosk; logs in the journal (zynthian-kiosk)
cat >/usr/local/bin/zynthian-cage <<'EOF'
#!/bin/sh
# greetd's session (tools/vm-zynthian-setup.sh): cage full-screen with zynthian, as Nura's kiosk
export XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=cage
export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
# -d: no client-side decorations; -s: VT switching
exec systemd-cat -t zynthian-kiosk cage -d -s -- /usr/local/bin/zynthian-kiosk
EOF
cat >/usr/local/bin/zynthian-kiosk <<'EOF'
#!/bin/bash
# In cage (tools/vm-zynthian-setup.sh): zynthian's Qt UI full-screen, as nura-builds' kiosk session
# (postmarketos-ui-zynthian zynthian-session.sh + /etc/cage-ui/zynthian.sh). Settings:
# /etc/default/zynthian (ZYNTHIAN_UI, ZYNTHIAN_OUTPUT_SCALE, ZYNTHIAN_OUTPUT_MODE, ...), read at
# each session start: sudo systemctl restart greetd.
set -u
ZYNTHIAN_UI=qt
[ -f /etc/default/zynthian ] && . /etc/default/zynthian
[ -f /usr/share/zynthian/zynthian-ui/zynthian_qt_main.py ] || ZYNTHIAN_UI=tk
export ZYNTHIAN_UI
[ -z "${ZYNTHIAN_QT_THEME:-}" ] || export ZYNTHIAN_QT_THEME

# After a session restart (systemctl restart greetd) the old zynthian may still be shutting down
# (the launcher got SIGHUP): wait for it, or zynthian-desktop says "already running" and ends
for _ in $(seq 150); do pgrep -u "$(id -u)" -f 'zynthian_qt_main\.py|zynthian_main\.py' >/dev/null || break; sleep 0.2; done

# The user's configuration and data directories (as webconf's first start would)
/usr/share/zynthian/zynthian-ui/desktop/zynthian_firstrun.sh || true
# PipeWire's default sink (WirePlumber sets it up after the login), up to 10 s
for _ in $(seq 100); do wpctl inspect @DEFAULT_AUDIO_SINK@ >/dev/null 2>&1 && break; sleep 0.1; done

# The output: mode, rotation, scale (in a VM scale 1, the size of vm-run.sh's -R)
outputs() { wlr-randr --json 2>/dev/null | python3 -c 'import json,sys; [print(o["name"]) for o in json.load(sys.stdin) if o.get("enabled")]'; }
for o in $(outputs); do
	[ -z "${ZYNTHIAN_OUTPUT_MODE:-}" ] || wlr-randr --output "$o" --custom-mode "$ZYNTHIAN_OUTPUT_MODE" || true
	[ -z "${ZYNTHIAN_OUTPUT_TRANSFORM:-}" ] || wlr-randr --output "$o" --transform "$ZYNTHIAN_OUTPUT_TRANSFORM" || true
	[ -z "${ZYNTHIAN_OUTPUT_SCALE:-}" ] || [ "$ZYNTHIAN_UI" != qt ] || wlr-randr --output "$o" --scale "$ZYNTHIAN_OUTPUT_SCALE" || true
done

export ZYNTHIAN_FULLSCREEN=1 ZYNTHIAN_UI_SCALE=auto
export QT_QPA_PLATFORM=wayland QT_WAYLAND_DISABLE_WINDOWDECORATION=1
# The UI's websocket (8370) on all addresses: QEMU's forward connects to the guest's 10.0.2.15, not
# to its localhost (zynthian-ui tools/qemu_setup.sh does the same on Nura). Test VMs only.
export ZYNTHIAN_UI_WS_BIND=${ZYNTHIAN_UI_WS_BIND:-0.0.0.0}
# zynthian-desktop: the JACK check, PipeWire's period, the engine rescan; then zynthian-ui's
# launcher with its restart loop (RESTART_UI, exit status 100/102: zynthian starts again here)
exec zynthian-desktop
EOF
chmod 755 /usr/local/bin/zynthian-cage /usr/local/bin/zynthian-kiosk
[ -f /etc/default/zynthian ] || cat >/etc/default/zynthian <<'EOF'
# The zynthian test VM's session (/usr/local/bin/zynthian-kiosk), read at each session start:
# sudo systemctl restart greetd. As Nura's /etc/default/zynthian.

# UI: qt or tk
ZYNTHIAN_UI=qt
# Output scale for the Qt UI (wlr-randr --scale; empty: 1)
#ZYNTHIAN_OUTPUT_SCALE=
# Output mode WxH (wlr-randr --custom-mode; default: the VM's screen, vm.sh start -R)
#ZYNTHIAN_OUTPUT_MODE=1280x800
#ZYNTHIAN_QT_THEME=
EOF

# greetd: USER logged in by itself into the kiosk (initial_session); no profile sourcing (the test
# venv's /etc/profile.d/zyntest.sh is for SSH shells)
cat >/etc/greetd/config.toml <<EOF
# tools/vm-zynthian-setup.sh: the zynthian test VM logs in by itself into cage with zynthian
[terminal]
vt = 1

[general]
source_profile = false

[initial_session]
command = "/usr/local/bin/zynthian-cage"
user = "$user"

[default_session]
command = "agreety --cmd /usr/local/bin/zynthian-cage"
user = "greeter"
EOF
# initial_session runs once per boot (greetd's run file): again at each greetd start, so that
# `systemctl restart greetd` restarts the kiosk; real-time limits as Nura's tinydm drop-in
install -d /etc/systemd/system/greetd.service.d
cat >/etc/systemd/system/greetd.service.d/50-zynthian-vm.conf <<'EOF'
# tools/vm-zynthian-setup.sh: the kiosk at every greetd start (restart = a new session)
[Service]
ExecStartPre=-/usr/bin/rm -f /run/greetd.run
LimitRTPRIO=95
LimitNICE=-19
LimitMEMLOCK=infinity
EOF
# `systemctl restart tinydm` (Nura's display manager; zynthian-ui's sync_ui.sh -r) restarts greetd
ln -sfn /usr/lib/systemd/system/greetd.service /etc/systemd/system/tinydm.service
systemctl daemon-reload
systemctl enable greetd.service
systemctl set-default graphical.target

# The user's services from boot (linger): PipeWire, WirePlumber, zynthian-webconf on 8080
loginctl enable-linger "$user"
systemctl --global enable zynthian-webconf.service

# The ALSA sequencer's queues on the 1 ms system timer, not the HR timer (zynthian-ui's
# tools/qemu_setup.sh: every HR timer tick is a VM exit)
cat >/etc/modprobe.d/snd-seq-timer.conf <<'EOF'
# tools/vm-zynthian-setup.sh: ALSA sequencer queues on the 1 ms system timer (VM exits)
options snd-seq seq_default_timer_device=0
EOF
echo 0 >/sys/module/snd_seq/parameters/seq_default_timer_device 2>/dev/null || true

# No firewall (test VMs only; the user's decision 2026-12-15): Arch has none active by default;
# whichever of these is installed is stopped, disabled and masked, and rules flushed
for s in nftables iptables ip6tables firewalld ufw; do
	if systemctl cat "$s.service" >/dev/null 2>&1; then
		systemctl disable -q --now "$s.service" 2>/dev/null || true
		systemctl mask -q "$s.service"
	fi
done
command -v nft >/dev/null && nft flush ruleset 2>/dev/null || true

# The user's directories now (webconf starts from boot and reads them)
runuser -u "$user" -- env HOME="$home" /usr/share/zynthian/zynthian-ui/desktop/zynthian_firstrun.sh >/dev/null

deps

# cloud-init did its job (user, key, the root filesystem grown): off from now on
touch /etc/cloud/cloud-init.disabled

pacman -Scc --noconfirm >/dev/null 2>&1 || true
rm -rf /var/cache/pacman/pkg/*
journalctl -q --vacuum-time=1s >/dev/null 2>&1 || true
fstrim -a >/dev/null 2>&1 || true
echo "zynthian setup done"
