# Run inside a running zynthian (injected by tools/test-snapshots.sh with sys.remote_exec, as
# zynthian-ui's tools/zyninject.sh does): load each factory snapshot, check its processors as
# zynthian-ui's tools/test_factory_snapshots.py does (every processor of the file there, its engine
# running, its preset loaded; the causes classified), then play notes on each chain that takes MIDI
# and measure the peak on zynthian's main output (peak.py, a JACK client). Writes one JSON object
# per snapshot to OUTPUT (JSON lines), then a final {"done": true}.
#
# The parameters (NAME = value lines) are replaced by tools/test-snapshots.sh.

OUTPUT = "/tmp/snapshot-test.jsonl"
PEAK = "/tmp/snapshot-test/peak.py"
LOG = "/tmp/zynthian.log"    # zynthian's output, for tracebacks and errors per snapshot
DIR = ""                     # directory of .zss files; "" = the factory snapshots
ONLY = ""                    # a substring of snapshot names: test only those
SETTLE = 4                   # seconds after a load (engines finishing their start)
NOTE_SECONDS = 1.2           # how long the notes are held
SILENT_DB = -70.0            # below this peak a chain counts as silent
SCREENSHOTS = ""             # an X display (":99"): a screenshot after each snapshot to /tmp/screenshots

import copy
import glob
import json
import os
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


def _peak(seconds):
    return subprocess.Popen([sys.executable, PEAK, str(seconds)], stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True)


def _chain_audio(cm, chain):
    """Peak (dBFS) on the main output while notes play on the chain's MIDI channel"""
    chan = chain.midi_chan
    cm.set_active_chain_by_id(chain.chain_id)
    time.sleep(0.2)
    p = _peak(NOTE_SECONDS + 1.3)
    time.sleep(0.5)   # the meter connected
    notes = (48, 60, 64, 67)
    for n in notes:
        lib_zyncore.ui_send_note_on(chan, n, 110)
    time.sleep(NOTE_SECONDS)
    for n in notes:
        lib_zyncore.ui_send_note_off(chan, n, 0)
    out, err = p.communicate(timeout=20)
    try:
        lin, db, sources = out.split()
        return float(db), int(sources)
    except ValueError:
        return None, err.strip()[-200:]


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
            time.sleep(SETTLE)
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
                try:
                    db, info = _chain_audio(cm, chain)
                except Exception as e:
                    db, info = None, f"{e}"
                res["chains"].append({"chain": chain_id, "midi_chan": chain.midi_chan,
                                      "engines": engines, "peak_db": db, "info": info,
                                      "silent": db is None or db < SILENT_DB})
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
        _write({"done": True})


threading.Thread(target=_zyn_test, name="snapshot test", daemon=True).start()
