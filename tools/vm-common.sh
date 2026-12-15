# Shared by tools/vm-base.sh, vm-new.sh and vm-run.sh (sourced): directories, ports, starting and
# stopping a VM. The pattern is zynthian-ui's tools/vm_common.sh (the qt6-port session's), with the
# conventions agreed with it (AGENTS.md "A VM is OK too"):
#
#   $vm_root/PREFIX/PREFIX-YYYYMMDD[-N].qcow2   a base version (read-only) with .info, .packages
#   $vm_root/PREFIX/PREFIX-current              symlink to the newest version
#   $vm_root/PREFIX/.lock                       ours (create/refresh)
#   $vm_root/arch-base/.lock.ports              ours (port allocation, all variants)
#   $vm_root/NAME/disk.qcow2                    an overlay of a concrete base version
#   $vm_root/NAME/vm.env                        BASE=, SSH_PORT=, WEB_PORT=, WS_PORT= (qt6-port's
#                                               format), VARIANT=
#
# Variants (ARCH_BUILDS_VM_VARIANT or --variant; PREFIX): desktop (arch-base: KDE Plasma,
# tools/vm-desktop-setup.sh; the default of vm-base.sh / vm-new.sh) and zynthian (arch-zynthian:
# greetd + cage with zynthian's Qt UI and the test dependencies, tools/vm-zynthian-setup.sh; the
# default of tools/vm.sh). docs/test-vm.md.
#
# Ports: SSH 2600+N, webconf 8800+N, websocket 9000+N (qt6-port: 2400-2599, 8200-8399, 8600-8799;
# fixed VMs below 2400). Never touches $vm_root/base/ (qt6-port's) or the fixed VMs' directories.

vm_root=${ARCH_BUILDS_VM_ROOT:-/mnt/ssd860/qemu}
vm_user=user
ports_lock=$vm_root/arch-base/.lock.ports

# set_variant desktop|zynthian: base_dir, current, vm_prefix, setup_script
set_variant() {
	case $1 in
		desktop) vm_prefix=arch-base setup_script=vm-desktop-setup.sh vm_hostname=arch-desktop ;;
		zynthian) vm_prefix=arch-zynthian setup_script=vm-zynthian-setup.sh vm_hostname=arch-zynthian ;;
		*) die "unknown variant '$1' (desktop or zynthian)" ;;
	esac
	vm_variant=$1
	base_dir=$vm_root/$vm_prefix
	current=$base_dir/$vm_prefix-current
}

# variant_of_base FILE: desktop, zynthian or nothing (not one of our bases)
variant_of_base() {
	case $1 in
		"$vm_root"/arch-base/arch-base-*) echo desktop ;;
		"$vm_root"/arch-zynthian/arch-zynthian-*) echo zynthian ;;
	esac
}

vm_ssh_opts="-o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 -o ServerAliveInterval=30"

die() { echo "$*" >&2; exit 1; }

check_host() {
	[ -d "$vm_root" ] || die "$vm_root doesn't exist (drive not mounted? ARCH_BUILDS_VM_ROOT)"
	for t in qemu-system-x86_64 qemu-img; do
		command -v $t >/dev/null || die "$t not found on the host: ask the user to install it (Arch: qemu-base / qemu-img)"
	done
	[ -w /dev/kvm ] || die "no access to /dev/kvm: KVM is required"
}

vm_dir_of() { case $1 in */*) echo "$1" ;; *) echo "$vm_root/$1" ;; esac; }

# The PID of the VM in DIR (qemu.pid), if it runs
vm_pid() { [ -f "$1/qemu.pid" ] && kill -0 "$(cat "$1/qemu.pid")" 2>/dev/null && cat "$1/qemu.pid"; }

# vm_ssh PORT [CMD...]
vm_ssh() {
	p=$1
	shift
	# shellcheck disable=SC2086
	ssh $vm_ssh_opts -p "$p" "$vm_user@127.0.0.1" "$@"
}

backing_of() {
	qemu-img info -U --output=json "$1" 2>/dev/null |
		sed -n 's/^ *"full-backing-filename": *"\(.*\)",*$/\1/p' | head -n 1
}

alloc_of() { du -h "$1" 2>/dev/null | cut -f 1; }

port_free() { ! ss -Hltn "sport = :$1" 2>/dev/null | grep -q .; }

# pick_ports DIR: the first N where 2600+N, 8800+N, 9000+N are free and in no other vm.env under
# $vm_root (stopped VMs keep theirs; qt6-port's allocator reads ours the same way).
# Sets SSH_PORT WEB_PORT WS_PORT
pick_ports() {
	own=$1
	reserved=$(for f in "$vm_root"/*/vm.env; do
		[ -f "$f" ] && [ "$(dirname "$f")" != "$own" ] || continue
		sed -n 's/^\(SSH\|WEB\|WS\)_PORT=//p' "$f"
	done)
	n=0
	while :; do
		ok=1
		for p in $((2600 + n)) $((8800 + n)) $((9000 + n)); do
			if ! port_free "$p" || echo "$reserved" | grep -qx "$p"; then ok=0; break; fi
		done
		[ $ok = 0 ] || break
		n=$((n + 1))
		[ $n -lt 200 ] || die "no free ports in 2600-2799 / 8800-8999 / 9000-9199"
	done
	SSH_PORT=$((2600 + n)) WEB_PORT=$((8800 + n)) WS_PORT=$((9000 + n))
}

