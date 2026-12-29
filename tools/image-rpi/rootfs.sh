#!/bin/bash
# tools/image-rpi.sh's first step, as root in a container started from ALARM's Raspberry Pi root
# filesystem (docker import of the tarball): the Pi's root filesystem, /boot included.
# /conf/device.conf (the device's settings plus DISK_ID), /in/password, /in/authorized_keys,
# /image (this directory: overlays/), /repo (out/<arch>/, read-only: LOCAL_PACKAGES).
set -euo pipefail
. /conf/device.conf
user=${IMAGE_USER:-alarm}

# pacman in a container: Landlock fails there (qemu-user doesn't implement it), so the download
# sandbox is off while the image is built (as in tools/lib.sh) and restored afterwards
cp /etc/pacman.conf /root/pacman.conf.orig
sed -i 's/^#\(DisableSandboxFilesystem\)/\1/' /etc/pacman.conf
[[ -z ${EMULATED:-} ]] || sed -i 's/^#\(DisableSandboxSyscalls\)/\1/' /etc/pacman.conf

pacman-key --init >/dev/null
pacman-key --populate archlinuxarm >/dev/null

# everything current; mkinitcpio once at the end (without autodetect: that would look at the
# build host's hardware)
# packages of the tarball that conflict with the image's (REMOVE_PACKAGES; e.g. the aarch64
# tarball's linux-aarch64 + uboot-raspberrypi for linux-rpi + the Foundation's bootloader)
# shellcheck disable=SC2086 # a list
[[ -z ${REMOVE_PACKAGES:-} ]] || pacman -Rdd --noconfirm $REMOVE_PACKAGES
# shellcheck disable=SC2086 # a list
pacman -Syu --noconfirm --needed $PACKAGES
for p in $LOCAL_PACKAGES; do
	f=$(ls -t /repo/"$p"-[0-9]*-"$ARCH".pkg.tar.zst 2>/dev/null | head -1)
	[[ -n $f ]] || { echo "error: $p not in out/$ARCH/ (tools/build.sh pkgs/.../$p --arch $ARCH)" >&2; exit 1; }
	pacman -U --noconfirm --needed "$f"
done
kver=$(pacman -Ql linux-rpi | sed -n 's|^linux-rpi /usr/lib/modules/\([^/]*\)/$|\1|p' | head -1)
mkinitcpio -k "$kver" -g /boot/initramfs-linux.img -S autodetect

# root and boot by PARTUUID (the disk identifier DISK_ID): the sdio overlay adds an MMC host, so
# mmcblk0 isn't guaranteed to stay the SD card. /boot nofail: a headless bench should still come
# up with SSH if the FAT partition has a problem
cat > /etc/fstab <<EOT
# <file system>             <dir>  <type>  <options>  <dump> <pass>
PARTUUID=$DISK_ID-02        /      ext4    defaults   0      1
PARTUUID=$DISK_ID-01        /boot  vfat    defaults,nofail  0  2
EOT
# no console on the UART (GPIO 14/15 belong to the Pico); tty1 stays
echo "root=PARTUUID=$DISK_ID-02 rw rootwait console=tty1 fsck.repair=yes" > /boot/cmdline.txt
systemctl mask serial-getty@ttyAMA0.service serial-getty@serial0.service serial-getty@ttyS0.service
printf '%s' "$CONFIG_TXT" >> /boot/config.txt
for o in $OVERLAYS; do
	dtc -q -@ -I dts -O dtb -o /boot/overlays/"$o".dtbo /image/overlays/"$o"-overlay.dts
	install -Dm644 /image/overlays/"$o"-overlay.dts /usr/local/share/arch-builds/overlays/"$o"-overlay.dts
done
# the sdio overlay and its parameters are linux-rpi's (raspberrypi-bootloader doesn't ship overlays)
grep -qE '^Name:\s+sdio$' /boot/overlays/README && ls /boot/overlays/sdio.dtbo

# the user: ALARM's alarm with a password of its own and the SSH keys, in wheel (sudo), uucp
# (the UART, ttyACM: Debug Probe) and plugdev (picotool's and openocd's udev rules); root locked
groupadd -rf plugdev
id "$user" >/dev/null 2>&1 || useradd -m -s /bin/bash "$user"
usermod -aG wheel,uucp,plugdev "$user"
printf '%s:%s\n' "$user" "$(cat /in/password)" | chpasswd
passwd -l root >/dev/null
printf '%s\n' 'Defaults lecture=never' '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
chmod 0440 /etc/sudoers.d/10-wheel
# the bench: passwordless sudo for alarm (agents run sudo over ssh; a tinkering device on the LAN,
# login only with the SSH keys or the console)
printf '%s\n' "$user ALL=(ALL:ALL) NOPASSWD: ALL" > /etc/sudoers.d/20-$user-nopasswd
chmod 0440 /etc/sudoers.d/20-$user-nopasswd
if [[ -s /in/authorized_keys ]]; then
	install -d -m700 -o "$user" -g "$user" /home/"$user"/.ssh
	install -m600 -o "$user" -g "$user" /in/authorized_keys /home/"$user"/.ssh/authorized_keys
	# key-only SSH: with passwordless sudo a password login would be root (the console keeps the
	# password); only with keys installed, so an image without them stays reachable
	install -d /etc/ssh/sshd_config.d
	echo 'PasswordAuthentication no' > /etc/ssh/sshd_config.d/10-key-only.conf
