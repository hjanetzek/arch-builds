#!/bin/sh
# Xiaomi Redmi Note 2 (mainline kernel): the power key switches the screen off and on, and the
# screen goes off by itself TIMEOUT seconds (default 300) after it was switched on (or the service
# started): a press off and on again keeps it on for another TIMEOUT. That saves power too:
# mainline charges only with LK's 450 mA, a lit panel eats most of it. Held for REBOOT_PRESS seconds
# (default 3) the key reboots (hold Volume Up during it for TWRP; s2idle isn't brought up on this
# phone, unlike the S5 mini's long press); held for POWEROFF_PRESS seconds (default 8) it powers
# the phone off (the screen switched on first as feedback). Key actions happen at the release:
# the press's length comes from the events' times. Adapted from the S5 mini's kminilte-powerkey.
# The panel through its backlight device: bl_power 4 = brightness 0 (the NT35596's DCS
# brightness: the backlight's PWM off), also while an application owns the display (DRM master).
# Dark also means the display pipeline off when the console has the display: a console blank
# (fb0 powerdown) turns off the CRTC, DSI and the panel (sleep mode); with the backlight alone
# the panel and the display engine keep refreshing at 60 Hz. Measured with the screen dark, on a
# PC port (LK's 450 mA): the battery rose 1.1 mV/min with the backlight off, 2.6 mV/min with the
# pipeline off too. While an application owns the display (DRM master, MDT's DRM backend) the
# blank does nothing and only the backlight goes off.
# The touchscreen is inhibited while dark. Run as root (OpenRC or systemd service hermes-powerkey);
# logind ignores the key (logind.conf.d/50-hermes-powerkey.conf).
# The idle timeout, a safeguard while MicroDexed-touch keeps computing when nothing plays: without
# a press of the power key for IDLE seconds (default 1800, 0: off) the MDT session (OpenRC
# hermes-mdt, systemd mdt-kiosk@<user> or hermes-mdt@<user>) is stopped and the screen goes off;
# the next press starts it again with the screen. No suspend (s2idle isn't brought up on this
# phone): it charges on.
find_input() {	# input device directory by name
	for d in /sys/class/input/input*; do
		[ "$(cat "$d/name" 2>/dev/null)" = "$1" ] && { echo "$d"; return 0; }
	done
	return 1
}
# at boot the service may start before udev made the event device: wait for it (30 s)
i=0
until key=$(find_input mtk-pmic-keys) && ev=/dev/input/$(basename "$key"/event*) && [ -c "$ev" ]; do
	i=$((i + 1))
	[ $i -le 60 ] || { echo "no mtk-pmic-keys event device"; exit 1; }
	sleep 0.5
