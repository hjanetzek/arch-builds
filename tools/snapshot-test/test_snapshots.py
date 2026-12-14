# Run inside a running zynthian (injected by tools/test-snapshots.sh with sys.remote_exec, as
# zynthian-ui's tools/zyninject.sh does): load each factory snapshot, check its processors as
# zynthian-ui's tools/test_factory_snapshots.py does (every processor of the file there, its engine
# running, its preset loaded; the causes classified), then play notes on each chain that takes MIDI
# and measure the peak on zynthian's main output (peak.py: one long-lived JACK client, connected to
# what feeds the main output before each chain's notes, which are sent once it says it's ready; a
# silent chain is measured again after RETRY_SECONDS: audible then = a warning, still silent = its
# processors' JACK connections in the results; a meter that doesn't answer is replaced and the
# measurement repeated: only a second failure counts as silent). Writes one JSON object per
# snapshot to OUTPUT (JSON lines), then a final {"done": true}. After a load the test waits until
# zynthian settled (_settle) and records how long; per chain whether the mixer strip's inputs a/b
# are fed from the processor's left/right outputs in that order (a warning if not).
#
# The parameters (NAME = value lines) are replaced by tools/test-snapshots.sh.

OUTPUT = "/tmp/snapshot-test.jsonl"
PEAK = "/tmp/snapshot-test/peak.py"
LOG = "/tmp/zynthian.log"    # zynthian's output, for tracebacks and errors per snapshot
DIR = ""                     # directory of .zss files; "" = the factory snapshots
ONLY = ""                    # a substring of snapshot names: test only those
SETTLE = 4                   # seconds after a load (engines finishing their start), at least
SETTLE_TIMEOUT = 10.0        # seconds for the load to settle (nothing busy, the processors' ports
                             # listed and routed, the main output fed): else a problem
NOTE_SECONDS = 1.2           # how long the notes are held
TAIL_SECONDS = 0.8           # measured after the notes' release
RETRY_SECONDS = 2.0          # before a silent chain is measured again
METER_TIMEOUT = 10.0         # seconds for the meter's start and each answer
METER_FAULTS = ""            # PEAK_TEST_FAULTS for peak.py (testing the waits and retries; a
                             # replacement meter gets only the delay)
SILENT_DB = -70.0            # below this peak a chain counts as silent
SCREENSHOTS = ""             # an X display (":99"): a screenshot after each snapshot to /tmp/screenshots

import copy
import glob
import json
import os
import queue
import re
import subprocess
import sys
import threading
import time
import traceback

from zyngui import zynthian_gui_config
from zynconf import zynthian_paths
from zyngine.zynthian_legacy_snapshot import zynthian_legacy_snapshot
from zyncoder.zyncore import lib_zyncore

INTERNAL = ("MI", "MR", "AI", "MX")


def _expected(sm, fpath):
    """{proc_id: (eng_code, preset file or name or None)}, as zynthian converts the snapshot"""
    with open(fpath) as f:
        snap = zynthian_paths.remap_os_paths(json.load(f))
    state = zynthian_legacy_snapshot(sm).convert_state(copy.deepcopy(snap))
    if state is None:
        raise ValueError("newer schema than this zynthian")
    procs = {}
    zs3 = state.get("zs3", {}).get("zs3-0", {}).get("processors", {})
    for chain in state.get("chains", {}).values():
        for slot in chain.get("slots", []):
            for proc_id, eng_code in slot.items():
                pinfo = zs3.get(str(proc_id), {}).get("preset_info")
                procs[int(proc_id)] = (eng_code, pinfo[0] if pinfo else None)
    return procs


def _missing_cause(cm, eng_code):
    info = cm.engine_info.get(eng_code)
    if info is None:
        return "plugin not installed" if eng_code.startswith("JV/") else "unknown engine"
    if info.get("ENGINE") is None:
        return "engine not installed"
    return "not loaded"


def _preset_cause(preset):
    p = str(preset)
    if p.startswith(zynthian_paths.my_data_dir) or "/zynthian-my-data/" in p:
        return "user file"
    if p.startswith("/") and not os.path.exists(p.split("#")[0]):
        return "file missing"
    return "not loaded"


def _log_size():
    try:
        return os.path.getsize(LOG)
    except OSError:
        return 0


