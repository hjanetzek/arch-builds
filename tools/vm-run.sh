#!/bin/sh
usage_text='Run an arch-builds VM (DIR/disk.qcow2) in QEMU, headless: KVM, UEFI (OVMF), OpenGL through
virgl (virtio-vga-gl with egl-headless: the guest renders on the host GPU'"'"'s render node), an Intel
HDA sound card, an xHCI controller (USB passthrough), SSH/webconf/websocket forwarded to 127.0.0.1,
a QMP socket (screendump, hot-plugging USB devices). Usually
started by tools/vm-new.sh / vm-base.sh (in the background, with the ports from vm.env).

Usage: vm-run.sh -d DIR -p SSH -w WEB -S WS [options]

  -d DIR     the VM directory (disk.qcow2; qemu.pid, qmp.sock, serial.log go there)
  -p -w -S   host ports for the guest'"'"'s 22, 8080 (webconf), 8370 (zynthian'"'"'s websocket)
  -m MEM     memory (default 6G)
  -c CPUS    virtual CPUs (default 4)
  -R WxH     the screen (default 1280x800)
  -A AUDIO   none (default: a sound card, its output dropped) or wav (its output into DIR/audio.wav,
             48 kHz stereo 16 bit: to check what the guest plays; grows by 11 MB a minute,
             rewritten at each start)
  -s ISO     a cloud-init seed (cloud-localds) as a CD-ROM (first boot of a base)
  -U VID:PID pass a host USB device through (repeatable), e.g. -U 17cc:1500: usb-host on the xHCI
             controller, id usb-VID-PID; QEMU waits for it when it isn'"'"'t plugged in and takes it
             again after a replug. Needs read/write access to its /dev/bus/usb node (uaccess)
  -D DISPLAY headless (default: egl-headless) or gtk (a window on the host'"'"'s desktop, OpenGL
             through its GTK display: gtk,gl=on)

No software rendering fallback: without a render node or egl-headless it stops with an error.'
set -eu
tools_dir=$(cd "$(dirname "$0")" && pwd)
. "$tools_dir/vm-common.sh"

dir= ssh_port= web_port= ws_port= mem=6G cpus=4 res=1280x800 audio=none seed= display=headless usb=
while getopts d:p:w:S:m:c:R:A:s:D:U:h opt; do
	case $opt in
		d) dir=$OPTARG ;;
		p) ssh_port=$OPTARG ;;
		w) web_port=$OPTARG ;;
		S) ws_port=$OPTARG ;;
		m) mem=$OPTARG ;;
		c) cpus=$OPTARG ;;
		R) res=$OPTARG ;;
		A) audio=$OPTARG ;;
		s) seed=$OPTARG ;;
		D) display=$OPTARG ;;
		U) u=$(usb_norm "$OPTARG"); usb=$(usb_list_add "$usb" "$u") ;;
		h) printf '%s\n' "$usage_text"; exit 0 ;;
		*) printf '%s\n' "$usage_text" >&2; exit 1 ;;
	esac
done
[ -n "$dir" ] && [ -n "$ssh_port" ] && [ -n "$web_port" ] && [ -n "$ws_port" ] || die "-d, -p, -w, -S are required (-h)"
check_host
disk=$dir/disk.qcow2
[ -f "$disk" ] || die "no $disk"

ovmf=
for f in /usr/share/edk2/x64/OVMF.4m.fd /usr/share/edk2/x64/OVMF.fd /usr/share/OVMF/OVMF.fd; do
	[ -f "$f" ] && { ovmf=$f; break; }
done
[ -n "$ovmf" ] || die "no OVMF firmware: ask the user to install edk2-ovmf"

# OpenGL: a render node and a working egl-headless (fails late inside QEMU otherwise)
node=
for n in /dev/dri/renderD*; do [ -r "$n" ] && [ -w "$n" ] && { node=$n; break; }; done
[ -n "$node" ] || die "no usable DRM render node (/dev/dri/renderD*): OpenGL (virgl) needs one; no software fallback"
case $display in
	headless) dispopt=egl-headless ;;
	gtk)
		dispopt=gtk,gl=on
		[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] || die "-D gtk: no WAYLAND_DISPLAY or DISPLAY (a desktop session) here"
		qemu-system-x86_64 -display help 2>/dev/null | grep -qx gtk ||
			die "QEMU has no GTK display: ask the user to install qemu-ui-gtk"
		;;
	*) die "-D headless or gtk" ;;
esac
qemu-system-x86_64 -display help 2>/dev/null | grep -qx egl-headless ||
	die "QEMU has no egl-headless display: ask the user to install qemu-ui-egl-headless"
qemu-system-x86_64 -device help 2>/dev/null | grep -q 'name "virtio-vga-gl"' ||
	die "QEMU has no virtio-vga-gl: ask the user to install qemu-hw-display-virtio-vga-gl"
probe=$(printf '%s\n' '{"execute":"qmp_capabilities"}' '{"execute":"quit"}' |
	timeout 20 qemu-system-x86_64 -nodefaults -machine none -display egl-headless -qmp stdio 2>&1 >/dev/null) ||
	die "egl-headless doesn't initialise on $node: $probe"

[ -z "$usb" ] || qemu-system-x86_64 -device help 2>/dev/null | grep -q 'name "usb-host"' ||
	die "QEMU has no usb-host device (USB passthrough): ask the user to install qemu-hw-usb-host"

xres=${res%x*} yres=${res#*x}
case $audio in
	none) aud="none,id=snd" ;;
	wav) aud="wav,id=snd,path=$dir/audio.wav,out.frequency=48000,out.channels=2,out.format=s16" ;;
	*) die "-A none or wav" ;;
esac

set -- -nodefaults -machine q35 -smp "$cpus" -m "$mem" -enable-kvm -cpu host \
	-drive "if=pflash,format=raw,readonly=on,file=$ovmf" \
	-drive "file=$disk,format=qcow2,if=none,id=disk,discard=unmap" -device virtio-blk-pci,drive=disk,bootindex=0 \
	-netdev "user,id=net,hostfwd=tcp:127.0.0.1:$ssh_port-:22,hostfwd=tcp:127.0.0.1:$web_port-:8080,hostfwd=tcp:127.0.0.1:$ws_port-:8370" \
	-device virtio-net-pci,netdev=net,romfile= \
	-device virtio-tablet-pci -device virtio-keyboard-pci \
	-device "virtio-vga-gl,xres=$xres,yres=$yres" -display "$dispopt" \
	-smbios "type=1,sku=nura-screen=${xres}x${yres}" \
	-audiodev "$aud" -device intel-hda -device hda-output,audiodev=snd \
	-device virtio-rng-pci \
	-device qemu-xhci,id=xhci \
	-serial "file:$dir/serial.log" -qmp "unix:$dir/qmp.sock,server=on,wait=off" \
	-pidfile "$dir/qemu.pid"
for u in $usb; do
	set -- "$@" -device "usb-host,bus=xhci.0,vendorid=0x${u%%:*},productid=0x${u#*:},id=$(usb_id "$u")"
done
[ -z "$seed" ] || set -- "$@" -drive "file=$seed,format=raw,media=cdrom,readonly=on"

echo "disk:   $disk ($(basename "$(backing_of "$disk")"))"
echo "ssh:    ssh -p $ssh_port $vm_user@127.0.0.1"
echo "screen: ${xres}x${yres} (virgl on $node, $display); screendump: tools/vm-new.sh screenshot NAME FILE.png"
echo "audio:  $audio"
echo "usb:    ${usb:-none} (tools/vm.sh usb NAME list)"
exec qemu-system-x86_64 "$@"
