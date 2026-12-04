#!/usr/bin/env python3
"""Level of a VM's sound card output (tools/vm-run.sh -A wav: QEMU writes 48 kHz stereo s16 to
DIR/audio.wav and fills in the header's sizes only when it exits, so this reads raw samples).

  wav-level.py FILE [START_BYTE [END_BYTE]] [--window SECONDS]

Prints the peak (dBFS) over the range, the share of windows above -60 dBFS, and per window
(default 10 s) peak and RMS. Standard library only.
"""
import array
import math
import sys

RATE, CHANNELS = 48000, 2


def db(v):
    return 20 * math.log10(v / 32768) if v > 0 else -math.inf


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    window = float(sys.argv[sys.argv.index("--window") + 1]) if "--window" in sys.argv else 10.0
    if "--window" in sys.argv:
        args.remove(sys.argv[sys.argv.index("--window") + 1])
    path = args[0]
    start = max(44, int(args[1])) if len(args) > 1 else 44
    end = int(args[2]) if len(args) > 2 else None
    start -= (start - 44) % (2 * CHANNELS)
    frames_per_window = int(window * RATE)
    peak_all, loud, n = 0, 0, 0
    with open(path, "rb") as f:
        f.seek(start)
        pos = start
        while end is None or pos < end:
            size = frames_per_window * 2 * CHANNELS
            if end is not None:
                size = min(size, end - pos)
            data = f.read(size - size % (2 * CHANNELS))
            if not data:
                break
            pos += len(data)
            s = array.array("h", data)
            if sys.byteorder != "little":
                s.byteswap()
            peak = max(abs(min(s)), max(s))
            rms = math.sqrt(sum(x * x for x in s) / len(s))
            t = (pos - start) / (2 * CHANNELS * RATE)
            print(f"{t:8.1f} s  peak {db(peak):7.1f} dBFS  rms {db(rms):7.1f} dBFS")
            peak_all = max(peak_all, peak)
            n += 1
            loud += peak > 32768 * 10 ** (-60 / 20)
    print(f"total: {(pos - start) / (2 * CHANNELS * RATE):.1f} s, peak {db(peak_all):.1f} dBFS, "
          f"{loud} of {n} windows above -60 dBFS")


if __name__ == "__main__":
    main()
