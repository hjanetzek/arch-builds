#!/bin/sh
usage_text='A test VM: a copy-on-write overlay of an Arch base VM (tools/vm-base.sh), started headless;
its session logs in by itself (desktop: Plasma; zynthian: cage with zynthian'"'"'s Qt UI).
tools/vm.sh is the stable interface around this (docs/test-vm.md).

Usage: vm-new.sh [options] NAME              create /mnt/ssd860/qemu/NAME and start it
       vm-new.sh [options] start NAME        start an existing one
       vm-new.sh stop NAME                   power it off (kill after 90 s)
       vm-new.sh ssh NAME [CMD...]           a shell (or CMD) as "user"
       vm-new.sh screenshot NAME FILE.png    the screen (QEMU screendump; virgl: spectacle in the session)
       vm-new.sh list                        the overlays: base, size, state, ports
       vm-new.sh rm NAME                     kill it and delete its directory

  --variant desktop|zynthian  the base of a new VM (default desktop; ARCH_BUILDS_VM_VARIANT)
  --no-start  create only
  -D gtk      a window on the host'"'"'s desktop instead of headless
  -m MEM, -c CPUS, -R WxH, -A none|wav       vm-run.sh options (-A wav: the sound card output in
                                             NAME/audio.wav)

Only directories with disk.qcow2 + vm.env whose BASE is an arch-base or arch-zynthian version are
touched.'
set -eu
tools_dir=$(cd "$(dirname "$0")" && pwd)
. "$tools_dir/vm-common.sh"

usage() { printf '%s\n' "$usage_text"; exit "${1:-0}"; }

start=1 runopts= cmd= name=
while [ $# -gt 0 ]; do
	case $1 in
		--no-start) start=0 ;;
		--variant) set_variant "$2"; shift ;;
		--variant=*) set_variant "${1#--variant=}" ;;
		-m | -c | -R | -A | -D) runopts="$runopts $1 $2"; shift ;;
		-h | --help) usage ;;
		-*) usage 1 ;;
		*)
			if [ -z "$cmd" ]; then
				case $1 in
					start | stop | rm | list | ssh | screenshot) cmd=$1 ;;
					*) cmd=new name=$1 ;;
				esac
			elif [ -z "$name" ]; then
				name=$1
				case $cmd in ssh | screenshot) shift; break ;; esac
			else
				usage 1
			fi
			;;
	esac
	shift
done
[ -n "$cmd" ] || usage 1
check_host

need_name() { [ -n "$name" ] || usage 1; dir=$(vm_dir_of "$name"); }
# ours: an overlay of an arch-base or arch-zynthian version
need_ours() {
	[ -f "$dir/disk.qcow2" ] && [ -f "$dir/vm.env" ] || die "$dir: no disk.qcow2 + vm.env"
	load_env "$dir"
	[ -n "$(variant_of_base "$BASE")" ] || die "$dir: not an overlay of our bases (BASE=$BASE): not ours"
}

do_start() {
	need_ours
	[ -z "$(vm_pid "$dir")" ] || { echo "$name: running (SSH $SSH_PORT)"; return 0; }
	mkdir -p "${ports_lock%/*}"
	exec 8>"$ports_lock"
	flock 8
	keep=1
	for p in $SSH_PORT $WEB_PORT $WS_PORT; do port_free "$p" || keep=0; done
	[ $keep = 1 ] || pick_ports "$dir"
	vm_env_write "$dir"
	flock -u 8
	# shellcheck disable=SC2086
	start_vm "$dir" $runopts
	i=0
	until vm_ssh "$SSH_PORT" true 2>/dev/null; do
		i=$((i + 1)); [ $i -lt 60 ] || die "$name: SSH up, no key login"; sleep 1
	done
	echo "$name: running (PID $(vm_pid "$dir"))"
	# (tools/vm.sh prints the ports itself, as KEY=VALUE on stdout)
	[ -z "${ARCH_BUILDS_VM_BRIEF:-}" ] || return 0
	echo "  ssh:     ssh -p $SSH_PORT $vm_user@127.0.0.1   (tools/vm-new.sh ssh $name)"
	echo "  forward: webconf http://127.0.0.1:$WEB_PORT, websocket ws://127.0.0.1:$WS_PORT"
}

