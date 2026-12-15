zynthian's Qt UI on Arch Linux in QEMU (x86_64, UEFI): Arch with the arch-builds packages, greetd → cage → zynthian full-screen, PipeWire with pipewire-jack, zynthian-webconf on port 8080. Built weekly and after each zynthian-ui release by [zynthian-image.yml](https://github.com/hjanetzek/arch-builds/actions/workflows/zynthian-image.yml); the files are replaced in place.

| File | |
|---|---|
| `zynthian-arch-amd64.qcow2` | the disk: zstd-compressed qcow2 (QEMU 5.1 or newer), 8 GB virtual; boots in place |
| `zynthian-arch-amd64.qcow2.sha256` | its SHA-256 |
| `zynthian-arch-amd64.packages.txt` | the installed packages (`pacman -Q`) |

Login `user` / `raspberry` (SSH with the password, sudo asks for it). How to run it (QEMU command lines for Arch and Debian/Ubuntu), ports and what's inside: [docs/qemu-image.md](https://github.com/hjanetzek/arch-builds/blob/main/docs/qemu-image.md).
