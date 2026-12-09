# The phones' boot path (docs/mkinitfs-on-arch.md): postmarketOS' mkinitfs, its init scripts and
# busybox, unudhcpd, boot-deploy, generate-kernel-cmdline, mkbootimg-osm0sis (QCDT boot images).
# x86_64 too: the QEMU tests (tools/mkinitfs-test) use them.
ARCHES="x86_64 aarch64"
PACKAGES="busybox-initramfs unudhcpd generate-kernel-cmdline boot-deploy postmarketos-mkinitfs postmarketos-initramfs mkbootimg-osm0sis"
