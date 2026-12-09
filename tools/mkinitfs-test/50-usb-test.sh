#!/bin/sh
# arch-builds mkinitfs test hook (runs in init_2nd.sh after start_unudhcpd): ask the initramfs'
# DHCP server for an address over dummy_hcd's host side, as a PC would over USB.
log() { echo "USBTEST: $*"; echo "USBTEST: $*" > /dev/kmsg; }
log "UDC: $(cat /sys/kernel/config/usb_gadget/g1/UDC 2>/dev/null)"
log "gadget ifname: $(cat /sys/kernel/config/usb_gadget/g1/functions/*/ifname 2>/dev/null)"
modprobe cdc_ncm || log "modprobe cdc_ncm failed"
gadget_if=$(cat /sys/kernel/config/usb_gadget/g1/functions/*/ifname 2>/dev/null)
host_if=
for i in 1 2 3 4 5 6 7 8 9 10; do
	for d in /sys/class/net/*; do
		n=${d##*/}
		case $n in lo|"$gadget_if") continue ;; esac
		[ -e "$d/device" ] && host_if=$n
	done
	[ -n "$host_if" ] && break
	sleep 1
done
log "host side interface: ${host_if:-none}"
ip addr | sed 's/^/USBTEST: /'
log "unudhcpd: $(pidof unudhcpd)"
if [ -n "$host_if" ]; then
	ip link set "$host_if" up
	udhcpc -i "$host_if" -n -q -f -t 5 -s /bin/true 2>&1 | sed 's/^/USBTEST: udhcpc: /'
fi
