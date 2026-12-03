#!/usr/bin/env python3
"""Summarise the factory snapshot test's results (test_snapshots.py's JSON lines).

  report.py RESULTS.jsonl [--markdown FILE]

Per snapshot: OK (every processor there with its engine running and preset loaded, every chain
that takes MIDI audible), or what's wrong: missing engines/plugins, missing presets (content
packs), silent chains, errors in zynthian's log. Exit status 1 if a snapshot isn't OK or the test
didn't finish.
"""
import json
import sys


def main():
    path = sys.argv[1]
    md = sys.argv[sys.argv.index("--markdown") + 1] if "--markdown" in sys.argv else None
    results, done, errors, start = [], False, [], None
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            r = json.loads(line)
            if "snapshot" in r:
                results.append(r)
            elif r.get("done"):
                done = True
            elif "error" in r:
                errors.append(r["error"])
            elif "start" in r:
                start = r["start"]
    rows, ok = [], 0
    for r in results:
        missing = [w for c, w in r["problems"] if c in ("plugin not installed", "engine not installed",
                                                       "unknown engine")]
        presets = [w for c, w in r["problems"] if c.startswith("preset:")]
        other = [f"{c}: {w}" for c, w in r["problems"]
                 if c not in ("plugin not installed", "engine not installed", "unknown engine")
                 and not c.startswith("preset:")]
        silent = [f"{c['chain']} ({'/'.join(c['engines'])})" for c in r["chains"] if c["silent"]]
        audible = [c for c in r["chains"] if not c["silent"]]
        tracebacks = [l for l in r.get("log", []) if l.startswith("traceback")]
        status = "OK" if not (missing or presets or other or silent) else "PROBLEMS"
        ok += status == "OK"
        rows.append((r["snapshot"], status, len(audible), len(r["chains"]), missing, presets, other,
                     silent, tracebacks, r.get("load_seconds")))
    out = []
    out.append(f"start: {start}")
    for name, status, na, nc, missing, presets, other, silent, tb, secs in rows:
        out.append(f"{name}: {status} (audible chains {na}/{nc}, load {secs} s)")
        for label, items in (("missing", missing), ("preset", presets), ("other", other),
                             ("silent chains", silent), ("log", tb)):
            if items:
                out.append(f"    {label}: " + "; ".join(sorted(set(items))))
    out.append(f"{ok} of {len(rows)} snapshots OK" + ("" if done else " (the test didn't finish)"))
    out += [f"test error: {e}" for e in errors]
    print("\n".join(out))
    if md:
        with open(md, "a") as f:
            f.write("| snapshot | result | audible chains | missing | presets | silent chains |\n")
            f.write("|---|---|---|---|---|---|\n")
            for name, status, na, nc, missing, presets, other, silent, tb, secs in rows:
                cell = lambda xs: "<br>".join(sorted(set(xs))) if xs else ""
                f.write(f"| {name} | {status} | {na}/{nc} | {cell(missing + other)} | {cell(presets)} | "
                        f"{cell(silent)} |\n")
            f.write(f"\n{ok} of {len(rows)} snapshots OK" + ("" if done else " (unfinished)") + "\n")
    sys.exit(0 if done and ok == len(rows) and rows and not errors else 1)


if __name__ == "__main__":
    main()
