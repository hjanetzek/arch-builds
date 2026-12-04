#!/bin/bash
# Inside the VM, as root (tools/vm-base.sh runs it over SSH; idempotent, also for a refresh): an
# Arch Linux desktop as a user would have it, plus what a test VM needs.
#   - KDE Plasma (Wayland) with SDDM, autologin of the user "user" into the Plasma session
#   - PipeWire (pipewire-pulse, pipewire-alsa, WirePlumber): Arch's default audio server; NOT
#     pipewire-jack, the realtime/audio groups or zynthian: those are docs/desktop.md's steps, done
#     in the test VM as a user would
#   - the arch-builds repository (key + [arch-builds] before [core], as docs/desktop.md)
#   - test settings: no screen locking/blanking, the ALSA sequencer on the 1 ms system timer (in a
#     VM every HR timer tick is a VM exit), no firewall, cloud-init off after the first boot
set -euo pipefail
user=${1:-user}

# A UTF-8 locale (the cloud image has none generated; Plasma wants one)
sed -i 's/^#\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
locale-gen >/dev/null
echo LANG=en_US.UTF-8 >/etc/locale.conf
hostnamectl hostname arch-desktop 2>/dev/null || echo arch-desktop >/etc/hostname

pacman -Syu --noconfirm --needed \
	plasma-desktop sddm sddm-kcm kscreen plasma-pa konsole dolphin spectacle kwalletmanager \
	xdg-desktop-portal-kde xorg-xwayland qt6-wayland breeze-gtk \
	pipewire pipewire-pulse pipewire-alsa wireplumber alsa-utils \
	noto-fonts mesa mesa-utils wayland-utils socat

# SDDM: autologin into Plasma (Wayland)
install -d /etc/sddm.conf.d
cat >/etc/sddm.conf.d/autologin.conf <<EOF
# tools/vm-desktop-setup.sh: the test VM logs in by itself
[Autologin]
User=$user
Session=plasma
Relogin=false
EOF
systemctl enable sddm.service
systemctl set-default graphical.target

# No screen locking or blanking (screenshots), no wallet prompts
home=$(getent passwd "$user" | cut -d: -f6)
install -d -o "$user" -g "$user" "$home/.config"
cat >"$home/.config/kscreenlockerrc" <<EOF
[Daemon]
Autolock=false
LockOnResume=false
Timeout=0
EOF
cat >"$home/.config/powerdevilrc" <<EOF
[AC][Display]
DimDisplayWhenIdle=false
TurnOffDisplayWhenIdle=false
[AC][SuspendAndShutdown]
AutoSuspendAction=0
EOF
cat >"$home/.config/kwalletrc" <<EOF
[Wallet]
Enabled=false
EOF
chown "$user:$user" "$home/.config/kscreenlockerrc" "$home/.config/powerdevilrc" "$home/.config/kwalletrc"

# The arch-builds repository, as docs/desktop.md section 2 says
if ! grep -q '^\[arch-builds\]' /etc/pacman.conf; then
	curl -fsSL -o /tmp/arch-builds.asc https://raw.githubusercontent.com/hjanetzek/arch-builds/main/keys/arch-builds.asc
	pacman-key --add /tmp/arch-builds.asc
	pacman-key --lsign-key 42B659DCF79126CDDCA7F28A78B1BEB69719E799
	sed -i '0,/^\[core\]/s//[arch-builds]\nServer = https:\/\/github.com\/hjanetzek\/arch-builds\/releases\/download\/$arch\n\n[core]/' /etc/pacman.conf
	pacman -Sy
fi

# The ALSA sequencer's queues on the 1 ms system timer, not the HR timer (zynthian-ui's
# tools/qemu_setup.sh: PipeWire's MIDI bridge keeps a queue running, every HR tick is a VM exit)
cat >/etc/modprobe.d/snd-seq-timer.conf <<EOF
# tools/vm-desktop-setup.sh: ALSA sequencer queues on the 1 ms system timer (VM exits)
options snd-seq seq_default_timer_device=0
EOF
echo 0 >/sys/module/snd_seq/parameters/seq_default_timer_device 2>/dev/null || true

# Every SSH connection comes from QEMU's NAT gateway (10.0.2.2): no per-source penalties (cloud-init
# wrote this on the first boot; again for bases made before)
printf '%s\n' "# tools/vm-desktop-setup.sh: all connections come from QEMU's NAT gateway" "PerSourcePenalties no" \
	>/etc/ssh/sshd_config.d/10-arch-builds-vm.conf

# No firewall (the cloud image has none enabled; make sure)
for s in ufw firewalld nftables iptables ip6tables; do
	systemctl disable --now "$s.service" >/dev/null 2>&1 || true
done

# cloud-init did its job (user, key, sudo, the root filesystem grown): off from now on
touch /etc/cloud/cloud-init.disabled

rm -rf /var/cache/pacman/pkg/*
journalctl -q --vacuum-time=1s >/dev/null 2>&1 || true
fstrim -a >/dev/null 2>&1 || true
echo "desktop setup done"
