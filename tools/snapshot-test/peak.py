#!/usr/bin/env python3
"""The factory snapshot test's level meter: a JACK client on zynthian's main output.

  peak.py            a long-lived meter: commands on stdin, one answer line each on stdout
  peak.py SECONDS    once: connect, measure SECONDS, print "PEAK DBFS SOURCES"

Registers two input ports and connects whatever feeds zynthian's main output to them as well
(ZYNTHIAN_AUDIO_MAIN_OUTPUT, inherited from zynthian; else system:playback_1 and _2; else, as with
PipeWire's JACK without "system" ports, the first two physical audio outputs, as zynthian's
autoconnect does). Uses the JACK-Client module (zynthian-ui bundles it in
/usr/share/zynthian/python) and numpy.

Commands (test_snapshots.py sends them; each answer starts with the command's name or "error"):
  connect      connect to what feeds the main output now (and disconnect what doesn't any more);
               answers "ready SOURCES SECONDS" once the connections are listed and the process
               callback has run a few cycles after them (with pipewire-jack a connection carries
               audio only a few cycles after connect() returned)
  reset        forget the peak (answers after the next process cycle)
  peak         "peak LINEAR DBFS": the highest absolute sample value since the last reset
  sources      "sources N OUTPUTS": how many ports feed the main output (OUTPUTS: its ports,
               separated by "|"), without connecting
  ports JSON   "ports JSON": {port: [connected ports]} for the ports whose names match one of the
               regular expressions in the JSON list (the test dumps a silent chain's connections)
  quit
The first line is "hello SECONDS" (the client's start time) once the client is active.

PEAK_TEST_FAULTS (comma-separated, for testing the test's waits and retries): delay=S (sleep S s
before the client starts and before each connect: a slow meter), hang=N (the N-th peak command
never answers), silent=N[+M...] (the N-th, M-th... peak commands answer 0).
"""
import json
import math
import os
import sys
import threading
import time

t_start = time.monotonic()
faults = dict(f.strip().split("=", 1) for f in os.environ.get("PEAK_TEST_FAULTS", "").split(",")
              if "=" in f)
delay = float(faults.get("delay", 0))
hang_at = int(faults.get("hang", 0))
silent_at = {int(n) for n in faults.get("silent", "").split("+") if n}
if delay:
    time.sleep(delay)

import jack
import numpy

CYCLES = 3        # process cycles after the connections before "ready"

client = jack.Client("zyntest_peak", no_start_server=True)
ports = [client.inports.register(f"in_{i}") for i in (1, 2)]
peak = [0.0]
cycles = [0]
cycle_cv = threading.Condition()


@client.set_process_callback
def process(frames):
    for p in ports:
        m = float(numpy.max(numpy.abs(p.get_array())))
        if m > peak[0]:
            peak[0] = m
    with cycle_cv:
        cycles[0] += 1
        cycle_cv.notify_all()


def wait_cycles(n, timeout=5.0):
    """True once n more process cycles ran"""
    with cycle_cv:
        target = cycles[0] + n
        return cycle_cv.wait_for(lambda: cycles[0] >= target, timeout)


def main_outputs():
    outputs = [n for n in os.environ.get("ZYNTHIAN_AUDIO_MAIN_OUTPUT", "").split("|") if n]
    if not outputs:
        outputs = [p.name for p in client.get_ports("system:playback", is_input=True, is_audio=True)]
    if not outputs:
        outputs = [p.name for p in client.get_ports(is_input=True, is_audio=True, is_physical=True)
                   if not p.name.startswith(client.name + ":")]
    return outputs[:2]


def connected(port):
    return {p.name for p in port.connections}


def connect():
    if delay:
        time.sleep(delay)
    t0 = time.monotonic()
    wanted = [set() for _ in ports]
    for i, dst in enumerate(main_outputs()):
        try:
            wanted[i] = {p.name for p in client.get_all_connections(dst)} - {ports[i].name}
        except jack.JackError as e:
            print(f"peak.py: {dst}: {e}", file=sys.stderr)
    for port, want in zip(ports, wanted):
        for src in connected(port) - want:
            client.disconnect(src, port)
        for src in want - connected(port):
            try:
                client.connect(src, port)
            except jack.JackError as e:
                print(f"peak.py: {src} -> {port.name}: {e}", file=sys.stderr)
    # the connections listed, then a few cycles with them
    deadline = time.monotonic() + 3
    while not all(want <= connected(port) for port, want in zip(ports, wanted)):
        if time.monotonic() > deadline:
            print("peak.py: connections not listed after 3 s", file=sys.stderr)
            break
        time.sleep(0.005)
    if not wait_cycles(CYCLES):
        return "error no process cycles"
    sources = sum(len(connected(p)) for p in ports)
    return f"ready {sources} {time.monotonic() - t0:.3f}"


def ports_dump(patterns):
    found = {}
    for pat in patterns:
        for p in client.get_ports(pat):
            try:
                found[p.name] = [c.name for c in client.get_all_connections(p)]
            except jack.JackError as e:
                found[p.name] = [f"error: {e}"]
    return found


def reply(line):
    print(line, flush=True)


def db(v):
    return 20 * math.log10(v) if v > 0 else -math.inf


with client:
    if len(sys.argv) > 1:
        connect()
        peak[0] = 0.0
        time.sleep(float(sys.argv[1]))
        print(f"{peak[0]:.6f} {db(peak[0]):.1f} {sum(len(connected(p)) for p in ports)}")
        sys.exit(0)
    reply(f"hello {time.monotonic() - t_start:.3f}")
    npeak = 0
    for line in sys.stdin:
        cmd, _, arg = line.strip().partition(" ")
        try:
            if cmd == "connect":
                reply(connect())
            elif cmd == "reset":
                peak[0] = 0.0
                wait_cycles(1, 2.0)   # a cycle that began before the reset may still write
                peak[0] = 0.0
                reply("reset")
            elif cmd == "peak":
                npeak += 1
                if npeak == hang_at:
                    time.sleep(1e6)
                v = 0.0 if npeak in silent_at else peak[0]
                reply(f"peak {v:.6f} {db(v):.1f}")
            elif cmd == "sources":
                outs = main_outputs()
                n = sum(len([p for p in client.get_all_connections(d)
                             if not p.name.startswith(client.name + ":")]) for d in outs)
                reply(f"sources {n} {'|'.join(outs)}")
            elif cmd == "ports":
                reply("ports " + json.dumps(ports_dump(json.loads(arg))))
            elif cmd == "quit":
                break
            elif cmd:
                reply(f"error unknown command {cmd}")
        except Exception as e:
            reply(f"error {type(e).__name__}: {e}".replace("\n", " "))
