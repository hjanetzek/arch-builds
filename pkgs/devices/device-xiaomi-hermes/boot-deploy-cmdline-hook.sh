#!/bin/sh
# device-xiaomi-hermes: boot-deploy hook (run before it makes boot.img). The Redmi Note 2's LK
# crashes before the kernel when the boot image's command line is too long (it adds ~420
# characters of its own; the stock image's 73 work, pmbootstrap's ~170 didn't), and then TWRP
# doesn't start either. Warns loudly above 73 characters: don't flash that boot.img. Usual causes:
# /etc/fstab naming / or /boot by UUID= (boot-deploy then adds pmos_*_uuid=; use LABEL=pmOS_root
# and LABEL=pmOS_boot), a deviceinfo_kernel_cmdline_append in /etc/deviceinfo.
# boot-deploy runs with set -e: this hook must not fail (the functions file sets -eu itself)
cmdline=$(
	. /usr/share/boot-deploy/boot-deploy-functions.sh >/dev/null 2>&1
	set +eu
	source_deviceinfo >/dev/null 2>&1
	source_boot_deploy_config >/dev/null 2>&1
	get_cmdline 2>/dev/null
) || true
cmdline=$(echo $cmdline)
n=$(printf %s "$cmdline" | wc -c)
if [ "$n" -gt 73 ]; then
	echo "==> WARNING: xiaomi-hermes: the boot image's command line has $n characters (LK: at most 73):"
	echo "    '$cmdline'"
	echo "    DON'T FLASH this boot.img: LK crashes before the kernel, TWRP won't start either."
	echo "    /etc/fstab: LABEL=pmOS_root and LABEL=pmOS_boot instead of UUID=."
else
	echo "  xiaomi-hermes: boot image command line ($n characters): $cmdline"
fi
exit 0
