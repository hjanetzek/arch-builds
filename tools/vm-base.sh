#!/bin/sh
usage_text='The base VMs: prepared, read-only qcow2 images that test VMs start from as overlays
(tools/vm-new.sh, tools/vm.sh). Made from the Arch Linux cloud image: cloud-init (NoCloud seed from
cloud-localds) creates the user "user" with your SSH keys (~/.ssh/id_*.pub) and passwordless sudo,
then the variant'"'"'s setup script runs (docs/test-vm.md):

  desktop    (arch-base; base made on demand) tools/vm-desktop-setup.sh: KDE Plasma (Wayland, SDDM
             autologin) with PipeWire, the arch-builds repository (docs/desktop.md "Tested in a VM")
  zynthian   (arch-zynthian, the default) tools/vm-zynthian-setup.sh: no KDE; greetd + cage with zynthian'"'"'s
             Qt UI (zynthian-desktop), PipeWire + pipewire-jack, webconf, grim, and zynthian-ui'"'"'s
             test dependencies (pytest, xvfb, a private jackd in /opt/jack)

Usage: vm-base.sh [--variant desktop|zynthian] COMMAND

  create     a new version from the newest Arch cloud image (downloaded to cache/vm/, SHA256 and
             signature checked with keys/arch-boxes.asc): first boot with the seed, the setup,
             poweroff; booted once more as an overlay (checks it, the guest trims) and flattened;
             read-only; PREFIX-current points to it
  refresh    a new version from PREFIX-current: booted as an overlay, the setup again
             (pacman -Syu), flattened
  list       the versions (size, overlays using each, * current)
  gc         delete the versions that are not current and that no overlay uses
  path       the current version'"'"'s file

Directory: /mnt/ssd860/qemu/PREFIX (ARCH_BUILDS_VM_ROOT) (PREFIX-YYYYMMDD[-N].qcow2, .info,
.packages, PREFIX-current, .lock). While create/refresh run, the VM is
/mnt/ssd860/qemu/arch-builds-base-work (desktop) or arch-builds-zynthian-work. 4 vCPUs.'
set -eu
export LC_ALL=C
tools_dir=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$tools_dir/.." && pwd)
. "$tools_dir/vm-common.sh"

usage() { printf '%s\n' "$usage_text"; exit "${1:-0}"; }
case ${1:-} in
	--variant) [ $# -ge 2 ] || usage 1; set_variant "$2"; shift 2 ;;
	--variant=*) set_variant "${1#--variant=}"; shift ;;
esac
[ $# -ge 1 ] || usage 1
cmd=$1
check_host
mkdir -p "$base_dir"
case $vm_variant in
	desktop) work=$vm_root/arch-builds-base-work ;;
	*) work=$vm_root/arch-builds-$vm_variant-work ;;
esac
size=40G
images=https://geo.mirror.pkgbuild.com/images/latest
t_start=$(date +%s)
step() { echo "[$(( $(date +%s) - t_start )) s] $*"; }

new_version() {
	# after the highest of today's versions, also when gc removed older ones of today (a name is
	# never reused: overlays and .info files name their base)
	d=$vm_prefix-$(date +%Y%m%d)
	n=0
	for f in "$base_dir/$d".qcow2 "$base_dir/$d"-*.qcow2; do
		[ -e "$f" ] || continue
		k=${f%.qcow2}
		k=${k#"$base_dir/$d"}
		k=${k#-}
		k=${k:-1}
		[ "$k" -le "$n" ] || n=$k
	done
	if [ -s "$base_dir/.last-version" ]; then
		case $(cat "$base_dir/.last-version") in
			"$d") [ "$n" -ge 1 ] || n=1 ;;
			"$d"-*) k=$(sed "s/^$d-//" "$base_dir/.last-version"); [ "$k" -le "$n" ] || n=$k ;;
		esac
	fi
	if [ $n = 0 ]; then echo "$d"; else echo "$d-$((n + 1))"; fi
}

lock() {
	exec 9>"$base_dir/.lock"
	flock -n 9 || die "another vm-base.sh create/refresh runs"
	[ -z "$(vm_pid "$work")" ] || die "$work runs (left over?): stop it"
	rm -rf "$work"
	mkdir -p "$work"
}

# The newest cloud image in cache/vm/, checked; prints its path
fetch_image() {
	d=$repo/cache/vm
	mkdir -p "$d"
	name=$(curl -fsSL "$images/" | grep -o 'Arch-Linux-x86_64-cloudimg-[0-9.]*\.qcow2"' | tr -d '"' | sort -V | tail -n 1)
	[ -n "$name" ] || die "no cloud image listed at $images/"
	for x in .SHA256 .sig ""; do
		[ -s "$d/$name$x" ] || curl -fsSL -o "$d/$name$x" "$images/$name$x" || die "download of $name$x failed"
	done
	(cd "$d" && sha256sum -c --quiet "$name.SHA256") >&2 || die "$name: SHA256 mismatch"
	g=$(mktemp -d)
	GNUPGHOME=$g gpg -q --import "$repo/keys/arch-boxes.asc" 2>/dev/null
	GNUPGHOME=$g gpg --verify "$d/$name.sig" "$d/$name" 2>&1 | grep -q '^gpg: Good signature from "arch-boxes' ||
		{ rm -rf "$g"; die "$name: bad signature (keys/arch-boxes.asc)"; }
	rm -rf "$g"
	echo "$d/$name"
}

