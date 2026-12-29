# tools/image-rpi/rootfs.sh's device part for raspberrypi-4 (sourced, in the container, after the
# user is made): the box master's network and the image user's groups.

# Ethernet (the Pi's onboard bcmgenet): DHCP when a router answers, always the box cable's fixed
# address (the master: 172.16.46.1, the slave e.g. the Duet .2) and an IPv4 link-local address; a
# lower-numbered file than ALARM's own, so it wins (networkd takes the first match)
cat > /etc/systemd/network/10-box-wired.network <<'EOT'
# arch-builds raspberrypi-4: the nura box master's wired link (nura-builds docs/odroid-n2-netjack2.md)
[Match]
Driver=bcmgenet

[Network]
DHCP=ipv4
Address=172.16.46.1/24
LinkLocalAddressing=ipv4
MulticastDNS=yes
EOT

# the box user: audio (the sound card; the box units also set it), i2c (the kit's encoders, later);
# ALARM's default user alarm (password alarm) removed
groupadd -rf i2c
usermod -aG audio,i2c "$user"
[[ $user == alarm ]] || ! id alarm >/dev/null 2>&1 || userdel -r alarm 2>/dev/null || true

# zynthian with the V4 kit (encoders through zyncoder-hw, the panel through Qt linuxfb): arch-builds'
# repository, in the build's pacman.conf and in the image's (rootfs.sh puts its saved copy back at
# the end)
curl -fsSL -o /tmp/arch-builds.asc https://raw.githubusercontent.com/hjanetzek/arch-builds/main/keys/arch-builds.asc
pacman-key --add /tmp/arch-builds.asc >/dev/null
pacman-key --lsign-key 42B659DCF79126CDDCA7F28A78B1BEB69719E799 >/dev/null
rm -f /tmp/arch-builds.asc
for c in /etc/pacman.conf /root/pacman.conf.orig; do
	grep -q '^\[arch-builds\]' "$c" ||
		sed -i '0,/^\[core\]/s//[arch-builds]\nServer = https:\/\/github.com\/hjanetzek\/arch-builds\/releases\/download\/$arch\n\n[core]/' "$c"
done
# zynthian-hw: zyncoder-hw (the kits' libzyncore builds), udev rules and groups for GPIO/I2C/SPI,
# zynthian-kit; JACK is jack2 (the box master's jackd)
pacman -Sy --noconfirm --needed zynthian-hw zynthian-desktop zynthian-ui zynthian-sys-config zynthian-data
# the kit's hardware settings into the user's zynthian configuration, the user's groups (gpio, i2c,
# spi, audio, realtime, video, input); the boot lines it prints are in CONFIG_TXT already
zynthian-kit --user "$user" V4

# the panel: no text console on it, no cursor (ZynthianOS' kernel options)
sed -i '1 s/$/ fbcon=map:22 vt.global_cursor_default=0/' /boot/cmdline.txt
# its backlight comes up powered down (bl_power 4): on, writable for group video
cat > /etc/udev/rules.d/92-zynthian-backlight.rules <<'EOT'
# arch-builds raspberrypi-4: the ZynScreen's backlight (piscreen2r-backlight) on, writable for video
ACTION=="add", SUBSYSTEM=="backlight", KERNEL=="soc:backlight", ATTR{bl_power}="0", RUN+="/bin/chgrp video /sys%p/bl_power /sys%p/brightness", RUN+="/bin/chmod g+w /sys%p/bl_power /sys%p/brightness"
EOT
# the ADS7846 reports both axes flipped: libinput's calibration (Qt uses libinput)
cat > /etc/udev/rules.d/91-zynscreen-touch.rules <<'EOT'
# arch-builds raspberrypi-4: the ZynScreen's ADS7846 touch, both axes flipped (as ZynthianOS' X calibration)
ACTION=="add|change", KERNEL=="event*", ATTRS{name}=="ADS7846 Touchscreen", ENV{LIBINPUT_CALIBRATION_MATRIX}="-1 0 1 0 -1 1"
EOT
