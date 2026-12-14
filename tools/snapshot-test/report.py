#!/usr/bin/env python3
"""Summarise the factory snapshot test's results (test_snapshots.py's JSON lines).

  report.py RESULTS.jsonl [--markdown FILE]

Per snapshot: OK (every processor there with its engine running and preset loaded, every chain
that takes MIDI audible), or what's wrong: missing engines/plugins, missing presets (content
packs), silent chains, errors in zynthian's log. Exit status 1 if a snapshot isn't OK or the test
didn't finish. Warnings (a chain silent at first and audible when measured again, a meter that
failed and was replaced) are listed but don't make a snapshot fail.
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
    rows, ok, nwarn, ready, settle, lr = [], 0, 0, [], [], {}
    for r in results:
        if "settle" in r:
            settle.append((r["settle"]["seconds"], r["snapshot"]))
        for c in r["chains"]:
            if "lr" in c:
                lr[c["lr"]["result"]] = lr.get(c["lr"]["result"], 0) + 1
        warnings = list(r.get("warnings", []))
        warnings += [f"{c['chain']} ({'/'.join(c['engines'])}): {c['warning']}" for c in r["chains"]
                     if c.get("warning")]
        nwarn += len(warnings)
        for c in r["chains"]:
            for m in (c.get("meter"), c.get("retry")):
                if m and "ready_s" in m:
                    ready.append((m["ready_s"], f"{r['snapshot']} chain {c['chain']}"))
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
                     silent, tracebacks, r.get("load_seconds"), warnings))
    out = []
    out.append(f"start: {start}")
    for name, status, na, nc, missing, presets, other, silent, tb, secs, warn in rows:
        out.append(f"{name}: {status} (audible chains {na}/{nc}, load {secs} s)")
        for label, items in (("missing", missing), ("preset", presets), ("other", other),
                             ("silent chains", silent), ("warning", warn), ("log", tb)):
            if items:
                out.append(f"    {label}: " + "; ".join(sorted(set(items))))
    stats_from = len(out)
    if settle:
        worst = max(settle)
        out.append(f"settled after a load: max {worst[0]:.2f} s ({worst[1]}), "
                   f"median {sorted(settle)[len(settle) // 2][0]:.2f} s")
    if lr:
        out.append("L/R at the mixer strips: " + ", ".join(f"{k} {v}" for k, v in sorted(lr.items())))
    if ready:
        worst = max(ready)
        out.append(f"meter ready after connecting: max {worst[0]:.3f} s ({worst[1]}), "
                   f"median {sorted(ready)[len(ready) // 2][0]:.3f} s")
    stats = out[stats_from:]
    out.append(f"{ok} of {len(rows)} snapshots OK" + (f", {nwarn} warnings" if nwarn else "")
               + ("" if done else " (the test didn't finish)"))
    out += [f"test error: {e}" for e in errors]
    print("\n".join(out))
    if md:
        with open(md, "a") as f:
            f.write("| snapshot | result | audible chains | missing | presets | silent chains | warnings |\n")
            f.write("|---|---|---|---|---|---|---|\n")
            for name, status, na, nc, missing, presets, other, silent, tb, secs, warn in rows:
                cell = lambda xs: "<br>".join(sorted(set(xs))) if xs else ""
                f.write(f"| {name} | {status} | {na}/{nc} | {cell(missing + other)} | {cell(presets)} | "
                        f"{cell(silent)} | {cell(warn)} |\n")
            f.write(f"\n{ok} of {len(rows)} snapshots OK" + (f", {nwarn} warnings" if nwarn else "")
                    + ("" if done else " (unfinished)") + "\n")
            f.write("".join(f"\n{line}\n" for line in stats))
    sys.exit(0 if done and ok == len(rows) and rows and not errors else 1)


if __name__ == "__main__":
    main()
