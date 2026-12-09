#!/bin/sh
# MicroDexed-touch (package microdexed-touch) as the Xiaomi Redmi Note 2's session (mainline
# kernel), with PipeWire's JACK on the phone's sound card, as the logged-in user. Installed as
# /usr/bin/hermes-mdt by device-xiaomi-hermes, started by its service hermes-mdt@<user> (systemd; nura-builds: OpenRC);
# adapted from the S5 mini's kminilte-mdt (device-samsung-kminilte r116).
#
# - on the display: MDT's own DRM backend (--display drm): the dirty rectangles rotated and
#   integer-scaled straight into a DRM dumb buffer on /dev/dri/card0 (mediatek-drm; no GPU
#   driver: SDL's kmsdrm would render with llvmpipe, 0.75-3.8 cores), the landscape UI rotated
#   onto the portrait panel (MDT_ROTATE, default 90; 576x324 at scale 3, centred), MDT's
#   on-screen controls, touch from the FT5346 (edt-ft5x06). An older MDT without --display gets
#   SDL's kmsdrm driver. MDT_ARGS replaces the options ("--headless --audio": no display). The
#   screen goes off after hermes-powerkey's timeout: the power key brings it back.
# - audio: PipeWire + WirePlumber (the card's UCM: the headphones when plugged in, else the speaker), a
#   fixed quantum of JACK_PERIOD frames (default 128, 2.7 ms: MDT's audio block; measured with a
#   performance playing: B/Q 0.19, 5 minutes without xruns), MDT through pw-jack
# - MDT's audio threads (MDT_THREADS, default 3) set over its control port (UDP 127.0.0.1:5000)
#   once it answers
# - the phone's keys to the control port: hermes-mdt-keys
# - its SD card image in the user's data directory, made on the first start (microdexed-touch)
# The service sets the CPU governor and the backlight (/etc/default/hermes-mdt).
# Logs: /tmp/mdt.log, /tmp/pipewire.log, /tmp/wireplumber.log, /tmp/mdt-keys.log
# The boot splash first (it holds DRM master), if there is one
if pgrep -x plymouthd >/dev/null; then
	sudo -n plymouth quit --retain-splash >/dev/null 2>&1 || true
fi

# Another MDT and its key relay (a session started before): stopped (MDT ignores SIGTERM)
for p in $(pgrep -x mdt) $(pgrep -f 'python3 (/usr)?/bin/hermes-mdt-keys'); do kill -9 "$p"; done

# PipeWire and WirePlumber for this session (an earlier one stopped)
command -v pw-jack >/dev/null || { echo "pw-jack missing (pacman -S pipewire-jack)" >&2; exit 1; }
for p in $(pgrep -x wireplumber) $(pgrep -x pipewire-pulse) $(pgrep -x pipewire); do kill "$p"; done
sleep 1
rm -f "$XDG_RUNTIME_DIR"/pipewire-0 "$XDG_RUNTIME_DIR"/pipewire-0.lock \
	"$XDG_RUNTIME_DIR"/pipewire-0-manager "$XDG_RUNTIME_DIR"/pipewire-0-manager.lock
pipewire </dev/null >/tmp/pipewire.log 2>&1 &
i=0
while [ ! -S "$XDG_RUNTIME_DIR/pipewire-0" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
wireplumber </dev/null >/tmp/wireplumber.log 2>&1 &
# until WirePlumber has made the card's sink (at most 10 s)
i=0
until timeout 3 wpctl inspect @DEFAULT_AUDIO_SINK@ </dev/null >/dev/null 2>&1 || [ $i -ge 20 ]; do
	sleep 0.5; i=$((i + 1))
done
timeout 3 pw-metadata -n settings 0 clock.force-quantum "${JACK_PERIOD:-128}" </dev/null >/dev/null 2>&1

# the phone's keys to MDT's control port (stopped by the service's stop, or the next start)
if command -v python3 >/dev/null; then
	hermes-mdt-keys > /tmp/mdt-keys.log 2>&1 &
fi

# MDT's audio threads once its control port answers (up to 60 s: the SD image, the performance)
(
	python3 - "${MDT_THREADS:-3}" <<'PY'
import socket, sys, time
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(1)
for _ in range(60):
    s.sendto(b"page", ("127.0.0.1", 5000))
    try:
        s.recv(4096); break
    except OSError:
        time.sleep(1)
time.sleep(5)	# the performance's samples (multicore-plugins' advice)
s.sendto(("audiothreads " + sys.argv[1]).encode(), ("127.0.0.1", 5000))
PY
) </dev/null >/dev/null 2>&1 &

# MDT's outputs to the card's sink, again after a switch: with the jack, WirePlumber moves between
# the UCM's profiles (Speaker / Headphones), which makes a new sink, and MDT links its ports only
# once at start (stops with MDT)
(
	seen=0
	while sleep 1; do
		if ! pgrep -x mdt >/dev/null; then
			[ $seen = 1 ] && break
			continue
		fi
		seen=1
		sink=$(pw-link -i 2>/dev/null | grep -m1 '^alsa_output\..*:playback_FL$')
		[ -n "$sink" ] || continue
		sink=${sink%:playback_FL}
		pw-link microdexed-touch:out_l "$sink:playback_FL" 2>/dev/null
		pw-link microdexed-touch:out_r "$sink:playback_FR" 2>/dev/null
	done
) </dev/null >/dev/null 2>&1 &

if [ -z "${MDT_ARGS:-}" ] && microdexed-touch --help 2>&1 | grep -q -- '--display'; then
	args="--audio --display drm --rotate ${MDT_ROTATE:-90}"
else
	args=${MDT_ARGS:---audio --rotate ${MDT_ROTATE:-90}}
fi
case " $args " in
*" --display drm"*) ;;
*" --headless "*) ;;
*) export SDL_VIDEODRIVER=${SDL_VIDEODRIVER:-kmsdrm} ;;
esac
# shellcheck disable=SC2086 # several options
exec pw-jack microdexed-touch $args > /tmp/mdt.log 2>&1
