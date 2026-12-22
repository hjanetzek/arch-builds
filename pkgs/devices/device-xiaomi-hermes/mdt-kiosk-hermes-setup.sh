#!/bin/sh
# device-xiaomi-hermes: mdt-kiosk's root hook (/usr/lib/mdt-kiosk/setup.d; from nura-builds' OpenRC
# service hermes-mdt), run by mdt-kiosk-root with the settings sourced (conf.d, /etc/default/mdt-kiosk).
#   start: the CPU governor MDT_GOVERNOR (default ondemand, all 8 cores share one policy: up to
#          1885 MHz as soon as a core's load passes MDT_UP_THRESHOLD % (default 50), down only
#          after MDT_DOWN_FACTOR sampling periods of 8 ms (default 125 = 1 s) below it; schedutil
#          clocks down to 1482 MHz with MDT's light load and the audio threads' share doubles,
#          performance keeps the cores at 1885 MHz all the time), the backlight at MDT_BRIGHTNESS
#          (default 64) unless MDT_ARGS has --headless
#   stop:  the governor as it was
policy=/sys/devices/system/cpu/cpufreq/policy0
case $1 in
start)
	if [ -w "$policy/scaling_governor" ]; then
		cat "$policy/scaling_governor" > /run/hermes-mdt.governor
		echo "${MDT_GOVERNOR:-ondemand}" > "$policy/scaling_governor"
		if [ -d "$policy/ondemand" ]; then
			echo "${MDT_UP_THRESHOLD:-50}" > "$policy/ondemand/up_threshold"
			echo "${MDT_DOWN_FACTOR:-125}" > "$policy/ondemand/sampling_down_factor"
		fi
	fi
	case " ${MDT_ARGS:-} " in
	*" --headless "*) ;;
	*)
		bl=$(ls -d /sys/class/backlight/* 2>/dev/null | head -n 1)
		if [ -n "$bl" ]; then
			echo "${MDT_BRIGHTNESS:-64}" > "$bl/brightness"
			echo 0 > "$bl/bl_power"
		fi
		;;
	esac
	;;
stop)
	if [ -f /run/hermes-mdt.governor ] && [ -w "$policy/scaling_governor" ]; then
		cat /run/hermes-mdt.governor > "$policy/scaling_governor"
		rm -f /run/hermes-mdt.governor
	fi
	;;
esac
exit 0
