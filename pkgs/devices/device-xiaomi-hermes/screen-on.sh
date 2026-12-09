#!/bin/sh
# device-xiaomi-hermes: the screen and the touchscreen on (after hermes-powerkey stops)
echo 0 > /sys/class/graphics/fb0/blank 2>/dev/null
for d in /sys/class/backlight/*; do echo 0 > "$d/bl_power"; done 2>/dev/null
for d in /sys/class/input/input*; do
	case "$(cat "$d/name" 2>/dev/null)" in
	"generic ft5x06"*) echo 0 > "$d/inhibited" ;;
	esac
done
exit 0
