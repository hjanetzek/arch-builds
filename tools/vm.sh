#!/bin/sh
usage_text='Arch test VMs (docs/test-vm.md): the stable command line around tools/vm-base.sh and
tools/vm-new.sh (both keep working). Variants: zynthian (default here: greetd + cage with zynthian'"'"'s
Qt UI, webconf, and zynthian-ui'"'"'s test dependencies) and desktop (KDE Plasma).

Usage: vm.sh base [--variant zynthian|desktop] create|refresh|gc|path|list
       vm.sh new [--variant zynthian|desktop] --owner WHO --purpose TEXT [-U VID:PID]... NAME
                                      an overlay of the current base version in $VM_ROOT/NAME (not
                                      started); prints SSH_PORT= WEB_PORT= WS_PORT=, writes
                                      NAME/vm.env (OWNER=) and NAME/purpose
                                      WHO: your session or agent name (default $VM_OWNER)
                                      TEXT: one line, why the VM exists (default $VM_PURPOSE)
                                      NAME: 6-40 characters of a-z 0-9 -, at least one hyphen, says
                                      what it is for (qt6-compare-tk; not ls, pc2, test)
                                      -U VID:PID: a host USB device to pass through (repeatable),
                                      stored in NAME/vm.env (USB_DEVICES=)
       vm.sh start NAME [--headless|--gtk] [-m MEM] [-c CPUS] [-R WxH] [-U VID:PID|none]...
                                      start it (default headless, 4 vCPUs, 6G, 1280x800) and wait
                                      for SSH; prints the ports again. Passes vm.env'"'"'s USB devices
                                      through; -U replaces them (and is stored), -U none clears
       vm.sh usb NAME list            the USB devices: running, each passed-through one (attached,
                                      or waiting for it on the host) and whether it is stored;
                                      stopped, the stored ones
       vm.sh usb NAME add|del VID:PID [--save]
                                      hot-plug into / unplug from the running VM (QMP); --save
                                      also stores it in vm.env (add) or removes it (del), also
                                      for a stopped VM. Without --save the next start forgets it
       vm.sh stop NAME                power it off (sudo poweroff; killed after 90 s)
       vm.sh rm NAME                  kill it and delete its directory
       vm.sh list                     the overlays: name, owner, purpose, state, created, last
                                      activity (serial console or disk written), ports
       vm.sh idle [HOURS]             running VMs without activity for HOURS (default 12); stops
                                      nothing
       vm.sh ssh NAME [CMD...]        a shell (or CMD) as "user" (key login, passwordless sudo)
       vm.sh port NAME ssh|web|ws     a host port: SSH (guest 22), webconf (guest 8080), the UI
                                      websocket (guest 8370)
       vm.sh setup-deps NAME          re-apply the test dependencies (packages, /opt/jack, the
                                      venv) to the running VM (zynthian variant)
       vm.sh screenshot NAME FILE.png the screen (QEMU screendump, else grim in the session)

Output: new and start print only SSH_PORT=, WEB_PORT=, WS_PORT= on stdout (eval-able); every
message goes to stderr (also stop, rm). list, port, ssh, base path: their result on stdout.

USB: VID:PID as lsusb shows it (17cc:1500); the device needs rw access for the user (uaccess), no
root. While the VM holds it, it is gone from the host; QEMU takes it again when it is replugged.

Ports (host 127.0.0.1 only): SSH 2600+N, webconf 8800+N, websocket 9000+N, never 8080/8370.
VM_ROOT: $ARCH_BUILDS_VM_ROOT (default /mnt/ssd860/qemu); bases in VM_ROOT/arch-zynthian and
VM_ROOT/arch-base. Restart zynthian in the guest: python3 - < zynthian-ui/tools/restart_ui.py
(RESTART_UI, the launcher starts it again in the running cage); the whole session:
sudo systemctl restart greetd (alias tinydm).'
set -eu
tools_dir=$(cd "$(dirname "$0")" && pwd)
. "$tools_dir/vm-common.sh"

usage() { printf '%s\n' "$usage_text"; exit "${1:-0}"; }
[ $# -ge 1 ] || usage 1
cmd=$1
shift
variant=zynthian

take_variant() {
	case ${1:-} in
		--variant) [ $# -ge 2 ] || usage 1; variant=$2; n=2 ;;
		--variant=*) variant=${1#--variant=}; n=1 ;;
		*) n=0 ;;
	esac
}

# NAME → dir, its vm.env loaded; an overlay of one of our bases
need_vm() {
	[ -n "${1:-}" ] || usage 1
	name=$1
	dir=$(vm_dir_of "$name")
	[ -f "$dir/disk.qcow2" ] && [ -f "$dir/vm.env" ] || die "$name: no VM ($dir has no disk.qcow2 + vm.env)"
	load_env "$dir"
	[ -n "$(variant_of_base "$BASE")" ] || die "$name: not an overlay of our bases (BASE=$BASE)"
}

print_ports() { printf 'SSH_PORT=%s\nWEB_PORT=%s\nWS_PORT=%s\n' "$SSH_PORT" "$WEB_PORT" "$WS_PORT"; }

case $cmd in
	base)
		take_variant "$@"
		shift "$n"
		[ $# -eq 1 ] || usage 1
		exec "$tools_dir/vm-base.sh" --variant "$variant" "$1"
		;;
	new)
		owner=${VM_OWNER:-} purpose=${VM_PURPOSE:-} vmname='' usbopts=
		while [ $# -gt 0 ]; do
			case $1 in
				--variant | --owner | --purpose)
					[ $# -ge 2 ] || usage 1
					case $1 in --variant) variant=$2 ;; --owner) owner=$2 ;; *) purpose=$2 ;; esac
					shift ;;
				--variant=*) variant=${1#--variant=} ;;
				--owner=*) owner=${1#--owner=} ;;
				--purpose=*) purpose=${1#--purpose=} ;;
				-U) [ $# -ge 2 ] || usage 1; usbopts="$usbopts -U $2"; shift ;;
				-*) usage 1 ;;
				*) [ -z "$vmname" ] || usage 1; vmname=$1 ;;
			esac
			shift
		done
		[ -n "$vmname" ] || die "vm.sh new: NAME missing, $new_vm_example"
		# shellcheck disable=SC2086
		"$tools_dir/vm-new.sh" --variant "$variant" --no-start --owner "$owner" --purpose "$purpose" $usbopts "$vmname" >&2
		need_vm "$vmname"
		print_ports
		;;
	start)
		[ $# -ge 1 ] || usage 1
		name=$1
		shift
		opts=
		while [ $# -gt 0 ]; do
			case $1 in
				--headless) ;;
				--gtk) opts="$opts -D gtk" ;;
				-m | -c | -R | -A | -U) [ $# -ge 2 ] || usage 1; opts="$opts $1 $2"; shift ;;
				*) usage 1 ;;
			esac
			shift
		done
		# shellcheck disable=SC2086
		ARCH_BUILDS_VM_BRIEF=1 "$tools_dir/vm-new.sh" $opts start "$name" >&2
		need_vm "$name"
		print_ports
		;;
	stop | rm)
		exec "$tools_dir/vm-new.sh" "$cmd" "$@" >&2
		;;
	list)
		[ $# -eq 0 ] || usage 1
		exec "$tools_dir/vm-new.sh" list
		;;
	idle)
		[ $# -le 1 ] || usage 1
		exec "$tools_dir/vm-new.sh" idle "$@"
		;;
	ssh)
		need_vm "${1:-}"
		exec "$tools_dir/vm-new.sh" ssh "$@"
		;;
	screenshot)
		[ $# -eq 2 ] || usage 1
		exec "$tools_dir/vm-new.sh" screenshot "$@"
		;;
	port)
		[ $# -eq 2 ] || usage 1
		need_vm "$1"
		case $2 in
			ssh) echo "$SSH_PORT" ;;
			web) echo "$WEB_PORT" ;;
			ws) echo "$WS_PORT" ;;
			*) usage 1 ;;
		esac
		;;
	setup-deps)
		[ $# -eq 1 ] || usage 1
		need_vm "$1"
		[ "$VARIANT" = zynthian ] || die "$name: setup-deps is for the zynthian variant (this is $VARIANT)"
		[ -n "$(vm_pid "$dir")" ] || die "$name: not running (vm.sh start $name)"
		cat "$tools_dir/zynthian-kiosk.sh" "$tools_dir/vm-zynthian-setup.sh" | vm_ssh "$SSH_PORT" "sudo bash -s deps $vm_user"
		;;
	usb)
		[ $# -ge 2 ] || usage 1
		need_vm "$1"
		action=$2
		shift 2
		save=0 dev=
		for a in "$@"; do
			case $a in
				--save) save=1 ;;
				-*) usage 1 ;;
				*) [ -z "$dev" ] || usage 1; dev=$(usb_norm "$a") ;;
			esac
		done
		running=$(vm_pid "$dir") || running=
		case $action in
			list)
				[ -z "$dev" ] && [ $save = 0 ] || usage 1
				if [ -z "$running" ]; then
					for u in $USB_DEVICES; do printf '%s\t%s\tstopped\tstored\n' "$u" "$(usb_id "$u")"; done
					exit 0
				fi
				ids=$(qmp "$dir" '{"execute":"qom-list","arguments":{"path":"/machine/peripheral"}}' |
					jq -r '.return[]? | select(.type == "child<usb-host>") | .name')
				for id in $ids; do
					u=$(printf '%s' "$id" | sed -n 's/^usb-\([0-9a-f]\{4\}\)-\([0-9a-f]\{4\}\)$/\1:\2/p')
					[ -n "$u" ] || continue
					att=$(qmp "$dir" "{\"execute\":\"qom-get\",\"arguments\":{\"path\":\"/machine/peripheral/$id\",\"property\":\"attached\"}}" | jq -r '.return')
					case $att in true) st=attached ;; *) st='waiting (not on the host)' ;; esac
					case " $USB_DEVICES " in *" $u "*) sv=stored ;; *) sv='not stored' ;; esac
					printf '%s\t%s\t%s\t%s\n' "$u" "$id" "$st" "$sv"
				done
				for u in $USB_DEVICES; do
					echo "$ids" | grep -qx "$(usb_id "$u")" || printf '%s\t%s\t%s\t%s\n' "$u" "$(usb_id "$u")" 'not in the VM' stored
				done
				;;
			add | del)
				[ -n "$dev" ] || usage 1
				id=$(usb_id "$dev")
				if [ -n "$running" ]; then
					if [ "$action" = add ]; then
						qmp "$dir" '{"execute":"qom-list","arguments":{"path":"/machine/peripheral"}}' | grep -q '"name": *"xhci"' ||
							die "$name: no xhci controller (started before USB support): restart it (vm.sh stop/start $name)"
						r=$(qmp "$dir" "{\"execute\":\"device_add\",\"arguments\":{\"driver\":\"usb-host\",\"bus\":\"xhci.0\",\"vendorid\":$((0x${dev%%:*})),\"productid\":$((0x${dev#*:})),\"id\":\"$id\"}}")
					else
						r=$(qmp "$dir" "{\"execute\":\"device_del\",\"arguments\":{\"id\":\"$id\"}}")
					fi
					case $r in
						*'"return"'*) echo "$name: $action $dev ($id)" >&2 ;;
						*) die "$name: $action $dev: $(printf '%s' "$r" | jq -r '.error.desc // .' 2>/dev/null || echo "$r")" ;;
					esac
				elif [ $save = 0 ]; then
					die "$name: not running (--save changes only what start passes through)"
				fi
				if [ $save = 1 ]; then
					if [ "$action" = add ]; then USB_DEVICES=$(usb_list_add "$USB_DEVICES" "$dev")
					else USB_DEVICES=$(usb_list_del "$USB_DEVICES" "$dev"); fi
					vm_env_write "$dir"
					echo "$name: stored USB_DEVICES=\"$USB_DEVICES\"" >&2
				fi
				;;
			*) usage 1 ;;
		esac
		;;
	-h | --help | help) usage ;;
	*) usage 1 ;;
esac
