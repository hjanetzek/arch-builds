#!/usr/bin/env python3
"""The factory snapshot test's runtime checks (tools/test-snapshots.sh): around the snapshots.

  runtime.py ports                         JSON: zynthian's main output and what feeds it, the
                                           mixer's outputs and where they go (a JACK client;
                                           JACK-Client from zynthian-ui's bundled packages)
  runtime.py report PORTS.json [--markdown FILE]
                                           the checks' table from PORTS.json and the RT_*
                                           environment test-snapshots.sh sets; exit status 1 if
                                           a check failed

The checks: zynthian started (RT_READY_S) and logged no traceback in the RT_IDLE seconds after
(RT_IDLE_TB); it was still running when the snapshots were done (RT_ALIVE, RT_UP_S); its audio
autoconnect (the main output, system:playback or ZYNTHIAN_AUDIO_MAIN_OUTPUT, fed by zynthian's
mixer); a clean shutdown on TERM to its launcher (gone within RT_STOP_LIMIT s, RT_STOP_S; not
killed by the launcher's timeout, RT_KILLED, nor processes left in its group for the launcher to
stop, RT_GROUP_LEFT; no traceback meanwhile, RT_SHUTDOWN_TB; no process of zynthian's left,
RT_LEFTOVER), and its exit status (the launcher's "zynthian exit status", RT_EXIT: not by a
signal). Information: the log's traceback count (RT_TB_TOTAL; per snapshot in the snapshot
table's log column), the xruns (RT_XRUNS: zynthian's count, RT_JACKD_XRUNS: the clients jackd found
not finished in a cycle) and the native crashes (RT_CORES: the core dumps, each with a backtrace in
crash-*.txt; RT_CORE_PATTERN: where the kernel writes them, a pipe means none are caught).
"""
import json
import os
import sys

OWN = ("zyntest_",)


def ports():
    sys.path.insert(0, "/usr/share/zynthian/python")
    import jack
    c = jack.Client("zyntest_runtime", no_start_server=True)
    outs = [n for n in os.environ.get("ZYNTHIAN_AUDIO_MAIN_OUTPUT", "").split("|") if n]
    if not outs:
        outs = [p.name for p in c.get_ports("system:playback", is_input=True, is_audio=True)][:2]
    feeds = {}
    for o in outs:
        try:
            feeds[o] = [p.name for p in c.get_all_connections(o) if not p.name.startswith(OWN)]
        except jack.JackError as e:
            feeds[o] = [f"error: {e}"]
    mixer = {p.name: [q.name for q in c.get_all_connections(p)]
             for p in c.get_ports("^zynmixer", is_output=True, is_audio=True)}
    c.close()
    print(json.dumps({"main_output": outs, "feeds": feeds, "mixer_outputs": mixer}))


def report(path, md):
    env = os.environ.get
    try:
        with open(path) as f:
            p = json.load(f)
    except (OSError, ValueError) as e:
        p = {"error": str(e)}
    rows = []   # (check, ok: True/False/None for information, detail)

    def row(check, ok, detail):
        rows.append((check, ok, detail))

    ready = env("RT_READY_S", "")
    row("starts", bool(ready), f"ready after {ready} s" if ready else "not ready")
    idle_tb = int(env("RT_IDLE_TB", "0") or 0)
    row(f"no traceback in the {env('RT_IDLE', '?')} s after the start", idle_tb == 0,
        f"{idle_tb} tracebacks" if idle_tb else "none")
    alive = env("RT_ALIVE") == "yes"
    row("still running after the snapshots", alive, f"up {env('RT_UP_S', '?')} s")
    if "error" in p:
        row("autoconnect: main output fed by zynthian", False, f"no port list: {p['error']}")
    else:
        feeds = p.get("feeds", {})
        fed = bool(feeds) and all(any(s.startswith("zynmixer") for s in v) for v in feeds.values())
        detail = "; ".join(f"{o} ← {', '.join(v) or 'nothing'}" for o, v in feeds.items()) or "no main output ports"
        row("autoconnect: main output fed by zynthian's mixer", fed, detail)
        # where the mixer's audio leaves it (not its internal chan -> bus connections)
        mix = {o: [d for d in v if not d.startswith("zynmixer")]
               for o, v in sorted(p.get("mixer_outputs", {}).items())}
        mix = {o: v for o, v in mix.items() if v}
        row("mixer outputs leaving the mixer", None,
            "; ".join(f"{o} → {', '.join(v)}" for o, v in mix.items()) or "none")
    stop_s, limit = env("RT_STOP_S", ""), env("RT_STOP_LIMIT", "?")
    gone = env("RT_GONE") == "yes"
    killed = env("RT_KILLED") == "yes"
    group = env("RT_GROUP_LEFT") == "yes"
    row("clean shutdown on TERM", gone and not killed and not group,
        (f"gone after {stop_s} s" if gone else f"still running after {limit} s")
        + (", killed by the launcher's stop timeout" if killed else "")
        + (", the launcher stopped what zynthian left behind" if group else ""))
    # the launcher's "zynthian exit status: N": 0/101 exit, 100/102 restart; above 128 a signal
    # (139: a segfault, e.g. in a native library's teardown after zynthian's own exit)
    code = env("RT_EXIT", "").rpartition(" ")[2]
    if code.isdigit():
        n = int(code)
        row("exit status", n < 128,
            f"{n}" + (f" (signal {n - 128}{': segfault' if n == 139 else ''})" if n >= 128 else ""))
    else:
        row("exit status", None, "not logged")
    sd_tb = int(env("RT_SHUTDOWN_TB", "0") or 0)
    row("no traceback during the shutdown", sd_tb == 0, f"{sd_tb} tracebacks" if sd_tb else "none")
    left = env("RT_LEFTOVER", "").strip()
    row("no process left after the shutdown", not left, left.replace("\n", "; ") or "none")
    row("tracebacks in zynthian's log", None, env("RT_TB_TOTAL", "?"))
    xruns = env("RT_XRUNS", "") or "0"
    jx = env("RT_JACKD_XRUNS", "")
    row("xruns", None, xruns + (f" (jackd: {jx} clients not finished in a cycle)" if jx else ""))
    cores = env("RT_CORES", "").strip()
    pattern = env("RT_CORE_PATTERN", "?")
    if cores:
        row("native crashes", None, cores.replace("\n", "; ") + " (backtraces: crash-*.txt)")
    else:
        row("native crashes", None, "none" + (f" (not caught: core_pattern {pattern})"
                                              if not pattern.startswith("/tmp/cores/") else ""))

    failed = [r for r in rows if r[1] is False]
    mark = {True: "OK", False: "FAILED", None: "info"}
    print("runtime checks:")
    for check, ok, detail in rows:
        print(f"  {check}: {mark[ok]} ({detail})")
    if md:
        with open(md, "a") as f:
            f.write("\n| runtime check | result | detail |\n|---|---|---|\n")
            for check, ok, detail in rows:
                f.write(f"| {check} | {mark[ok]} | {detail.replace('|', '/')} |\n")
            f.write(f"\nruntime checks: {len(failed)} failed\n" if failed else "\nruntime checks: all OK\n")
    return 1 if failed else 0


if __name__ == "__main__":
    if sys.argv[1:2] == ["ports"]:
        ports()
    elif sys.argv[1:2] == ["report"] and len(sys.argv) >= 3:
        md = sys.argv[sys.argv.index("--markdown") + 1] if "--markdown" in sys.argv else None
        sys.exit(report(sys.argv[2], md))
    else:
        sys.exit(__doc__)
