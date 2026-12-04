#!/bin/bash
# The factory snapshot test (tools/snapshot-test/, as tools/test-snapshots.sh) in a running desktop
# VM (tools/vm-new.sh), against the zynthian the user started in their session (menu or
# zynthian-desktop): injects test_snapshots.py into it (Python's sys.remote_exec, as root in the
# guest: Arch's Yama ptrace_scope 1 allows no ptrace of a non-child for the user), which loads each
# factory snapshot, plays notes on each chain and measures zynthian's main output with a JACK
# client (PipeWire's JACK here: the ALSA sink's ports, as zynthian's autoconnect found them). A QEMU
# screendump after each snapshot.
#
#   tools/vm-snapshot-test.sh NAME [--only TEXT] [--settle SECONDS]
#
#   --settle  seconds between a snapshot's load and the notes (default 4, test_snapshots.py's)
#
# Results: cache/logs/vm-snapshot-test-NAME/ (results.jsonl, summary.md, screenshots/*.png,
# zynthian's journal, pw-link/pw-top). Exit status 1 if a snapshot isn't OK.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
name=${1:?NAME}
shift
only= settle=4
while (($#)); do
	case $1 in
		--only) only=$2; shift ;;
		--settle) settle=$2; shift ;;
		*) die "unknown option $1" ;;
	esac
	shift
done
vm=$ROOT/tools/vm-new.sh
out=$ROOT/cache/logs/vm-snapshot-test-$name${only:+-$only}
rm -rf "$out"
mkdir -p "$out/screenshots"
s() { "$vm" ssh "$name" "$@"; }

pid=$(s 'pgrep -u user -f zynthian_qt_main.py | head -n 1') || die "zynthian isn't running in $name"
echo ">> zynthian PID $pid"
s 'rm -rf /tmp/snapshot-test /tmp/snapshot-test.jsonl; mkdir /tmp/snapshot-test'
tar -C "$ROOT/tools/snapshot-test" -c test_snapshots.py peak.py | s 'tar -C /tmp/snapshot-test -x'
# zynthian's log goes to the journal when started from the menu: no log file to scan
s "sed -i 's|^ONLY = .*|ONLY = \"$only\"|; s|^LOG = .*|LOG = \"\"|; s|^SETTLE = [0-9]*|SETTLE = $settle|' /tmp/snapshot-test/test_snapshots.py
	cat >/tmp/snapshot-test/boot.py <<'EOB'
import sys as _zi_sys
def _zi_run(path=\"/tmp/snapshot-test/test_snapshots.py\", output=\"/tmp/snapshot-test.jsonl\"):
    try:
        with open(path) as f:
            code = compile(f.read(), path, \"exec\")
        exec(code, {\"__name__\": \"__zyninject__\"})
    except BaseException:
        import traceback, json
        with open(output, \"a\") as f:
            f.write(json.dumps({\"error\": traceback.format_exc()}) + \"\n\")
            f.write(json.dumps({\"done\": True}) + \"\n\")
_zi_sys.modules[\"PySide6.QtCore\"].QTimer.singleShot(1, _zi_run)
EOB
	chmod -R a+rX /tmp/snapshot-test
	sudo python3 -c 'import sys; sys.remote_exec($pid, \"/tmp/snapshot-test/boot.py\")'"
start=$SECONDS seen=0
while :; do
	r=$(s 'cat /tmp/snapshot-test.jsonl 2>/dev/null' || true)
	n=$(grep -c '"snapshot"' <<<"$r" || true)
	while ((seen < n)); do
		seen=$((seen + 1))
		snap=$(grep '"snapshot"' <<<"$r" | sed -n "${seen}p" | python3 -c 'import json,sys,os; print(os.path.splitext(os.path.basename(json.load(sys.stdin)["snapshot"]))[0])')
		"$vm" screenshot "$name" "$out/screenshots/$snap.png" >/dev/null || true
		echo ">> $snap ($((SECONDS - start)) s)"
	done
	grep -q '"done": true' <<<"$r" && break
	s "kill -0 $pid" 2>/dev/null || { echo "FAIL: zynthian exited during the test"; break; }
	((SECONDS - start < 3600)) || { echo "FAIL: timeout"; break; }
	sleep 2
done
printf '%s\n' "$r" >"$out/results.jsonl"
s 'pw-link -l; echo; timeout 3 pw-top -b -n 2 2>&1; echo; wpctl status' >"$out/pipewire.log" 2>&1 || true
s "journalctl --user -b --no-pager _PID=$pid + SYSLOG_IDENTIFIER=zynthian-desktop 2>/dev/null | tail -n 3000; journalctl --user -b --no-pager -o cat | grep -iE 'zynthian|jalv|xrun|real-?time' | tail -n 500" >"$out/journal.log" 2>&1 || true
status=0
python3 "$ROOT/tools/snapshot-test/report.py" "$out/results.jsonl" --markdown "$out/summary.md" || status=$?
echo ">> results in $out"
exit $status