def _log_problems(start):
    """Tracebacks and ERROR lines zynthian logged since byte offset start"""
    try:
        with open(LOG, errors="replace") as f:
            f.seek(start)
            lines = f.read().splitlines()
    except OSError:
        return []
    found = []
    for i, line in enumerate(lines):
        if line.startswith("Traceback"):
            tail = [l for l in lines[i + 1:i + 40] if l and not l.startswith(" ")]
            found.append("traceback: " + (tail[0] if tail else "?"))
        elif "ERROR" in line:
            found.append(line.strip()[:200])
    return found


class MeterError(Exception):
    pass


class Meter:
    """peak.py as a long-lived JACK client: one command line in, one answer line out"""
    started = 0

    def __init__(self):
        env = dict(os.environ)
        Meter.started += 1
        faults = [f for f in METER_FAULTS.split(",") if Meter.started == 1 or f.startswith("delay=")]
        if faults:
            env["PEAK_TEST_FAULTS"] = ",".join(faults)
        t0 = time.monotonic()
        self.stderr = open("/tmp/snapshot-test-meter.log", "a")
        self.p = subprocess.Popen([sys.executable, PEAK], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=self.stderr, text=True, bufsize=1,
                                  env=env)
        self.lines = queue.Queue()
        threading.Thread(target=self._read, name="snapshot test meter", daemon=True).start()
        try:
            self._answer("hello")
        except MeterError:
            self.close()
            raise
        self.start_s = round(time.monotonic() - t0, 3)

    def _read(self):
        for line in self.p.stdout:
            self.lines.put(line.strip())
        self.lines.put(None)

    def _answer(self, what):
        try:
            line = self.lines.get(timeout=METER_TIMEOUT)
        except queue.Empty:
            raise MeterError(f"meter: no answer to {what} in {METER_TIMEOUT:.0f} s")
        if line is None:
            raise MeterError(f"meter exited ({self.p.poll()}) at {what}")
        if not line.startswith(what):
            raise MeterError(f"meter: {line[:200]} (at {what})")
        return line[len(what):].strip()

    def cmd(self, line):
        try:
            self.p.stdin.write(line + "\n")
            self.p.stdin.flush()
        except (OSError, ValueError) as e:
            raise MeterError(f"meter: {e} (at {line.split()[0]})")
        return self._answer(line.split()[0] if line.split()[0] != "connect" else "ready")

    def close(self):
        try:
            self.p.stdin.write("quit\n")
            self.p.stdin.close()
            self.p.wait(timeout=3)
        except Exception:
            self.p.kill()
            try:
                self.p.wait(timeout=3)
            except Exception:
                pass
        self.stderr.close()


_meter = [None]


def _measure(chan, record):
    """One measurement with the meter (started if needed): peak dBFS and sources"""
    if _meter[0] is None:
        _meter[0] = Meter()
        record["start_s"] = _meter[0].start_s
    m = _meter[0]
    t0 = time.monotonic()
    sources, _ = m.cmd("connect").split()
    record["ready_s"] = round(time.monotonic() - t0, 3)
    m.cmd("reset")
    notes = (48, 60, 64, 67)
    try:
        for n in notes:
            lib_zyncore.ui_send_note_on(chan, n, 110)
        time.sleep(NOTE_SECONDS)
    finally:
        for n in notes:
            lib_zyncore.ui_send_note_off(chan, n, 0)
    time.sleep(TAIL_SECONDS)
    lin, db = m.cmd("peak").split()
    return float(db), int(sources)


def _measure_retrying(chan, record):
    """_measure; a meter that fails is replaced and the measurement repeated once"""
    for attempt in (1, 2):
        try:
            return _measure(chan, record)
        except MeterError as e:
            record.setdefault("errors", []).append(str(e))
            if _meter[0] is not None:
                _meter[0].close()
                _meter[0] = None
            if attempt == 2:
                return None, str(e)
            record["restarts"] = record.get("restarts", 0) + 1
            lib_zyncore.ui_send_all_notes_off()


def _meter_cmd(line):
    """A meter command, the meter started (or replaced once) as needed; MeterError if both fail"""
    for attempt in (1, 2):
        try:
            if _meter[0] is None:
                _meter[0] = Meter()
            return _meter[0].cmd(line)
        except MeterError:
            if _meter[0] is not None:
                _meter[0].close()
                _meter[0] = None
            if attempt == 2:
                raise


