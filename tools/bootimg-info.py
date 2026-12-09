#!/usr/bin/env python3
"""The layout of Android boot images (header v0), side by side.

  tools/bootimg-info.py BOOT.IMG [BOOT.IMG...]

Prints per image: the header (sizes, load addresses, page size, header version, name, command
line), the kernel's form (gzip, the decompressed size, a boot shim in front of the arm64 Image as
the Redmi Note 2 needs it: "MZ" at 0x1000, a DTB appended after the gzip stream: its size and the
DTB's compatible strings) and the ramdisk's compression. With several images, a last line says
which header fields differ. Made to compare arch-builds' boot.img with nura-builds' working one
(docs/devices/xiaomi-hermes.md).
"""
import struct, sys, zlib


def compatible(dtb):
    """the root node's compatible strings of a flattened device tree"""
    try:
        magic, total, off_struct, off_strings = struct.unpack(">IIII", dtb[:16])
        if magic != 0xD00DFEED:
            return []
        p, depth = off_struct, 0
        while p < total:
            tok = struct.unpack(">I", dtb[p:p + 4])[0]
            p += 4
            if tok == 1:	# BEGIN_NODE
                end = dtb.index(b"\0", p)
                p = (end + 4) & ~3
                depth += 1
            elif tok == 2:	# END_NODE
                depth -= 1
            elif tok == 3:	# PROP
                ln, nameoff = struct.unpack(">II", dtb[p:p + 8])
                p += 8
                name = dtb[off_strings + nameoff:dtb.index(b"\0", off_strings + nameoff)]
                val = dtb[p:p + ln]
                p = (p + ln + 3) & ~3
                if depth == 1 and name == b"compatible":
                    return [s.decode() for s in val.split(b"\0") if s]
            elif tok == 9:
                break
    except (ValueError, struct.error):
        pass
    return []


def info(path):
    d = open(path, "rb").read()
    if d[:8] != b"ANDROID!":
        sys.exit(f"{path}: not an Android boot image")
    ks, ka, rs, ra, ss, sa, ta, ps, hv = struct.unpack("<9I", d[8:44])
    h = {
        "kernel_size": ks, "kernel_addr": hex(ka), "ramdisk_size": rs, "ramdisk_addr": hex(ra),
        "second_size": ss, "second_addr": hex(sa), "tags_addr": hex(ta), "page_size": ps,
        "header_version": hv, "name": d[48:64].split(b"\0")[0].decode(),
        "cmdline": d[64:576].split(b"\0")[0].decode(),
        "extra_cmdline": d[608:1632].split(b"\0")[0].decode(),
        "file_size": len(d),
    }
    k = d[ps:ps + ks]
    kern = "?"
    if k[:2] == b"\x1f\x8b":
        z = zlib.decompressobj(16 + zlib.MAX_WBITS)
        img = z.decompress(k)
        tail = z.unused_data
        shim = img[0x1000:0x1002] == b"MZ" and img[:2] != b"MZ"
        kern = f"gzip, {len(img)} bytes unpacked"
        kern += ", boot shim 4096 + arm64 Image" if shim else (", arm64 Image" if img[0x38:0x3c] == b"ARMd" else "")
        if tail[:4] == b"\xd0\x0d\xfe\xed":
            kern += f", DTB appended ({len(tail)} bytes: {', '.join(compatible(tail))})"
        elif tail:
            kern += f", {len(tail)} bytes after the gzip stream"
    h["kernel"] = kern
    ro = ps + (ks + ps - 1) // ps * ps
    rd = d[ro:ro + rs]
    h["ramdisk"] = {b"\x1f\x8b": "gzip", b"\x28\xb5": "zstd", b"\xfd\x37": "xz",
                    b"\x02\x21": "lz4", b"07": "cpio"}.get(rd[:2], rd[:4].hex())
    return h


def main():
    paths = sys.argv[1:]
    if not paths:
        sys.exit(__doc__)
    all_ = [info(p) for p in paths]
    for p, h in zip(paths, all_):
        print(f"== {p}")
        for k, v in h.items():
            print(f"  {k:15} {v}")
    if len(all_) > 1:
        same = ("kernel_addr", "ramdisk_addr", "second_addr", "tags_addr", "page_size",
                "header_version", "cmdline", "ramdisk")
        diff = [k for k in same if len({h[k] for h in all_}) > 1]
        print("differences in", ", ".join(same) + ":", ", ".join(diff) if diff else "none")


if __name__ == "__main__":
    main()
