#!/bin/bash
# Inside the VM, as root: the lean zynthian test VM base (tools/vm-base.sh --variant zynthian runs
# it over SSH at create and refresh, tools/zynthian-kiosk.sh sent in front of it; idempotent). FOR
# TEST VMs ONLY, never for a device or public image (that is tools/image-qemu.sh): passwordless
# sudo, SSH keys only, no firewall, the websocket on all addresses.
#
#   vm-zynthian-setup.sh [all|deps] [USER]
#
#   all   (default) everything below
#   deps  only the test dependencies (packages, /opt/jack, the venv): tools/vm.sh setup-deps NAME
#
# What "all" makes (docs/test-vm.md):
#   - the kiosk shared with the public image: the arch-builds repository and the package
#     zynthian-kiosk (greetd -> cage -> zynthian-desktop with the Qt UI, PipeWire + pipewire-jack,
#     webconf on 8080), and tools/zynthian-kiosk.sh's per-machine part (zynthian-kiosk-setup USER,
#     USER's password "raspberry", the ALSA sequencer timer)
#   - test VM only: ZYNTHIAN_UI_WS_BIND=0.0.0.0 in /etc/default/zynthian (the forwarded websocket
#     port reaches the UI); sshd key login only; passwordless sudo for USER (sudoers.d); no
#     firewall (nftables/iptables/firewalld masked); cloud-init off after the first boot
#   - the test dependencies ("deps")
set -euo pipefail
mode=${1:-all}
user=${2:-user}
home=$(getent passwd "$user" | cut -d: -f6)
[ -n "$home" ] || { echo "no user $user" >&2; exit 1; }
# the shared kiosk part: sent in front of this script (bash -s), or beside it
declare -F kiosk_setup >/dev/null || . "$(dirname "$0")/zynthian-kiosk.sh"

# zynthian-ui's test suite (tools/test_vm.sh setup-deps, Alpine's list there) in Arch's names.
# pipewire-jack has the JACK headers and jack.pc; tk for tkinter
test_packages=(base-devel cmake pkgconf python python-pip python-pytest python-pytest-timeout
	python-pytest-cov ruff git rsync xorg-server-xvfb xorg-xauth ttf-dejavu mesa
	pipewire-jack alsa-lib liblo libsndfile libsamplerate rubberband fftw nlohmann-json
	python-cffi python-cairosvg python-jsonschema tk)
# Not packaged in Arch, not vendored by zynthian-ui (the Tk UI's audio file widget): PyPI, in the venv
pip_packages=(moderngl-window pyopengltk)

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

kiosk_locale arch-zynthian
kiosk_add_repo
pacman -Syu --noconfirm --needed "${kiosk_packages[@]}"
kiosk_setup "$user" "the zynthian test VM"

# A base from before the package (its /etc/default/zynthian came from the old script, the
# package's is beside it as .pacnew): the package's, with the test VM's setting below
[ ! -f /etc/default/zynthian.pacnew ] || mv -f /etc/default/zynthian.pacnew /etc/default/zynthian

# Test VM only: the websocket on all addresses (QEMU's forward connects to the guest's 10.0.2.15,
# not to its localhost; zynthian-ui's tools/qemu_setup.sh does the same on Nura)
if grep -q '^#\?ZYNTHIAN_UI_WS_BIND=' /etc/default/zynthian; then
	sed -i 's/^#\?ZYNTHIAN_UI_WS_BIND=.*/ZYNTHIAN_UI_WS_BIND=0.0.0.0/' /etc/default/zynthian
else
	printf '# test VM: the websocket on all addresses\nZYNTHIAN_UI_WS_BIND=0.0.0.0\n' >>/etc/default/zynthian
fi

# passwordless sudo (cloud-init's too, here as a file of ours)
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

# No firewall (test VMs only; the user's decision 2026-12-15): Arch has none active by default;
# whichever of these is installed is stopped, disabled and masked, and rules flushed
for s in nftables iptables ip6tables firewalld ufw; do
	if systemctl cat "$s.service" >/dev/null 2>&1; then
		systemctl disable -q --now "$s.service" 2>/dev/null || true
		systemctl mask -q "$s.service"
	fi
done
command -v nft >/dev/null && nft flush ruleset 2>/dev/null || true

deps

# cloud-init did its job (user, key, the root filesystem grown): off from now on
touch /etc/cloud/cloud-init.disabled

pacman -Scc --noconfirm >/dev/null 2>&1 || true
rm -rf /var/cache/pacman/pkg/*
journalctl -q --vacuum-time=1s >/dev/null 2>&1 || true
fstrim -a >/dev/null 2>&1 || true
echo "zynthian setup done"
