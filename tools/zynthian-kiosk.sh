# zynthian's kiosk on Arch (sourced, functions only), shared by the zynthian test VM
# (tools/vm-zynthian-setup.sh, run over SSH in a booted VM: tools/vm-base.sh and vm.sh send this
# file in front of it) and the public QEMU image (tools/image-qemu/setup.sh, in a chroot without
# a running systemd). docs/test-vm.md, docs/qemu-image.md.
#
# What kiosk_setup makes:
#   - greetd logs USER in by itself (initial_session) into cage, which runs zynthian-desktop
#     (zynthian-ui's launcher desktop/zynthian_desktop.sh with its restart loop: RESTART_UI
#     restarts zynthian inside the running cage) with the Qt UI full-screen on Wayland, as
#     nura-builds' kiosk session (postmarketos-ui-zynthian: zynthian-session.sh, /etc/cage-ui/
#     zynthian.sh): the first run, the audio wait, ZYNTHIAN_FULLSCREEN, ZYNTHIAN_UI_SCALE=auto,
#     QT_QPA_PLATFORM=wayland, no window decorations; ZYNTHIAN_UI_WS_BIND from /etc/default/zynthian
#     (unset: zynthian's default, the websocket on localhost only)
#   - `systemctl restart greetd` (or `tinydm`, an alias: zynthian-ui's sync_ui.sh -r) restarts the
#     whole session; greetd's once-per-boot run file is removed before each start
#   - USER in realtime, audio, video, input; the password "raspberry" (Nura's images: the webconf
#     and, in the public image, the SSH and sudo password)
#   - PipeWire user services and zynthian-webconf (port 8080) from boot (lingering)
#   - the ALSA sequencer on the 1 ms system timer (VM exits)

# The kiosk's packages (pipewire-jack named: zynthian-desktop's "jack" would otherwise be offered as
# jack2). As Nura's kiosk (postmarketos-ui-zynthian's depends): zynthian-lv2-plugins (the LV2
# plugins zynthian enables by default), drivenbymoss (controller drivers), anton-ctrl, jq,
# zynthian-help; plus nura's own engines (eDrumSynth, FM1Player, mTrio/mAnalog: enabled by
# zynthian-sys-config's defaults). Not packaged here: gigtools, jack_capture. No noto-fonts (107 MB;
# the public image's 2 GiB limit): zynthian-ui brings its fonts, DejaVu comes with the dependencies
kiosk_packages=(greetd cage xorg-xwayland grim wlr-randr qt6-wayland mesa socat jq
	pipewire pipewire-alsa pipewire-jack wireplumber rtkit alsa-utils realtime-privileges
	zynthian-desktop zynthian-webconf zynthian-sys-config zynthian-help uniwidgets drivenbymoss
	zynthian-lv2-plugins anton-ctrl edrumsynth-lv2 fm1player-lv2 mdt-va-lv2)

arch_builds_key=42B659DCF79126CDDCA7F28A78B1BEB69719E799

# kiosk_online: a running systemd (a booted VM), not a chroot
kiosk_online() { [ -d /run/systemd/system ]; }

# kiosk_repo_section [PACMAN_CONF]: [arch-builds] before [core] (docs/desktop.md), once
kiosk_repo_section() {
	local conf=${1:-/etc/pacman.conf}
	grep -q '^\[arch-builds\]' "$conf" && return 0
	sed -i '0,/^\[core\]/s//[arch-builds]\nServer = https:\/\/github.com\/hjanetzek\/arch-builds\/releases\/download\/$arch\n\n[core]/' "$conf"
}

# kiosk_add_repo: the key (from the repository's main branch) and the section, in a booted system
kiosk_add_repo() {
	grep -q '^\[arch-builds\]' /etc/pacman.conf && return 0
	curl -fsSL -o /tmp/arch-builds.asc https://raw.githubusercontent.com/hjanetzek/arch-builds/main/keys/arch-builds.asc
	pacman-key --init >/dev/null 2>&1 || true
	pacman-key --add /tmp/arch-builds.asc
	pacman-key --lsign-key "$arch_builds_key"
	kiosk_repo_section
}

kiosk_locale() {
	local host=$1
	sed -i 's/^#\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
	locale-gen >/dev/null
	echo LANG=en_US.UTF-8 >/etc/locale.conf
	if kiosk_online; then hostnamectl hostname "$host" 2>/dev/null || echo "$host" >/etc/hostname
	else echo "$host" >/etc/hostname; fi
}

