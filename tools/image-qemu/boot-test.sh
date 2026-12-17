#!/bin/bash
# Boot the zynthian QEMU image once (an overlay of it, the image stays untouched) and check it as a
# user outside would get it (docs/qemu-image.md): KVM, UEFI (OVMF), headless, 4 vCPUs, 4G;
# SSH with the password (no key), the session (greetd, cage, zynthian's Qt UI), webconf on 8080
# through the forward, the websocket on localhost only, sudo asks for the password, the first-boot
# state (machine id, SSH host keys, pacman keyring). A screenshot of the UI (QMP screendump).
#
#   tools/image-qemu/boot-test.sh [-g] [-s SIZE] [-S SKU] [-p SSH_PORT] [-w WEB_PORT] [-r WxH] IMAGE.qcow2 DIR
#
#   -S   an SMBIOS SKU (e.g. nura-screen=1024x600: the output mode the session must set)
#   -s   the overlay's virtual size (e.g. 12G: checks that the root file system grows to it)
#   -g   OpenGL through virgl (virtio-vga-gl, egl-headless: needs a host render node); default
#        plain virtio-vga (the guest renders with llvmpipe), as on CI runners
#   DIR  overlay, serial.log, qmp.sock, screenshot.png, test.log (created; left for inspection)
# Exit status 0 when every check passed. The VM is powered off at the end.
set -euo pipefail
gl= size= sku= ssh_port=2699 web_port=8899 res=1280x800
while getopts gs:S:p:w:r: o; do
	case $o in
	g) gl=1 ;;
	s) size=$OPTARG ;;
	S) sku=$OPTARG ;;
	p) ssh_port=$OPTARG ;;
	w) web_port=$OPTARG ;;
	r) res=$OPTARG ;;
	*) exit 2 ;;
	esac
