Arch Linux ARM for the **Lenovo IdeaPad Duet** (google-kukui, krane; MediaTek MT8183) on a **USB
stick**, with zynthian's Qt UI as a kiosk. Built by arch-builds' `duet-usb-image.yml`
(`tools/image-chromebook.sh google-kukui`); everything about it:
[docs/devices/google-kukui.md](https://github.com/hjanetzek/arch-builds/blob/main/docs/devices/google-kukui.md).

- Write it to a stick (all data on the stick is lost; `/dev/sdX` is the **stick**):
  `zstd -dc arch-google-kukui-usb.img.zst | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress`
  (when the image is in parts `.img.zst.00`, `.01`, ...: `cat arch-google-kukui-usb.img.zst.* | zstd -dc | sudo dd ...`)
- Boot it on the Duet in developer mode with USB boot enabled: **Ctrl+U** at the developer-mode
  screen. The internal eMMC is not touched: root is the stick's partition (root=PARTUUID).
- User `jeff`, password `raspberry` (console, sudo, zynthian's webconf); SSH with the keys of the
  GitHub account `hjanetzek` only. Change the password.
- Kernel updates (`pacman -Syu`) are written to the stick's inactive kernel partition and tried
  once (kukui-kpart).

`arch-google-kukui-usb.packages.txt`: the packages in the image; `SHA256SUMS`; `vmlinux.kpart`:
the image's signed kernel (for the stick's PARTUUID only).