def _jacknames(procs):
    names = []
    for proc in procs:
        try:
            names.append(proc.get_jackname())
        except Exception:
            pass
    return [n for n in dict.fromkeys(names) if n]


def _settle(sm, cm):
    """Wait (up to SETTLE_TIMEOUT) until the load settled: nothing busy, every processor's ports
    listed (zynautoconnect.wait_for_ports) and routed (no deferred autoconnect pending), something
    feeding the main output. wait_for_ports and the port registration callback that sets
    deferred_audio_connect exist only in zynthian-ui with commit 3356b1702 (testing): without them
    only busy and the main output. Returns {seconds, settled, first: {condition: seconds}, ...}"""
    try:
        from zynautoconnect import zynthian_autoconnect as zac
    except ImportError:
        import zynautoconnect as zac
    ports_check = hasattr(zac, "wait_for_ports")
    t0 = time.monotonic()
    first, info, missing0 = {}, {}, None
    while True:
        el = time.monotonic() - t0
        conds = {"idle": not sm.is_busy()}
        if ports_check:
            missing = zac.wait_for_ports(_jacknames(list(cm.processors.values())), 0)
            if missing0 is None:
                missing0 = missing
            # processors without ports because their engine's process ended (a plugin that
            # crashed at its start: 014's Neural Amp Modeler without a model): nothing to wait for
            ended = []
            for name in missing:
                procs = [p for p in list(cm.processors.values()) if name in _jacknames([p])]
                if procs and all(_engine_ended(p) for p in procs):
                    ended.append(name)
            info["missing_ports"], info["engine_ended"] = missing, ended
            conds["ports"] = not set(missing) - set(ended)
            conds["routed"] = not getattr(zac, "deferred_audio_connect", False)
        try:
            n, outs = (_meter_cmd("sources").split() + [""])[:2]
            info["sources"], info["main_output"] = int(n), outs
            conds["sources"] = int(n) >= 1
        except MeterError as e:
            info["sources"] = str(e)
            conds["sources"] = False
        for k, v in conds.items():
            if v and k not in first:
                first[k] = round(el, 2)
        if all(conds.values()) or el >= SETTLE_TIMEOUT:
            break
        time.sleep(0.2)
    res = {"seconds": round(el, 2), "settled": all(conds.values()), "first": first,
           "checks": sorted(conds)}
    if missing0:
        res["missing_ports_at_first"] = missing0
    if not res["settled"]:
        res["waiting_for"] = sorted(k for k, v in conds.items() if not v)
        res.update(info)
    if info.get("engine_ended"):
        res["engine_ended"] = info["engine_ended"]
    return res


def _engine_ended(proc):
    p = getattr(getattr(proc, "engine", None), "proc", "n/a")
    if p == "n/a":
        return False
    if p is None:
        return True
    try:
        if hasattr(p, "poll"):
            return p.poll() is not None
        if hasattr(p, "isalive"):
            return not p.isalive()
    except Exception:
        pass
    return False


def _all_connections(cm):
    pats = ["^zyntest_peak[^:]*:", "^system:playback_", "^zynmixer[^:]*:"]
    pats += ["^" + re.escape(n) + "$" for n in os.environ.get("ZYNTHIAN_AUDIO_MAIN_OUTPUT", "").split("|") if n]
    pats += _jacknames(list(cm.processors.values()))
    try:
        return json.loads(_meter_cmd("ports " + json.dumps(pats)))
    except Exception as e:
        return {"error": str(e)}


def _side(port):
    """0 left, 1 right, else a number to order by (out_1 < out_2), None if nothing says"""
    name = port.split(":", 1)[-1]
    if re.search(r"(?i)left|(^|[^a-z])f?l([^a-z]|$)", name) or re.search(r"[a-z0-9]L$", name):
        return 0
    if re.search(r"(?i)right|(^|[^a-z])f?r([^a-z]|$)", name) or re.search(r"[a-z0-9]R$", name):
        return 1
    m = re.search(r"(\d+)\D*$", name)
    return int(m.group(1)) if m else None