vm_env_write() {
	cat > "$1/vm.env.tmp" <<EOF
# arch-builds tools/vm.sh / vm-new.sh / vm-base.sh: an overlay of an Arch test VM base
BASE=$BASE
VARIANT=${VARIANT:-$(variant_of_base "$BASE")}
SSH_PORT=$SSH_PORT
WEB_PORT=$WEB_PORT
WS_PORT=$WS_PORT
CREATED=${CREATED:-$(date -Iseconds)}
EOF
	mv "$1/vm.env.tmp" "$1/vm.env"
}

load_env() {
	BASE= SSH_PORT= WEB_PORT= WS_PORT= CREATED= VARIANT=
	# shellcheck disable=SC1091
	. "$1/vm.env"
	[ -n "$VARIANT" ] || VARIANT=$(variant_of_base "$BASE")
}

# start_vm DIR [vm-run.sh options...]: in the background (run.log in DIR), wait for sshd
start_vm() {
	dir=$1
	shift
	[ -z "$(vm_pid "$dir")" ] || die "$dir: already running (PID $(vm_pid "$dir"))"
	rm -f "$dir/qemu.pid"
	setsid "$tools_dir/vm-run.sh" -d "$dir" -p "$SSH_PORT" -w "$WEB_PORT" -S "$WS_PORT" "$@" \
		< /dev/null > "$dir/run.log" 2>&1 &
	runner=$!
	i=0
	while [ -z "$(vm_pid "$dir")" ]; do
		i=$((i + 1))
		if [ $i -gt 600 ] || ! kill -0 $runner 2>/dev/null; then
			echo "QEMU didn't start:" >&2
			tail -n 20 "$dir/run.log" >&2
			exit 1
		fi
		sleep 0.2
	done
	wait_ssh "$dir" "$SSH_PORT"
}

wait_ssh() {
	i=0
	until ssh-keyscan -T 2 -p "$2" 127.0.0.1 >/dev/null 2>&1; do
		if [ -z "$(vm_pid "$1")" ]; then
			echo "QEMU exited:" >&2
			tail -n 20 "$1/run.log" >&2
			exit 1
		fi
		i=$((i + 1))
		[ $i -lt 600 ] || die "no SSH on port $2 after 10 minutes (see $1/serial.log)"
		sleep 1
	done
}

kill_pid() {
	kill "$1" 2>/dev/null || return 0
	i=0
	while kill -0 "$1" 2>/dev/null; do
		i=$((i + 1))
		[ $i -ne 50 ] || kill -9 "$1" 2>/dev/null || true
		sleep 0.2
	done
}

# stop_vm DIR PORT: sudo poweroff, kill after 90 s (a guest poweroff can hang)
stop_vm() {
	pid=$(vm_pid "$1") || { echo "$1: not running"; return 0; }
	vm_ssh "$2" 'sudo systemctl poweroff' 2>/dev/null || true
	i=0
	while kill -0 "$pid" 2>/dev/null; do
		i=$((i + 1))
		if [ $i -ge 180 ]; then
			echo "no clean shutdown in 90 s: killing QEMU" >&2
			kill_pid "$pid"
			break
		fi
		sleep 0.5
	done
	rm -f "$1/qemu.pid"
}

# qmp DIR COMMAND-JSON: one QMP command on the VM's socket (DIR/qmp.sock), prints the reply
qmp() {
	printf '%s\n' '{"execute":"qmp_capabilities"}' "$2" |
		socat -t 5 - "UNIX-CONNECT:$1/qmp.sock" | grep -v '"QMP"' | tail -n 1
}

set_variant "${ARCH_BUILDS_VM_VARIANT:-desktop}"