done
bl=$(ls -d /sys/class/backlight/* | head -n 1)
timeout=${TIMEOUT:-300}
reboot_press=${REBOOT_PRESS:-3}
poweroff_press=${POWEROFF_PRESS:-8}
idle=${IDLE:-1800}
timer=
idletimer=
# the MDT session(s) the idle timeout stopped, started again by the next press
idlefile=/run/hermes-powerkey.mdt-stopped
rm -f "$idlefile"

mdt_running() {	# the running MDT session(s): systemd units or the OpenRC service
	if [ -d /run/systemd/system ]; then
		systemctl list-units --state=active --plain --no-legend 'mdt-kiosk@*' 'hermes-mdt@*' |
			awk '{print $1}'
	elif rc-service hermes-mdt status >/dev/null 2>&1; then
		echo hermes-mdt
	fi
}

mdt_ctl() {	# start|stop SESSION
	if [ -d /run/systemd/system ]; then
		systemctl "$1" "$2"
	else
		rc-service "$2" "$1"
	fi >/dev/null 2>&1
}

screen() {	# on|off
	# the touchscreen may come later (a probe retry): look it up each time
	touch=$(find_input "generic ft5x06 (3b)") || touch=$(find_input "generic ft5x06 (79)")
	if [ "$1" = off ]; then
		[ -n "$touch" ] && echo 1 > "$touch/inhibited"
		echo 4 > "$bl/bl_power"
		echo 4 > /sys/class/graphics/fb0/blank 2>/dev/null
	else
		# the framebuffer unblanked too: a console blank leaves the backlight blanked (the
		# backlight core's fb blank state), which bl_power doesn't clear
		echo 0 > /sys/class/graphics/fb0/blank 2>/dev/null
		echo 0 > "$bl/bl_power"
		[ -n "$touch" ] && echo 0 > "$touch/inhibited"
	fi
	logger -t hermes-powerkey "screen $1"
}

timer_stop() {
	[ -n "$timer" ] && kill "$timer" 2>/dev/null
	timer=
}

timer_start() {	# the screen off after $timeout seconds
	timer_stop
	( sleep "$timeout" && screen off && logger -t hermes-powerkey "timeout ${timeout} s" ) &
	timer=$!
}

idle_stop() {
	[ -n "$idletimer" ] && kill "$idletimer" 2>/dev/null
	idletimer=
}

idle_start() {	# MDT stopped and the screen off after $idle seconds without a press
	idle_stop
	[ "$idle" -gt 0 ] || return 0
	(
		sleep "$idle"
		s=$(mdt_running)
		if [ -n "$s" ]; then
			echo "$s" > "$idlefile"
			for x in $s; do mdt_ctl stop "$x"; done
		fi
		logger -t hermes-powerkey "idle ${idle} s${s:+: stopped $s}"
		screen off
	) &
	idletimer=$!
}

idle_resume() {	# a press: the sessions the idle timeout stopped started again
	[ -f "$idlefile" ] || return 0
	for x in $(cat "$idlefile"); do mdt_ctl start "$x"; done
	logger -t hermes-powerkey "resumed $(tr '\n' ' ' < "$idlefile")"
	rm -f "$idlefile"
}

trap 'timer_stop; idle_stop; exit 0' TERM INT

# the console's own blanking off: this service does it, and a console blank would keep the
# panel dark against bl_power (see screen())
printf '\033[9;0]' > /dev/tty1 2>/dev/null

screen on
timer_start
idle_start

# struct input_event on aarch64: 16 bytes time (64-bit seconds and microseconds), u16 type,
# u16 code, s32 value; EV_KEY 1, KEY_POWER 116 (value 1 press, 0 release, 2 autorepeat)
exec 3< "$ev"
pressed=
while :; do
	set -- $(dd bs=24 count=1 <&3 2>/dev/null | od -An -tu2 -w24)
	[ $# -ge 12 ] || continue
	# fields (u16): seconds 1-4, microseconds 5-8, type 9, code 10, value 11 (low half)
	[ "$9" = 1 ] && [ "${10}" = 116 ] || continue
	t=$(( ($1 + $2 * 65536) * 1000 + ($5 + $6 * 65536) / 1000 ))	# ms
	case ${11} in
	1) pressed=$t ;;
	0)
		[ -n "$pressed" ] || continue
		held=$(( t - pressed )); pressed=
		logger -t hermes-powerkey "released after ${held} ms"
		idle_start
		if [ $held -ge $(( poweroff_press * 1000 )) ]; then
			timer_stop
			screen on
			logger -t hermes-powerkey "held ${held} ms: power off"
			poweroff
		elif [ $held -ge $(( reboot_press * 1000 )) ]; then
			timer_stop
			screen on
			logger -t hermes-powerkey "held ${held} ms: reboot"
			reboot
		elif [ -f "$idlefile" ]; then
			# after the idle timeout: MDT and the screen back, whatever bl_power says
			screen on
			idle_resume
			timer_start
		elif [ "$(cat "$bl/bl_power")" = 0 ]; then
			timer_stop
			screen off
		else
			screen on
			timer_start
		fi
		;;
	esac
done