def _lr(chain):
    """Whether the mixer strip the chain's processors feed gets their left/right outputs on its
    inputs a/b in that order: {result: ok|swapped|mono|unconnected|unknown, strip, a, b}"""
    # a jackname is a port name pattern (fluidsynth:(l|r)_00, zynaddsubfx:part0/...), as
    # zynautoconnect matches it
    pats = _jacknames(chain.get_processors())
    if not pats:
        return {"result": "unknown", "why": "no JACK ports"}
    conns = json.loads(_meter_cmd("ports " + json.dumps(pats)))
    sides = {}   # strip input (zynmixer...:input_NN) -> {"a": [ports], "b": [ports]}
    for port, dsts in conns.items():
        if port.startswith("zynmixer"):
            continue
        for d in dsts:
            m = re.match(r"(zynmixer[^:]*:input_\d+)([ab])$", d)
            if m:
                sides.setdefault(m.group(1), {"a": [], "b": []})[m.group(2)].append(port)
    if not sides:
        return {"result": "unconnected"}
    strip = sorted(sides)[0]
    a, b = sides[strip]["a"], sides[strip]["b"]
    res = {"strip": strip, "a": a, "b": b}
    if len(sides) > 1:
        res["other_strips"] = sorted(sides)[1:]
    if not a or not b:
        res["result"] = "unconnected"
    elif set(a) & set(b):
        res["result"] = "mono"
    elif len(a) == 1 and len(b) == 1 and a[0].split(":")[0] == b[0].split(":")[0]:
        sa, sb = _side(a[0]), _side(b[0])
        res["result"] = "unknown" if sa is None or sb is None or sa == sb else \
            "ok" if sa < sb else "swapped"
    else:
        res["result"] = "unknown"
    return res


def _connections(chain):
    """The JACK connections of the chain's processors and of the main output's meter"""
    pats = ["^zyntest_peak[^:]*:", "^system:playback_"]
    pats += ["^" + re.escape(n) + "$" for n in os.environ.get("ZYNTHIAN_AUDIO_MAIN_OUTPUT", "").split("|") if n]
    for proc in chain.get_processors():
        try:
            name = proc.get_jackname()
        except Exception:
            name = None
        if name:
            pats.append(name)
    try:
        return json.loads(_meter[0].cmd("ports " + json.dumps(pats)))
    except Exception as e:
        return {"error": str(e)}


def _chain_audio(cm, chain):
    """{peak_db, info, silent, meter, ...}: the peak (dBFS) on the main output while notes play on
    the chain's MIDI channel; info: the meter's sources or an error"""
    cm.set_active_chain_by_id(chain.chain_id)
    time.sleep(0.2)
    meter = {}
    db, info = _measure_retrying(chain.midi_chan, meter)
    res = {"peak_db": db, "info": info, "silent": db is None or db < SILENT_DB, "meter": meter}
    warnings = []
    if meter.get("restarts") and db is not None:
        warnings.append("meter failed, measured with a new one")
    if res["silent"]:
        time.sleep(RETRY_SECONDS)
        retry = {}
        db2, info2 = _measure_retrying(chain.midi_chan, retry)
        res["first_peak_db"], res["first_info"] = db, info
        res["peak_db"], res["info"], res["retry"] = db2, info2, retry
        res["silent"] = db2 is None or db2 < SILENT_DB
        if retry.get("restarts") and db2 is not None:
            warnings.append("meter failed, measured with a new one")
        if not res["silent"]:
            warnings.append("silent, audible on retry")
        elif _meter[0] is not None:
            res["connections"] = _connections(chain)
            # the processors' jacknames (port patterns) and whether their engine still runs
            res["processors"] = [{"eng_code": p.eng_code, "jackname": (_jacknames([p]) or [None])[0],
                                  "engine_ended": _engine_ended(p)} for p in chain.get_processors()
                                 if p.eng_code not in INTERNAL]
    try:
        res["lr"] = _lr(chain)
    except Exception as e:
        res["lr"] = {"result": "unknown", "why": str(e)}
    if res["lr"]["result"] == "swapped":
        warnings.append("L/R swapped at the mixer strip")
    if warnings:
        res["warning"] = "; ".join(dict.fromkeys(warnings))
    return res


def _write(obj):
    with open(OUTPUT, "a") as f:
        f.write(json.dumps(obj) + "\n")


