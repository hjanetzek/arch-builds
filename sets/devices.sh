# Device packages and their kernels (pkgs/devices): the Xiaomi Redmi Note 2 (docs/devices/xiaomi-hermes.md),
# the Lenovo IdeaPad Duet (docs/devices/google-kukui.md: linux-google-kukui, device-google-kukui,
# alsa-ucm-conf-cros, nura-powerkey), the Google Pixel 3 (docs/devices/google-blueline.md: linux-google-blueline,
# its firmware, dtbo and UCM; the Qualcomm services below), the RT kernels of the Raspberry Pi 4 (docs/devices/rpi4.md) and the ODROID N2 (docs/devices/odroid-n2.md)
ARCHES="aarch64"
DIRS="pkgs/devices"
# the Qualcomm phones' services (pkgs/base; Pixel 3): QRTR library, remote file system, TFTP over
# QRTR, A/B slot control, MAC addresses
PACKAGES="qrtr rmtfs tqftpserv qbootctl bootmac"
