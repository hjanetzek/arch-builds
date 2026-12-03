#!/usr/bin/env python3
"""Peak level on JACK's system playback ports for a few seconds (the factory snapshot test).

  peak.py SECONDS

Registers two input ports, connects whatever feeds system:playback_1 and _2 (zynthian's main
mixbus) to them as well (without "system" ports, as with PipeWire's JACK: the first two physical
audio outputs, as zynthian's autoconnect does), and prints the highest absolute sample value seen
(0..1, and dBFS).
Uses the JACK-Client module (zynthian-ui bundles it in /usr/share/zynthian/python) and numpy.
"""
import math
import os
import sys
import time

import jack
import numpy

seconds = float(sys.argv[1]) if len(sys.argv) > 1 else 2.0
client = jack.Client("zyntest_peak", no_start_server=True)
ports = [client.inports.register(f"in_{i}") for i in (1, 2)]
peak = [0.0]


@client.set_process_callback
def process(frames):
    for p in ports:
        m = float(numpy.max(numpy.abs(p.get_array())))
        if m > peak[0]:
            peak[0] = m


with client:
    sources = 0
    # zynthian's main output setting (ZYNTHIAN_AUDIO_MAIN_OUTPUT, inherited from zynthian), else as
    # its autoconnect: system:playback_N, else the first two physical outputs
    outputs = [n for n in os.environ.get("ZYNTHIAN_AUDIO_MAIN_OUTPUT", "").split("|") if n]
    if not outputs:
        outputs = [p.name for p in client.get_ports("system:playback", is_input=True, is_audio=True)]
    if not outputs:
        outputs = [p.name for p in client.get_ports(is_input=True, is_audio=True, is_physical=True)
                   if not p.name.startswith("zyntest_peak:")]
    for port, dst in zip(ports, outputs[:2]):
        try:
            for src in client.get_all_connections(dst):
                client.connect(src, port)
                sources += 1
        except jack.JackError as e:
            print(f"peak.py: {dst}: {e}", file=sys.stderr)
    time.sleep(seconds)
db = 20 * math.log10(peak[0]) if peak[0] > 0 else -math.inf
print(f"{peak[0]:.6f} {db:.1f} {sources}")