# kiosk_setup USER WHAT: WHAT names the setup in the files' comments (e.g. "the zynthian test VM")
kiosk_setup() {
	local user=$1 what=$2 home
	home=$(getent passwd "$user" | cut -d: -f6)
	[ -n "$home" ] || { echo "no user $user" >&2; return 1; }

	# real-time and audio groups (zynthian-desktop's docs); the password for webconf's login
	# (Nura's images: raspberry)
	usermod -aG realtime,audio,video,input "$user"
	echo "$user:raspberry" | chpasswd
	# no sudo lecture at the first use
	printf '%s\n' '# arch-builds tools/zynthian-kiosk.sh' 'Defaults lecture=never' >/etc/sudoers.d/05-no-lecture
	chmod 440 /etc/sudoers.d/05-no-lecture
	visudo -cq

	# The session: cage runs /usr/local/bin/zynthian-kiosk; logs in the journal (zynthian-kiosk)
	cat >/usr/local/bin/zynthian-cage <<'EOF'
#!/bin/sh
# greetd's session (arch-builds tools/zynthian-kiosk.sh): cage full-screen with zynthian, as Nura's kiosk
export XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=cage
export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
# cage's own environment (/etc/default/zynthian is read inside cage, too late for it), as Nura's
# 61-zynthian-cage-env.sh: under QEMU a software cursor (virtio-gpu's hardware cursor plane shows
# upside down or not at all in QEMU's GTK window with gl=on on some hosts), then
# /etc/default/zynthian-cage (absent by default: VAR=value lines, exported; its values win, e.g.
# WLR_NO_HARDWARE_CURSORS=0; skipped after a syntax error, which would end this shell)
case "$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null)" in
QEMU*) export WLR_NO_HARDWARE_CURSORS=1 ;;
esac
if [ -f /etc/default/zynthian-cage ]; then
	if sh -n /etc/default/zynthian-cage; then
		set -a
		. /etc/default/zynthian-cage
		set +a
	else
		echo "zynthian-cage: syntax error in /etc/default/zynthian-cage, not sourced" | systemd-cat -t zynthian-kiosk -p warning
	fi
fi
# -d: no client-side decorations; -s: VT switching
exec systemd-cat -t zynthian-kiosk cage -d -s -- /usr/local/bin/zynthian-kiosk
EOF
	cat >/usr/local/bin/zynthian-kiosk <<'EOF'
#!/bin/bash
# In cage (arch-builds tools/zynthian-kiosk.sh): zynthian's Qt UI full-screen, as nura-builds' kiosk
# session (postmarketos-ui-zynthian zynthian-session.sh + /etc/cage-ui/zynthian.sh). Settings:
# /etc/default/zynthian (ZYNTHIAN_UI, ZYNTHIAN_OUTPUT_SCALE, ZYNTHIAN_OUTPUT_MODE,
# ZYNTHIAN_UI_WS_BIND, ...), read at each session start: sudo systemctl restart greetd.
set -u
ZYNTHIAN_UI=qt
[ -f /etc/default/zynthian ] && . /etc/default/zynthian
[ -f /usr/share/zynthian/zynthian-ui/zynthian_qt_main.py ] || ZYNTHIAN_UI=tk
export ZYNTHIAN_UI
[ -z "${ZYNTHIAN_QT_THEME:-}" ] || export ZYNTHIAN_QT_THEME
# The UI's websocket (8370): zynthian's default is localhost only (remote clients use webconf's
# bridge ws://HOST:8080/zynws); the test VMs set 0.0.0.0 (QEMU's forward connects to 10.0.2.15)
[ -z "${ZYNTHIAN_UI_WS_BIND:-}" ] || export ZYNTHIAN_UI_WS_BIND

# After a session restart (systemctl restart greetd) the old zynthian may still be shutting down
# (the launcher got SIGHUP): wait for it, or zynthian-desktop says "already running" and ends
for _ in $(seq 150); do pgrep -u "$(id -u)" -f 'zynthian_qt_main\.py|zynthian_main\.py' >/dev/null || break; sleep 0.2; done

# The user's configuration and data directories (as webconf's first start would)
/usr/share/zynthian/zynthian-ui/desktop/zynthian_firstrun.sh || true
# PipeWire's default sink (WirePlumber sets it up after the login), up to 10 s
for _ in $(seq 100); do wpctl inspect @DEFAULT_AUDIO_SINK@ >/dev/null 2>&1 && break; sleep 0.1; done

# The output mode in a VM (as Nura's zynthian-session.sh): QEMU's GTK window reports its first
# size, the firmware's 640x480, as the preferred mode, so without ZYNTHIAN_OUTPUT_MODE the size
# comes from the SMBIOS SKU "nura-screen=WxH" (or "zynthian-screen=WxH": zynthian-ui's run_qemu.sh
# -R, arch-builds' vm-run.sh -R), else 1280x800. Real hardware: its preferred mode.
if [ -z "${ZYNTHIAN_OUTPUT_MODE:-}" ]; then
	case "$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null)" in
	QEMU*)
		ZYNTHIAN_OUTPUT_MODE=$(sed -n 's/^\(nura\|zynthian\)-screen=\([0-9]*x[0-9]*\)$/\2/p' /sys/class/dmi/id/product_sku 2>/dev/null)
		ZYNTHIAN_OUTPUT_MODE=${ZYNTHIAN_OUTPUT_MODE:-1280x800}
		;;
	esac
