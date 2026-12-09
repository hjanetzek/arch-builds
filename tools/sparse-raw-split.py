#!/usr/bin/env python3
# (copied from nura-builds, branch hermes, tools/sparse-raw-split.py at cde5128)
"""Split an Android sparse image into pieces that old bootloaders can write.

  sparse-raw-split.py IMAGE OUTPREFIX [MAX_MB]

Some MediaTek LKs (the Redmi Note 2's, docs/xiaomi-hermes.md) parse only RAW and DONT_CARE chunks:
a FILL chunk (libsparse's zero runs, half of a pmbootstrap image) fails with "Unknown chunk type".
And fastboot re-sparses images above the bootloader's max-download-size, creating FILL chunks
again. So: expand every FILL chunk to RAW data and write pieces OUTPREFIX.NN.img, each a complete
sparse image of the whole partition size: its own region as RAW chunks, everything else DONT_CARE,
each smaller than MAX_MB (default 120; LK's limit is 128 MB). Flash them in order:

  for f in OUTPREFIX.*.img; do fastboot flash userdata "$f"; done

DONT_CARE leaves a region as it is, and every block is RAW in exactly one piece, so after the last
piece the partition holds the whole image (the original's DONT_CARE regions stay unwritten).
"""
import struct, sys

RAW, FILL, DONT_CARE, CRC32 = 0xCAC1, 0xCAC2, 0xCAC3, 0xCAC4


def chunks(path):
    """(type, blocks, data or fill bytes) of the input image, and its header values"""
    f = open(path, 'rb')
    magic, major, minor, fhs, chs, bs, blocks, nchunks, _crc = struct.unpack('<IHHHHIIII', f.read(28))
    assert magic == 0xED26FF3A, 'not an Android sparse image'
    f.seek(fhs)
    out = []
    for _ in range(nchunks):
        t, _r, n, total = struct.unpack('<HHII', f.read(12))
        f.seek(chs - 12, 1)
        body = total - chs
        if t == RAW:
            out.append((RAW, n, (f.tell(), body)))
            f.seek(body, 1)
        elif t == FILL:
            out.append((FILL, n, f.read(4)))
        elif t == DONT_CARE:
            out.append((DONT_CARE, n, None))
        elif t == CRC32:
            f.read(body)
        else:
            raise SystemExit('unknown chunk type %#x' % t)
    return f, bs, blocks, out


def main():
    src, prefix = sys.argv[1], sys.argv[2]
    max_bytes = int(sys.argv[3] if len(sys.argv) > 3 else 120) * 1024 * 1024
    f, bs, total_blocks, cl = chunks(src)
    # the image as (start block, blocks, kind, payload) with FILL expanded later, DONT_CARE dropped
    regions, pos = [], 0
    for t, n, p in cl:
        if t != DONT_CARE:
            regions.append((pos, n, t, p))
        pos += n
    assert pos == total_blocks
    per_piece = max_bytes // bs - 4                  # RAW blocks per piece (headers aside)
    pieces, cur, cur_n = [], [], 0
    for start, n, t, p in regions:
        off = 0
        while off < n:
            take = min(n - off, per_piece - cur_n)
            cur.append((start + off, take, t, p, off))
            cur_n += take
            off += take
            if cur_n >= per_piece:
                pieces.append(cur)
                cur, cur_n = [], 0
    if cur:
        pieces.append(cur)
    for i, piece in enumerate(pieces):
        name = '%s.%02d.img' % (prefix, i)
        body = []                                    # (type, blocks, bytes or None)
        pos = 0
        for start, n, t, p, off in piece:
            if start > pos:
                body.append((DONT_CARE, start - pos, None))
            if t == RAW:
                o, _len = p
                f.seek(o + off * bs)
                data = f.read(n * bs)
            else:                                    # FILL: the 4-byte pattern, n blocks of it
                data = p * (n * bs // 4)
            body.append((RAW, n, data))
            pos = start + n
        if pos < total_blocks:
            body.append((DONT_CARE, total_blocks - pos, None))
        with open(name, 'wb') as o:
            o.write(struct.pack('<IHHHHIIII', 0xED26FF3A, 1, 0, 28, 12, bs, total_blocks, len(body), 0))
            for t, n, data in body:
                o.write(struct.pack('<HHII', t, 0, n, 12 + (len(data) if data else 0)))
                if data:
                    o.write(data)
        print('%s: %d chunks, %d RAW blocks' % (name, len(body), sum(n for t, n, _ in body if t == RAW)))


if __name__ == '__main__':
    main()