# The cloud-init seed: the user with the SSH key(s) and passwordless sudo, the root grown
make_seed() {
	command -v cloud-localds >/dev/null || die "cloud-localds not found: ask the user to install cloud-image-utils"
	keys=$(cat "$HOME"/.ssh/id_*.pub 2>/dev/null | sed 's/^/      - /')
	[ -n "$keys" ] || die "no ~/.ssh/id_*.pub"
	cat >"$work/user-data" <<EOF
#cloud-config
hostname: $vm_hostname
users:
  - name: $vm_user
    groups: [wheel]
    shell: /bin/bash
    lock_passwd: true
    sudo: "ALL=(ALL) NOPASSWD:ALL"
    ssh_authorized_keys:
$keys
# every SSH connection comes from QEMU's NAT gateway (10.0.2.2): OpenSSH's per-source penalties
# (the SSH polling during boot counts as "connections without attempting authentication") would
# lock the host out
write_files:
  - path: /etc/ssh/sshd_config.d/10-arch-builds-vm.conf
    content: |
      # tools/vm-base.sh: all connections come from QEMU's NAT gateway
      PerSourcePenalties no
growpart:
  mode: auto
  devices: ["/"]
resize_rootfs: true
EOF
	printf 'instance-id: arch-builds-%s\nlocal-hostname: %s\n' "$vm_variant" "$vm_hostname" >"$work/meta-data"
	cloud-localds "$work/seed.iso" "$work/user-data" "$work/meta-data"
}

# The work VM: boot, setup, metadata, poweroff
prepare() {
	pick_ports "$work"
	BASE=$(backing_of "$work/disk.qcow2") CREATED= OWNER=vm-base
	echo "the $vm_variant base's work VM (tools/vm-base.sh create/refresh)" >"$work/purpose"
	vm_env_write "$work"
	step "booting (SSH $SSH_PORT)"
	start_vm "$work" -c 4 "$@"
	# (sshd answers before cloud-init has made the user)
	i=0
	until vm_ssh "$SSH_PORT" 'sudo -n true' 2>/dev/null; do
		i=$((i + 1))
		[ $i -lt 300 ] || die "no key login with sudo after 5 minutes (cloud-init? $work/serial.log)"
		sleep 1
	done
	# the boot finished (an SSH session early in the boot was cut off: exit 255, no output)
	vm_ssh "$SSH_PORT" 'sudo cloud-init status --wait >/dev/null 2>&1; systemctl is-system-running --wait >/dev/null 2>&1; true' || true
	i=0
	until vm_ssh "$SSH_PORT" true 2>/dev/null; do
		i=$((i + 1)); [ $i -lt 60 ] || die "SSH gone after the boot"; sleep 2
	done
	step "setup (tools/$setup_script; log $work/setup.log)"
	case $vm_variant in
		desktop) setup_args=$vm_user ;;
		*) setup_args="all $vm_user" ;;
	esac
	# the zynthian variant: the kiosk part it shares with the public image (functions) in front
	case $vm_variant in
		zynthian) setup_files="$tools_dir/zynthian-kiosk.sh $tools_dir/$setup_script" ;;
		*) setup_files=$tools_dir/$setup_script ;;
	esac
	# shellcheck disable=SC2086 # a list of files
	cat $setup_files | vm_ssh "$SSH_PORT" "sudo bash -s $setup_args" >"$work/setup.log" 2>&1 || {
		tail -n 30 "$work/setup.log" >&2
		die "setup failed (the VM keeps running: ssh -p $SSH_PORT $vm_user@127.0.0.1)"
	}
	vm_ssh "$SSH_PORT" 'pacman -Q' >"$work/packages"
	{
		echo "version=$version"
		echo "created=$(date -Iseconds)"
		echo "mode=$mode"
		echo "source=$source"
		echo "previous=${previous:-}"
		vm_ssh "$SSH_PORT" '. /etc/os-release; echo "os=$PRETTY_NAME"; echo "kernel=$(pacman -Q linux) (booted $(uname -r))"
			echo "variant='"$vm_variant"'"
			if pacman -Q plasma-desktop >/dev/null 2>&1; then echo "plasma=$(pacman -Q plasma-desktop) $(pacman -Q kwin)"; fi
			if pacman -Q zynthian-ui >/dev/null 2>&1; then echo "zynthian=$(pacman -Q zynthian-ui zynthian-desktop zynthian-webconf uniwidgets | tr "\n" " ")"
				echo "session=$(pacman -Q zynthian-kiosk greetd cage | tr "\n" " ")"; echo "jack_private=$(cat /opt/jack/.pkg)"; fi
			echo "pipewire=$(pacman -Q pipewire wireplumber | tr "\n" " ")"
			echo "root=$(findmnt -no SOURCE,FSTYPE,SIZE /)"'
	} >"$work/info"
	step "powering off"
	stop_vm "$work" "$SSH_PORT"
}

