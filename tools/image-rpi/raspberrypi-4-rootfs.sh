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
