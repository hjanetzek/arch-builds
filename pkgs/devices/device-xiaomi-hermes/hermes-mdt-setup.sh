#!/bin/sh
# device-xiaomi-hermes: hermes-mdt@.service's root part (from nura-builds' OpenRC service).
#   start: the CPU governor MDT_GOVERNOR (default performance: schedutil clocks down to 1482 MHz
#          with MDT's light load and the audio threads' share doubles; all 8 cores share one
#          policy), the backlight at MDT_BRIGHTNESS (default 64) unless MDT_ARGS has --headless
#   stop:  the governor as it was
. /etc/default/hermes-mdt 2>/dev/null
policy=/sys/devices/system/cpu/cpufreq/policy0
case $1 in
start)
	if [ -w "$policy/scaling_governor" ]; then
		cat "$policy/scaling_governor" > /run/hermes-mdt.governor
		echo "${MDT_GOVERNOR:-performance}" > "$policy/scaling_governor"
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