fi

# The output: mode, rotation, scale (in a VM scale 1, at the VM's screen size)
outputs() { wlr-randr --json 2>/dev/null | python3 -c 'import json,sys; [print(o["name"]) for o in json.load(sys.stdin) if o.get("enabled")]'; }
for o in $(outputs); do
	[ -z "${ZYNTHIAN_OUTPUT_MODE:-}" ] || wlr-randr --output "$o" --custom-mode "$ZYNTHIAN_OUTPUT_MODE" || true
	[ -z "${ZYNTHIAN_OUTPUT_TRANSFORM:-}" ] || wlr-randr --output "$o" --transform "$ZYNTHIAN_OUTPUT_TRANSFORM" || true
	[ -z "${ZYNTHIAN_OUTPUT_SCALE:-}" ] || [ "$ZYNTHIAN_UI" != qt ] || wlr-randr --output "$o" --scale "$ZYNTHIAN_OUTPUT_SCALE" || true
done

export ZYNTHIAN_FULLSCREEN=1 ZYNTHIAN_UI_SCALE=auto
export QT_QPA_PLATFORM=wayland QT_WAYLAND_DISABLE_WINDOWDECORATION=1
# zynthian-desktop: the JACK check, PipeWire's period, the engine rescan; then zynthian-ui's
# launcher with its restart loop (RESTART_UI, exit status 100/102: zynthian starts again here)
exec zynthian-desktop
EOF
	chmod 755 /usr/local/bin/zynthian-cage /usr/local/bin/zynthian-kiosk
	[ -f /etc/default/zynthian ] || cat >/etc/default/zynthian <<EOF
# zynthian's kiosk session (/usr/local/bin/zynthian-kiosk) in $what, read at each session
# start: sudo systemctl restart greetd. As Nura's /etc/default/zynthian.

# UI: qt or tk
ZYNTHIAN_UI=qt
# Output scale for the Qt UI (wlr-randr --scale; empty: 1)
#ZYNTHIAN_OUTPUT_SCALE=
# Output mode WxH (wlr-randr --custom-mode). Default under QEMU: the SMBIOS SKU nura-screen=WxH or
# zynthian-screen=WxH (run_qemu.sh -R, vm.sh start -R), else 1280x800; on hardware its preferred mode
#ZYNTHIAN_OUTPUT_MODE=1280x800
#ZYNTHIAN_QT_THEME=
# The UI's websocket (port 8370) on all addresses (default: localhost only; from outside through
# webconf's bridge ws://HOST:8080/zynws)
#ZYNTHIAN_UI_WS_BIND=0.0.0.0
EOF

	# greetd: USER logged in by itself into the kiosk (initial_session); no profile sourcing
	cat >/etc/greetd/config.toml <<EOF
# arch-builds tools/zynthian-kiosk.sh: $what logs in by itself into cage with zynthian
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
	rm -f /etc/systemd/system/greetd.service.d/50-zynthian-vm.conf
	cat >/etc/systemd/system/greetd.service.d/50-zynthian-kiosk.conf <<'EOF'
# arch-builds tools/zynthian-kiosk.sh: the kiosk at every greetd start (restart = a new session)
[Service]
ExecStartPre=-/usr/bin/rm -f /run/greetd.run
LimitRTPRIO=95
LimitNICE=-19
LimitMEMLOCK=infinity
EOF
	# `systemctl restart tinydm` (Nura's display manager; zynthian-ui's sync_ui.sh -r) restarts greetd
	ln -sfn /usr/lib/systemd/system/greetd.service /etc/systemd/system/tinydm.service
	! kiosk_online || systemctl daemon-reload
	systemctl enable -q greetd.service
	systemctl set-default -q graphical.target

	# The user's services from boot (linger): PipeWire, WirePlumber, zynthian-webconf on 8080
	if kiosk_online; then loginctl enable-linger "$user"
	else install -d /var/lib/systemd/linger && touch "/var/lib/systemd/linger/$user"; fi
	systemctl --global enable -q zynthian-webconf.service

	# The ALSA sequencer's queues on the 1 ms system timer, not the HR timer (zynthian-ui's
	# tools/qemu_setup.sh: every HR timer tick is a VM exit)
	cat >/etc/modprobe.d/snd-seq-timer.conf <<'EOF'
# arch-builds tools/zynthian-kiosk.sh: ALSA sequencer queues on the 1 ms system timer (VM exits)
options snd-seq seq_default_timer_device=0
EOF
	! kiosk_online || echo 0 >/sys/module/snd_seq/parameters/seq_default_timer_device 2>/dev/null || true

	# The user's directories now (webconf starts from boot and reads them)
	runuser -u "$user" -- env HOME="$home" /usr/share/zynthian/zynthian-ui/desktop/zynthian_firstrun.sh >/dev/null
}