done
shift $((OPTIND - 1))
(($# == 2)) || { sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 2; }
image=$(readlink -f "$1") dir=$2
mkdir -p "$dir"
dir=$(cd "$dir" && pwd)
[[ -w /dev/kvm ]] || { echo "no access to /dev/kvm" >&2; exit 1; }
ovmf=
for f in /usr/share/edk2/x64/OVMF.4m.fd /usr/share/ovmf/OVMF.fd /usr/share/OVMF/OVMF.fd; do
	[[ -f $f ]] && { ovmf=$f; break; }
done
[[ -n $ovmf ]] || { echo "no OVMF firmware (Arch edk2-ovmf, Debian/Ubuntu ovmf)" >&2; exit 1; }
for p in "$ssh_port" "$web_port"; do
	! ss -Hltn "sport = :$p" | grep -q . || { echo "port $p is in use" >&2; exit 1; }
done

exec > >(tee "$dir/test.log") 2>&1
rm -f "$dir/disk.qcow2" "$dir/qemu.pid" "$dir/screenshot."*
qemu-img create -q -f qcow2 -b "$image" -F qcow2 "$dir/disk.qcow2" $size
if [[ -n $gl ]]; then vga=(-device "virtio-vga-gl,xres=${res%x*},yres=${res#*x}" -display egl-headless)
else vga=(-device "virtio-vga,xres=${res%x*},yres=${res#*x}" -display none); fi
t0=$(date +%s)
qemu-system-x86_64 -nodefaults -machine q35 -enable-kvm -cpu host -smp 4 -m 4G \
	-drive "if=pflash,format=raw,readonly=on,file=$ovmf" \
	-drive "file=$dir/disk.qcow2,format=qcow2,if=none,id=disk,discard=unmap" \
	-device virtio-blk-pci,drive=disk,bootindex=0 \
	-netdev "user,id=net,hostfwd=tcp:127.0.0.1:$ssh_port-:22,hostfwd=tcp:127.0.0.1:$web_port-:8080" \
	-device virtio-net-pci,netdev=net,romfile= \
	-device virtio-tablet-pci -device virtio-keyboard-pci "${vga[@]}" ${sku:+-smbios "type=1,sku=$sku"} \
	-audiodev none,id=snd -device intel-hda -device hda-output,audiodev=snd \
	-serial "file:$dir/serial.log" -qmp "unix:$dir/qmp.sock,server=on,wait=off" \
	-pidfile "$dir/qemu.pid" -daemonize
pid=$(cat "$dir/qemu.pid")
stop() {
	if kill -0 "$pid" 2>/dev/null; then
		vssh 'echo raspberry | sudo -S -p "" systemctl poweroff' >/dev/null 2>&1 || true
		for _ in $(seq 90); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
		kill "$pid" 2>/dev/null || true
	fi
}
trap stop EXIT

# SSH with the password only (SSH_ASKPASS answers; no keys, no agent)
printf '#!/bin/sh\necho raspberry\n' >"$dir/askpass"
chmod 700 "$dir/askpass"
vssh() {
	SSH_ASKPASS=$dir/askpass SSH_ASKPASS_REQUIRE=force DISPLAY=: \
		ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		-o PubkeyAuthentication=no -o IdentityAgent=none -o IdentitiesOnly=yes \
		-o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 -o ConnectTimeout=10 \
		-p "$ssh_port" user@127.0.0.1 "$@" </dev/null
}
fail=0
check() { # check NAME COMMAND...: one result line
	if out=$("${@:2}" 2>&1); then echo "PASS $1${out:+: $(head -c 300 <<<"$out" | tr '\n' ' ')}"
	else echo "FAIL $1: $(head -c 600 <<<"$out" | tr '\n' ' ')"; fail=1; fi
}

for i in $(seq 180); do vssh true 2>/dev/null && break; sleep 1; done
check "SSH login user/raspberry (password) after $(( $(date +%s) - t0 )) s" vssh 'uname -r; . /etc/os-release; echo $PRETTY_NAME'
# the session and zynthian's UI (its websocket listens once the UI is up)
for i in $(seq 180); do vssh 'ss -Hltn "sport = :8370" | grep -q .' 2>/dev/null && break; sleep 1; done
echo "UI websocket up after $(( $(date +%s) - t0 )) s"
check "boot finished, no failed units" vssh 'systemctl is-system-running --wait; systemctl --failed --no-legend'
check "greetd, cage, zynthian Qt UI" vssh 'systemctl is-active greetd && pgrep -a cage && pgrep -af "zynthian_qt_main[.]py"'
# cage's environment (zynthian-cage): a software cursor under QEMU (no /etc/default/zynthian-cage)
check "cage with WLR_NO_HARDWARE_CURSORS=1 (QEMU)" vssh 'tr "\\0" "\\n" </proc/$(pgrep -xo cage)/environ | grep -x WLR_NO_HARDWARE_CURSORS=1'
check "websocket 8370 on localhost only" vssh 'a=$(ss -Hltn "sport = :8370" | awk "{print \$4}"); echo $a; [ -n "$a" ] && ! echo "$a" | grep -qvE "^(127[.]0[.]0[.]1|\[::1\]):8370$"'
check "webconf on 8080 through the forward" curl -fsS -o /dev/null -w '%{http_code}' --retry 20 --retry-delay 3 --retry-all-errors "http://127.0.0.1:$web_port/"
check "PipeWire + JACK" vssh 'systemctl --user is-active pipewire wireplumber && pw-jack jack_lsp 2>/dev/null | head -n 5 || pw-cli info 0 | head -n 3'
check "sudo asks for the password" vssh '! sudo -n true 2>/dev/null && echo raspberry | sudo -S -p "" id -un'
check "no authorized_keys, no passwordless sudoers" vssh 'test ! -e ~/.ssh/authorized_keys && ! echo raspberry | sudo -S -p "" grep -rl NOPASSWD /etc/sudoers.d/'
check "first boot: machine id, SSH host keys, pacman keyring" vssh 'test -s /etc/machine-id && cat /etc/machine-id && ls /etc/ssh/ssh_host_ed25519_key.pub && echo raspberry | sudo -S -p "" pacman-key --list-keys 42B659DCF79126CDDCA7F28A78B1BEB69719E799 | grep -q arch-builds'
check "no firewall (none enabled, no nft rules)" vssh 'for u in nftables iptables ip6tables firewalld ufw; do systemctl is-enabled -q $u 2>/dev/null && exit 1; done; command -v nft >/dev/null || { echo "no nft"; exit 0; }; echo raspberry | sudo -S -p "" nft list ruleset | grep -c . | grep -qx 0'
# the engine list: zynthian-desktop's first-start rescan enabled zynthian-sys-config's defaults
check "engines enabled (KR-106, eDrumSynth, FM1Player among the synths)" vssh 'python3 - <<EOF
import json, os, sys
e = json.load(open(os.path.expanduser("~/.config/zynthian/engine_config.json")))
syn = sorted(v["NAME"] for v in e.values() if v.get("ENABLED") and v.get("TYPE") == "MIDI Synth")
print(len([v for v in e.values() if v.get("ENABLED")]), "enabled,", len(syn), "synths:", ", ".join(syn))
sys.exit(0 if all(any(w.lower() in n.lower() for n in syn) for w in ("KR-106", "eDrumSynth", "FM1")) else 1)
EOF'
want=$(sed -n 's/^\(nura\|zynthian\)-screen=//p' <<<"$sku"); want=${want:-1280x800}
check "root file system${size:+ (grown to the disk of $size)}" vssh 'findmnt -no SOURCE,FSTYPE,SIZE /; findmnt -no SOURCE,FSTYPE /boot; [ -z "'"$size"'" ] || [ "$(findmnt -bno SIZE /)" -gt 9000000000 ]'
# the UI drawn: a little time after the websocket, then QEMU's screendump (non-virgl) or grim
sleep 15
if [[ -z $gl ]]; then
	printf '%s\n' '{"execute":"qmp_capabilities"}' "{\"execute\":\"screendump\",\"arguments\":{\"filename\":\"$dir/screenshot.png\",\"format\":\"png\"}}" |
		socat -t 5 - "UNIX-CONNECT:$dir/qmp.sock" >/dev/null
else
	vssh 'XDG_RUNTIME_DIR=/run/user/$(id -u) WAYLAND_DISPLAY=wayland-0 grim -' >"$dir/screenshot.png" || true
fi
# the output mode the session set (SMBIOS SKU, else 1280x800): the screenshot's size
check "screen ${want} (screenshot)" bash -c "file '$dir/screenshot.png' | grep -q ', ${want/x/ x },' && file '$dir/screenshot.png'"
vssh 'journalctl -b -t zynthian-kiosk --no-pager | tail -n 40' >"$dir/kiosk.log" 2>&1 || true
echo "result: $([[ $fail == 0 ]] && echo PASS || echo FAIL) ($(( $(date +%s) - t0 )) s)"
exit $fail