publish() {
	dst=$base_dir/$version.qcow2
	mv "$1" "$dst.tmp"
	chmod a-w "$dst.tmp"
	mv "$dst.tmp" "$dst"
	cp "$work/info" "$base_dir/$version.info"
	echo "size_allocated=$(alloc_of "$dst")" >>"$base_dir/$version.info"
	cp "$work/packages" "$base_dir/$version.packages"
	chmod a-w "$base_dir/$version.info" "$base_dir/$version.packages"
	echo "$version" >"$base_dir/.last-version"
	ln -sfn "$version.qcow2" "$base_dir/.current.tmp"
	mv -Tf "$base_dir/.current.tmp" "$current"
	rm -rf "$work"
	step "$dst ($(alloc_of "$dst")); $(basename "$current") -> $version"
}

second_boot_and_flatten() {
	step "second boot (as an overlay: checks the setup after a reboot; the guest's trims free space)"
	mv "$work/disk.qcow2" "$work/first.qcow2"
	qemu-img create -q -f qcow2 -b "$work/first.qcow2" -F qcow2 "$work/disk.qcow2"
	prepare
	step "flattening"
	qemu-img convert -O qcow2 "$work/disk.qcow2" "$work/flat.qcow2"
	publish "$work/flat.qcow2"
}

case $cmd in
	create)
		lock
		mode=create previous=
		step "the cloud image"
		image=$(fetch_image)
		version=$(new_version)
		source="$(basename "$image") (sha256 $(cut -c1-16 "$image.SHA256"), signature good)"
		step "$version from $(basename "$image")"
		qemu-img convert -O qcow2 "$image" "$work/disk.qcow2"
		qemu-img resize -q "$work/disk.qcow2" "$size"
		make_seed
		prepare -s "$work/seed.iso"
		second_boot_and_flatten
		;;
	refresh)
		lock
		[ -e "$current" ] || die "no $(basename "$current"): vm-base.sh --variant $vm_variant create"
		mode=refresh previous=$(readlink -f "$current")
		version=$(new_version)
		source=$(sed -n 's/^source=//p' "${previous%.qcow2}.info")
		step "$version from $(basename "$previous")"
		qemu-img create -q -f qcow2 -b "$previous" -F qcow2 "$work/disk.qcow2"
		prepare
		step "flattening"
		qemu-img convert -O qcow2 "$work/disk.qcow2" "$work/flat.qcow2"
		publish "$work/flat.qcow2"
		;;
	path)
		[ -e "$current" ] || die "no $(basename "$current"): vm-base.sh --variant $vm_variant create"
		readlink -f "$current"
		;;
	gc)
		exec 9>"$base_dir/.lock"
		flock -n 9 || die "a vm-base.sh create/refresh runs"
		cur=$(readlink -f "$current" 2>/dev/null || true)
		refs=$(for f in "$vm_root"/*/disk.qcow2; do [ -f "$f" ] && readlink -f "$(backing_of "$f")"; done 2>/dev/null)
		for f in "$base_dir"/"$vm_prefix"-*.qcow2; do
			[ -f "$f" ] && [ "$f" != "$cur" ] || continue
			if echo "$refs" | grep -qxF "$f"; then
				echo "kept:    $(basename "$f" .qcow2) (overlays use it)"
				continue
			fi
			rm -f "$f" "${f%.qcow2}.info" "${f%.qcow2}.packages"
			echo "removed: $(basename "$f" .qcow2)"
		done
		;;
	list)
		cur=$(readlink -f "$current" 2>/dev/null || true)
		refs=$(for f in "$vm_root"/*/disk.qcow2; do [ -f "$f" ] && readlink -f "$(backing_of "$f")"; done 2>/dev/null)
		for f in "$base_dir"/"$vm_prefix"-*.qcow2; do
			[ -f "$f" ] || continue
			mark=' '
			[ "$f" != "$cur" ] || mark='*'
			printf '%s %-24s %7s  overlays: %s\n' "$mark" "$(basename "$f" .qcow2)" "$(alloc_of "$f")" \
				"$(echo "$refs" | grep -cxF "$f" || true)"
		done
		;;
	-h | --help) usage ;;
	*) usage 1 ;;
esac