fi

# all Raspberry Pi USB devices (RP2040/RP2350 BOOTSEL, Debug Probe, the Pico's own firmware) for
# plugdev, also over SSH (uaccess only covers local sessions); ttyACM is uucp's anyway
cat > /etc/udev/rules.d/70-raspberrypi-usb.rules <<'EOT'
# arch-builds raspberrypi-2: Raspberry Pi USB devices (vendor 2e8a) for group plugdev
SUBSYSTEM=="usb", ATTRS{idVendor}=="2e8a", MODE="0660", GROUP="plugdev"
SUBSYSTEM=="hidraw", ATTRS{idVendor}=="2e8a", MODE="0660", GROUP="plugdev"
EOT

# mDNS: <hostname>.local through systemd-resolved (ALARM's eth0/en* DHCP configurations stay)
mkdir -p /etc/systemd/resolved.conf.d
printf '[Resolve]\nMulticastDNS=yes\n' > /etc/systemd/resolved.conf.d/50-mdns.conf
for n in /etc/systemd/network/*.network; do
	mkdir -p "$n.d"
	printf '[Network]\nMulticastDNS=yes\n' > "$n.d/50-mdns.conf"
done

# the root partition grows to the SD card at the first boot (MBR: systemd-repart can't)
cat > /usr/local/bin/rpi-grow-root <<'EOT'
#!/bin/bash
# arch-builds raspberrypi-2: grow the root partition (the last one) and its ext4 to the card
set -euo pipefail
part=$(findmnt -no SOURCE /)
disk=/dev/$(lsblk -no PKNAME "$part")
num=$(cat /sys/class/block/"${part#/dev/}"/partition)
echo ', +' | sfdisk -N "$num" --no-reread --force "$disk"
partx -u -n "$num" "$disk"
resize2fs "$part"
touch /var/lib/arch-builds-image/root-grown
EOT
chmod 755 /usr/local/bin/rpi-grow-root
cat > /etc/systemd/system/rpi-grow-root.service <<'EOT'
[Unit]
Description=Grow the root partition to the SD card (first boot)
ConditionPathExists=!/var/lib/arch-builds-image/root-grown
After=local-fs.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/rpi-grow-root

[Install]
WantedBy=multi-user.target
EOT

# the device's own part (tools/image-rpi/DEVICE-rootfs.sh), if it has one
if [[ -f /image/$DEVICE-rootfs.sh ]]; then
	# shellcheck disable=SC1090 # per device
	. /image/"$DEVICE"-rootfs.sh
fi

# the system's settings (hostname, hosts and resolv.conf are docker's bind mounts here: the
# assembly writes them)
echo 'LANG=C.UTF-8' > /etc/locale.conf
ln -sf /usr/share/zoneinfo/UTC /etc/localtime
# shellcheck disable=SC2086 # a list
systemctl enable $SERVICES
systemctl mask systemd-firstboot.service

# pacman as on the Pi: the sandbox back on
cp /root/pacman.conf.orig /etc/pacman.conf
rm -f /root/pacman.conf.orig
mkdir -p /var/lib/arch-builds-image
pacman -Q > /var/lib/arch-builds-image/packages.txt

# the kernel's options for driver work (linux-rpi-headers' .config)
cfg=/usr/lib/modules/$kver/build/.config
{
	echo "kernel $kver ($cfg)"
	grep -E '^(# )?CONFIG_(MODULES|MODULE_UNLOAD|MODVERSIONS|MODULE_SIG|MODULE_SIG_FORCE|DYNAMIC_DEBUG|DYNAMIC_DEBUG_CORE|FTRACE|FUNCTION_TRACER|FUNCTION_GRAPH_TRACER|DYNAMIC_FTRACE|EVENT_TRACING|TRACING|KPROBES|KPROBE_EVENTS|DEBUG_FS|DEBUG_INFO|DEBUG_INFO_BTF|IKCONFIG|IKCONFIG_PROC|MMC|MMC_BLOCK|MMC_BCM2835|MMC_SDHCI|MMC_SDHCI_IPROC|MMC_DEBUG|MMC_TEST|MMC_SDHCI_PLTFM|SDIO_UART|OF_OVERLAY|CONFIGFS_FS|LOCALVERSION|PREEMPT|PREEMPT_RT|PREEMPT_VOLUNTARY|HZ)[= ]' "$cfg" || true
	echo "mmc trace events: $(ls /usr/lib/modules/$kver/build/include/trace/events/mmc.h 2>/dev/null || echo 'include/trace/events/mmc.h not in the headers')"
} | tee /var/lib/arch-builds-image/kernel-config.txt
ls -la /boot | head -20