def _zyn_test():
    # the Tk UI sets zyngui once zynthian_gui() returned (the harness starts the test a bit before)
    deadline = time.monotonic() + 60
    while zynthian_gui_config.zyngui is None and time.monotonic() < deadline:
        time.sleep(0.5)
    ui = zynthian_gui_config.zyngui
    sm = ui.state_manager
    cm = sm.chain_manager
    try:
        # zynthian's start finished (the Qt UI's _started), nothing busy
        deadline = time.monotonic() + 300
        while time.monotonic() < deadline and (not getattr(ui, "_started", True) or sm.is_busy()):
            time.sleep(0.5)
        _write({"start": "ready" if time.monotonic() < deadline else "still busy after 300 s"})
        root = DIR or zynthian_paths.data_dir + "/snapshots"
        files = sorted(glob.glob(root + "/**/*.zss", recursive=True))
        files = [f for f in files if os.path.basename(f) != "last_state.zss" and (not ONLY or ONLY in f)]
        for fpath in files:
            name = os.path.relpath(fpath, root)
            res = {"snapshot": name, "problems": [], "chains": []}
            try:
                expected = _expected(sm, fpath)
            except Exception as e:
                res["problems"].append(["unreadable", str(e)])
                _write(res)
                continue
            logpos = _log_size()
            t0 = time.monotonic()
            try:
                state = sm.load_snapshot(fpath)
            except Exception:
                state = None
                res["problems"].append(["load_snapshot raised", traceback.format_exc()[-300:]])
            res["load_seconds"] = round(time.monotonic() - t0, 1)
            res["settle"] = _settle(sm, cm)
            st = res["settle"]
            if st.get("engine_ended"):
                # the engine's process ended (crashed; zynthian's log has why): a warning, as the
                # chains are measured anyway (a dead effect shows as a silent chain)
                res["warnings"] = [f"no JACK ports, engine process ended: {n}" for n in st["engine_ended"]]
            if not st["settled"]:
                st["connections"] = _all_connections(cm)
                res["problems"].append(["not settled", f"after {SETTLE_TIMEOUT:.0f} s, waiting for "
                                        + ", ".join(st["waiting_for"])
                                        + "".join(f" ({n})" for n in st.get("missing_ports", []))])
            time.sleep(max(0.0, SETTLE - res["settle"]["seconds"]))
            if state is None:
                res["problems"].append(["load_snapshot failed", ""])
            for proc_id, (eng_code, preset) in sorted(expected.items()):
                proc = cm.processors.get(proc_id)
                if proc is None:
                    res["problems"].append([_missing_cause(cm, eng_code), f"{proc_id} {eng_code}"])
                    continue
                if proc.eng_code != eng_code:
                    res["problems"].append(["other engine", f"{proc_id} {eng_code} -> {proc.eng_code}"])
                if proc.engine is None:
                    res["problems"].append(["no engine", f"{proc_id} {eng_code}"])
                elif getattr(proc.engine, "proc", "n/a") is None and eng_code not in INTERNAL:
                    res["problems"].append(["engine process not running", f"{proc_id} {eng_code}"])
                if preset and not proc.preset_info:
                    res["problems"].append([f"preset: {_preset_cause(preset)}",
                                            f"{proc_id} {eng_code} {os.path.basename(str(preset))}"])
            res["processors"] = len(expected)
            # notes on each chain that takes MIDI
            for chain_id, chain in sorted(cm.chains.items()):
                if chain_id == 0 or chain.midi_chan is None or chain.midi_chan > 15:
                    continue
                engines = [p.eng_code for p in chain.get_processors() if p.eng_code not in INTERNAL]
                if not engines:
                    continue
                c = {"chain": chain_id, "midi_chan": chain.midi_chan, "engines": engines}
                try:
                    c.update(_chain_audio(cm, chain))
                except Exception as e:
                    c.update({"peak_db": None, "info": f"{e}", "silent": True})
                res["chains"].append(c)
            lib_zyncore.ui_send_all_notes_off()
            if SCREENSHOTS:
                try:
                    from PIL import ImageGrab
                    os.makedirs("/tmp/screenshots", exist_ok=True)
                    ImageGrab.grab(xdisplay=SCREENSHOTS).save(
                        "/tmp/screenshots/" + os.path.splitext(os.path.basename(name))[0] + ".png")
                except Exception as e:
                    res["problems"].append(["screenshot failed", str(e)])
            res["log"] = _log_problems(logpos)
            _write(res)
    except BaseException:
        _write({"error": traceback.format_exc()})
    finally:
        if _meter[0] is not None:
            _meter[0].close()
        _write({"done": True})


threading.Thread(target=_zyn_test, name="snapshot test", daemon=True).start()