case $cmd in
	new)
		need_name
		[ ! -e "$dir/disk.qcow2" ] || die "$dir exists (vm-new.sh start $name)"
		[ -e "$current" ] || die "no base: tools/vm-base.sh --variant $vm_variant create"
		b=$(readlink -f "$current")
		mkdir -p "$dir"
		qemu-img create -q -f qcow2 -b "$b" -F qcow2 "$dir/disk.qcow2"
		mkdir -p "${ports_lock%/*}"
		exec 8>"$ports_lock"
		flock 8
		BASE=$b CREATED= VARIANT=$vm_variant
		pick_ports "$dir"
		vm_env_write "$dir"
		flock -u 8
		echo "$name: overlay of $(basename "$b")"
		[ $start = 0 ] || do_start
		;;
	start) need_name; do_start ;;
	stop) need_name; need_ours; stop_vm "$dir" "$SSH_PORT"; echo "$name: stopped" ;;
	rm)
		need_name; need_ours
		pid=$(vm_pid "$dir") || pid=
		[ -z "$pid" ] || kill_pid "$pid"
		rm -rf "$dir"
		echo "$name: removed"
		;;
	ssh)
		need_name; need_ours
		# shellcheck disable=SC2086
		if [ $# -eq 0 ]; then exec ssh $vm_ssh_opts -t -p "$SSH_PORT" "$vm_user@127.0.0.1"; fi
		# shellcheck disable=SC2086
		exec ssh $vm_ssh_opts -p "$SSH_PORT" "$vm_user@127.0.0.1" "$@"
		;;
	screenshot)
		need_name; need_ours
		[ $# -eq 1 ] || usage 1
		[ -n "$(vm_pid "$dir")" ] || die "$name: not running"
		f=$(readlink -f "$1")
		r=$(qmp "$dir" "{\"execute\":\"screendump\",\"arguments\":{\"filename\":\"$f\",\"format\":\"png\"}}")
		case $r in
			*'"return"'*) echo "$f" ;;
			*)
				# virgl scanouts (egl-headless) have no surface for QEMU's screendump: the
				# session's own screenshot on its Wayland display (grim in cage, KDE's spectacle)
				vm_ssh "$SSH_PORT" 'export XDG_RUNTIME_DIR=/run/user/$(id -u) DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id -u)/bus QT_QPA_PLATFORM=wayland
					export WAYLAND_DISPLAY=$(cd $XDG_RUNTIME_DIR && ls wayland-? | head -n 1)
					rm -f /tmp/vm-screenshot.png
					if command -v grim >/dev/null; then timeout 30 grim /tmp/vm-screenshot.png >/dev/null 2>&1
					else timeout 30 spectacle -b -n -f -o /tmp/vm-screenshot.png >/dev/null 2>&1; fi
					cat /tmp/vm-screenshot.png' >"$f" && [ -s "$f" ] || die "screenshot failed (screendump: $r; grim/spectacle in the session neither)"
				echo "$f"
				;;
		esac
		;;
	list)
		printf '%-24s %-26s %6s  %-8s %s\n' NAME BASE SIZE STATE "PORTS (ssh web ws)"
		for f in "$vm_root"/*/disk.qcow2; do
			[ -f "$f" ] || continue
			dir=$(dirname "$f")
			[ -f "$dir/vm.env" ] || continue
			load_env "$dir"
			[ -n "$(variant_of_base "$BASE")" ] || continue
			state=stopped
			[ -z "$(vm_pid "$dir")" ] || state=running
			printf '%-24s %-26s %6s  %-8s %s %s %s\n' "$(basename "$dir")" "$(basename "$BASE" .qcow2)" \
				"$(alloc_of "$f")" "$state" "$SSH_PORT" "$WEB_PORT" "$WS_PORT"
		done
		;;
esac
