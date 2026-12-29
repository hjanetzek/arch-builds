# zynthian's kiosk on Arch (sourced, functions only), shared by the zynthian test VM
# (tools/vm-zynthian-setup.sh, run over SSH in a booted VM: tools/vm-base.sh and vm.sh send this
# file in front of it) and the public QEMU image (tools/image-qemu/setup.sh, in a chroot without
# a running systemd). docs/test-vm.md, docs/qemu-image.md.
#
# The kiosk itself is the package zynthian-kiosk (pkgs/zynthian/zynthian-kiosk: greetd -> cage ->
# zynthian-desktop with the Qt UI full-screen, as nura-builds' postmarketos-ui-zynthian; its
# session scripts, greetd's configuration and drop-in, /etc/default/zynthian, the first run,
# zynthian-kiosk-setup), so that `pacman -Syu` brings kiosk fixes to existing machines. What stays
# here is per machine (kiosk_setup):
#   - zynthian-kiosk-setup USER (the package's: autologin user, groups realtime/audio/video/input,
#     lingering, webconf from boot, greetd enabled)
#   - USER's password "raspberry" (Nura's images: the webconf and, in the public image, the SSH and
#     sudo password); no sudo lecture
#   - the ALSA sequencer on the 1 ms system timer (these are VMs: every HR timer tick is a VM exit)

# The kiosk's packages: zynthian-kiosk depends on the rest (docs/qemu-image.md); pipewire-jack by
# name: the kiosk takes either provider of jack, and pacman would pick jack2
kiosk_packages=(zynthian-kiosk pipewire-jack)

arch_builds_key=42B659DCF79126CDDCA7F28A78B1BEB69719E799

# kiosk_online: a running systemd (a booted VM), not a chroot
kiosk_online() { [ -d /run/systemd/system ]; }

# kiosk_repo_section [PACMAN_CONF]: [arch-builds] before [core] (docs/desktop.md), once
kiosk_repo_section() {
	local conf=${1:-/etc/pacman.conf}
	grep -q '^\[arch-builds\]' "$conf" && return 0
	sed -i '0,/^\[core\]/s//[arch-builds]\nServer = https:\/\/github.com\/hjanetzek\/arch-builds\/releases\/download\/$arch\n\n[core]/' "$conf"
}

# kiosk_add_repo: the key (from the repository's main branch) and the section, in a booted system
kiosk_add_repo() {
	grep -q '^\[arch-builds\]' /etc/pacman.conf && return 0
	curl -fsSL -o /tmp/arch-builds.asc https://raw.githubusercontent.com/hjanetzek/arch-builds/main/keys/arch-builds.asc
	pacman-key --init >/dev/null 2>&1 || true
	pacman-key --add /tmp/arch-builds.asc
	pacman-key --lsign-key "$arch_builds_key"
	kiosk_repo_section
}

kiosk_locale() {
	local host=$1
	sed -i 's/^#\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
	locale-gen >/dev/null
	echo LANG=en_US.UTF-8 >/etc/locale.conf
	if kiosk_online; then hostnamectl hostname "$host" 2>/dev/null || echo "$host" >/etc/hostname
	else echo "$host" >/etc/hostname; fi
}

# kiosk_setup USER WHAT: WHAT names the setup in the files' comments (e.g. "the zynthian test VM")
kiosk_setup() {
	local user=$1 what=$2
	getent passwd "$user" >/dev/null || { echo "no user $user" >&2; return 1; }

	# The kiosk's user (the package's setup command)
	zynthian-kiosk-setup "$user"

	# The password for webconf's login (Nura's images: raspberry)
	echo "$user:raspberry" | chpasswd
	# no sudo lecture at the first use
	printf '%s\n' "# arch-builds tools/zynthian-kiosk.sh: $what" 'Defaults lecture=never' >/etc/sudoers.d/05-no-lecture
	chmod 440 /etc/sudoers.d/05-no-lecture
	visudo -cq

	# The ALSA sequencer's queues on the 1 ms system timer, not the HR timer (zynthian-ui's
	# tools/qemu_setup.sh: every HR timer tick is a VM exit)
	cat >/etc/modprobe.d/snd-seq-timer.conf <<EOF
# arch-builds tools/zynthian-kiosk.sh ($what): ALSA sequencer queues on the 1 ms system timer (VM exits)
options snd-seq seq_default_timer_device=0
EOF
	! kiosk_online || echo 0 >/sys/module/snd_seq/parameters/seq_default_timer_device 2>/dev/null || true
}
