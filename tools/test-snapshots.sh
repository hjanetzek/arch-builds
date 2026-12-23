#!/bin/bash
# The factory snapshot test (docs/iterations.md, 8): in a fresh container, install zynthian-desktop
# (zynthian-ui and the engines and plugins of zynthian's factory snapshots) from the published
# repository, start jackd (dummy driver) and zynthian (Qt UI, offscreen) as a user, load each
# factory snapshot in the running zynthian, play notes on each chain and measure zynthian's main
# output. Reports per snapshot: OK, or missing engines/plugins, missing presets, silent chains.
#
#   tools/test-snapshots.sh [ARCH] [--local] [--content] [--only TEXT] [--ui PACKAGE]
#                           [--runtime-checks] [--scenarios DIR] [--expect-version VERSION]
#
#   ARCH       x86_64 (default) or aarch64 (Arch Linux ARM: natively on arm64, else under qemu)
#   --local    also out/<arch>/ as a repository before the published one (packages not published yet)
#   --content  install the content packs the snapshots' SFZ chains need (Zynthian Factory SFZs,
#              jRhodes3d, Salamander Drumkit: about 1.2 GB from GitHub/os.zynthian.org), kept in
#              cache/content/ for the next run
#   --only     only snapshots whose name contains TEXT (e.g. 003)
#   --packages what to install instead of zynthian-desktop (e.g. while it isn't published yet)
#   --ui       the zynthian-ui package: zynthian-ui (default, the branch main),
#              zynthian-ui-testing (the branch testing; provides zynthian-ui) or zynthian-ui-tomita
#              (upstream, Tk UI only: always in an Xvfb window, which Tk needs), installed with the
#              packages
#   --xvfb     zynthian in an X11 window (Xvfb, Qt's xcb platform) instead of offscreen; a
#              screenshot after each snapshot (screenshots/*.png)
#   --pipewire PipeWire with pipewire-jack and WirePlumber (a null sink as the output, in a D-Bus
#              session of the user) instead of jackd: the audio setup of an Arch desktop
#   --runtime-checks  a failed runtime check fails the test too (exit status 1); without it they
#              are only reported
#   --scenarios DIR  instead of the factory snapshots: zynthian-ui's scenario tests (electra-engine,
#              tests/scenarios/README.md) from DIR, a zynthian-ui checkout (at least tests/scenarios
#              and tools; mounted read-only as /zui), run against the running zynthian as on a
#              device: sshd on 127.0.0.1 in the container, zyn logs in with its own key and has
#              passwordless sudo (zyninject.sh's sudo python3 for sys.remote_exec), run_scenarios.sh
#              -H 127.0.0.1 -u zyn -e as zyn. Also installs zynthian-test-plugins (AMYX; the MOD
#              arpeggiator comes with zynthian-desktop), openssh, sudo; no content packs (--content
#              is ignored), --only TEXT: the scenarios' names or prefixes (space separated).
#              Results in cache/logs/scenario-test-<arch>[-pipewire]/ (scenarios/: run_scenarios'
#              results, report.md first in summary.md). Exit status: run_scenarios.sh's (0 all
#              passed, 1 a check failed, 2 a scenario didn't run), 3 zynthian didn't start
#   --expect-version VERSION  the --ui package must be installed at VERSION (pkgver-pkgrel), else
#              nothing is tested: exit status 4 ("skipped: newer build"; the repository moved on
#              since the run was started)
#
# The runtime checks (tools/snapshot-test/runtime.py), in every run: zynthian starts and logs no
# traceback in the 10 s after (before the snapshots); it still runs after the snapshots; the audio
# autoconnect (zynthian's mixer feeds the main output: system:playback with jackd, the null sink
# with PipeWire); a clean shutdown (TERM to the launcher: zynthian gone within 45 s without the
# launcher's kill, no traceback meanwhile, none of its processes left, an exit status that isn't
# a signal's). A table below the
# snapshots' in summary.md; runtime.json: the port connections at the end.
#
# Native crashes: zynthian runs with PYTHONFAULTHANDLER=1 (on SIGSEGV/SIGABRT the Python stack of
# each thread in zynthian.log, which ctypes call into which library; Python 3.14: the C stack too);
# the xruns are counted in the runtime table (jackd.log names the late clients; not jackd -v: its
# clients then log each notification, MBs per snapshot in zynthian.log). Core dumps: the
# container's core limit is unlimited and the dumps go where the kernel's core_pattern says
# (global, the runner's: the workflow sets /tmp/cores/core.%e.%p, %e the crashing thread's name, a
# path the kernel opens in the crashing process's mount namespace, i.e. in the container);
# tools/snapshot-test/cores.sh writes a gdb backtrace of each (crash-*.txt, all threads) and drops
# the core. With another core_pattern (a pipe: systemd-coredump, apport) the runtime table says the
# crashes aren't caught.
#
# The snapshots are loaded by tools/snapshot-test/test_snapshots.py, injected into zynthian with
# Python 3.14's sys.remote_exec (as zynthian-ui's tools/zyninject.sh: the container gets
# CAP_SYS_PTRACE; and CAP_SYS_RESOURCE: su's pam_limits refuses the realtime group's rtprio/nice
# limits from realtime-privileges without it); the level by tools/snapshot-test/peak.py (a JACK
# client on what feeds system:playback). Results, zynthian's log and a markdown summary go to
# cache/logs/snapshot-test-<arch>/ (summary.md; also appended to $GITHUB_STEP_SUMMARY if set).
# Exit status 1 if a snapshot isn't OK.
# SNAPSHOT_TEST_METER_FAULTS: faults for the meter (peak.py's PEAK_TEST_FAULTS, e.g. delay=3 for a
# slow meter), for testing the test's waits and retries.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

arch=x86_64 local= content= only= packages=zynthian-desktop pipewire= xvfb= ui=zynthian-ui runtime=
scenarios= expect=
while (($#)); do
	case $1 in
	--local) local=1 ;;
	--content) content=1 ;;
	--only) only=$2; shift ;;
	--packages) packages=$2; shift ;;
	--ui) ui=$2; shift ;;
	--pipewire) pipewire=1 ;;
	--xvfb) xvfb=1 ;;
	--runtime-checks) runtime=1 ;;
	--scenarios) scenarios=$(realpath "$2"); shift ;;
	--expect-version) expect=$2; shift ;;
	-h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
	-*) die "unknown option $1" ;;
	*) arch=$1 ;;
	esac
	shift
done

ensure_image "$arch"
case $ui in
zynthian-ui) uisuffix= ;;
zynthian-ui-*) uisuffix=-${ui#zynthian-ui-}; packages="$ui $packages" ;;
*) die "--ui: zynthian-ui or zynthian-ui-<variant>" ;;
esac
out=$ROOT/cache/logs/snapshot-test-$arch${pipewire:+-pipewire}$uisuffix
if [[ -n $scenarios ]]; then
	[[ -x $scenarios/tests/scenarios/run_scenarios.sh && -d $scenarios/tools ]] ||
		die "--scenarios $scenarios: no zynthian-ui checkout with tests/scenarios and tools"
	out=$ROOT/cache/logs/scenario-test-$arch${pipewire:+-pipewire}
	content=
	packages="$packages zynthian-test-plugins openssh sudo"
fi
rm -rf "$out"
mkdir -p "$out" "$ROOT/out/$arch" "$ROOT/cache/pkg/$arch" "$ROOT/cache/content"
mounts=(-v "$ROOT/keys:/keys:ro" -v "$ROOT/tools/snapshot-test:/snapshot-test:ro" -v "$out:/out"
	-v "$ROOT/cache/pkg/$arch:/var/cache/pacman/pkg")
[[ -z $local ]] || mounts+=(-v "$ROOT/out/$arch:/repo:ro")
[[ -z $content ]] || mounts+=(-v "$ROOT/cache/content:/content")
[[ -z $scenarios ]] || mounts+=(-v "$scenarios:/zui:ro")

c=arch-builds-test-snapshots-$$
trap 'docker rm -f "$c" >/dev/null 2>&1 || true' EXIT
start=$SECONDS
set +e
docker run --rm --name "$c" "${DOCKER_ARCH_OPTS[@]}" --shm-size=1g --ulimit core=-1 --cap-add=SYS_PTRACE --cap-add=SYS_RESOURCE \
	"${mounts[@]}" -e ARCH="$arch" -e ARCH_BUILDS_PUBLISHED=1 -e CONTENT="$content" -e ONLY="$only" -e PACKAGES="$packages" -e PIPEWIRE="$pipewire" -e XVFB="$xvfb" \
	-e RUNTIME_CHECKS="$runtime" -e SCENARIOS="${scenarios:+1}" -e EXPECT_VERSION="$expect" -e UI="$ui" \
	-e METER_FAULTS="${SNAPSHOT_TEST_METER_FAULTS:-}" \
	-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" "$IMAGE" bash -euo pipefail -c "
	{ $CONTAINER_PACMAN_SETUP } >/out/pacman.log 2>&1"'
	audio="jack2"
	[[ -z $PIPEWIRE ]] || audio="pipewire pipewire-jack wireplumber"
	[[ -z $XVFB ]] || audio="$audio xorg-server-xvfb"
	# a download that fails (404: a file the synced database lists, gone from the release): once
	# more after syncing again (tools/ci-publish.sh keeps such files an hour)
	pacman -S --noconfirm $audio realtime-privileges $PACKAGES >>/out/pacman.log 2>&1 || {
		grep -q "failed retrieving file\|404" /out/pacman.log &&
			echo "pacman -S: a download failed, again after pacman -Syu" | tee -a /out/pacman.log &&
			pacman -Syu --noconfirm $audio realtime-privileges $PACKAGES >>/out/pacman.log 2>&1
	} || { tail -30 /out/pacman.log; exit 2; }
	pacman -Q | grep -E "^(zynthian|linuxsampler|zynaddsubfx|sfizz|fluidsynth|aeolus|python |jack2|pipewire )" | tr "\n" " "; echo
	# the version the run was started for: a newer one published meanwhile is the next run'"'"'s
	if [[ -n $EXPECT_VERSION ]]; then
		have=$(pacman -Q "$UI" | cut -d" " -f2)
		if [[ $have != "$EXPECT_VERSION" ]]; then
			echo "skipped: $UI $have is installed, not $EXPECT_VERSION (a newer build)" | tee /out/skipped.txt
			chown -R "$HOST_UID:$HOST_GID" /out
			exit 4
		fi
	fi

	userdel -r alarm >/dev/null 2>&1 || true
	install -d -m 1777 /tmp/cores
	useradd -m -G audio,realtime zyn

	# The content packs the snapshots need, as zynthian-factory-content installs them (its pack
	# scripts, into the packs directory), kept in /content (cache/content/) between runs
	if [[ -n $CONTENT ]]; then
		packs=/var/lib/zynthian/zynthian-data
		rmdir "$packs" && ln -s /content "$packs"
		for p in "Zynthian Factory SFZs" "jRhodes3d" "Salamander Drumkit"; do
			s="/usr/share/zynthian/zynthian-packages/Soundfonts/$p/$p.sh"
			if [[ $(ZYNTHIAN_DATA_DIR=$packs bash "$s" installed) != installed ]]; then
				echo ">> content pack $p"
				(cd /tmp && ZYNTHIAN_DATA_DIR=$packs bash "$s" install >>/out/content.log 2>&1) || echo "pack $p: FAILED"
			fi
		done
		chown -R "$HOST_UID:$HOST_GID" /content
		chmod -R a+rX /content
	fi

	cp -r /snapshot-test /tmp/snapshot-test
	sed -i "s|^ONLY = .*|ONLY = \"$ONLY\"|; s|^METER_FAULTS = .*|METER_FAULTS = \"$METER_FAULTS\"|" /tmp/snapshot-test/test_snapshots.py
	chmod -R a+rX /tmp/snapshot-test
	launcher=zynthian-desktop
	command -v zynthian-desktop >/dev/null || launcher="env ZYNTHIAN_UI=qt zynthian"
	qpa="QT_QPA_PLATFORM=offscreen"
	# a zynthian-ui without the Qt UI (zynthian-ui-tomita): the Tk UI, which needs a display
	tk=
	[[ -f /usr/share/zynthian/zynthian-ui/zynthian_qt_main.py ]] || tk=1
	[[ -z $tk ]] || command -v Xvfb >/dev/null || pacman -S --noconfirm --needed xorg-server-xvfb >>/out/pacman.log 2>&1
	if [[ -n $XVFB || -n $tk ]]; then
		su zyn -c "Xvfb :99 -screen 0 1280x800x24 -nolisten tcp >/tmp/xvfb.log 2>&1 &"
		sleep 2
		qpa="DISPLAY=:99 QT_QPA_PLATFORM=xcb"
	fi
	[[ -z $XVFB ]] || sed -i "s|^SCREENSHOTS = .*|SCREENSHOTS = \":99\"|" /tmp/snapshot-test/test_snapshots.py
	# when zynthian is up: the Qt UI says so; for the Tk UI the last start-up message (the websocket
	# server, at the end of zynthian_gui.__init__; the test waits until nothing is busy)
	ready="QML UI loaded"
	[[ -z $tk ]] || ready="WebSocket server running"
	if [[ -z $PIPEWIRE ]]; then
		su zyn -c "ulimit -c unlimited; jackd --no-realtime -d dummy -r 48000 -p 256 >/tmp/jackd.log 2>&1 &"
		sleep 3
		su zyn -c "ulimit -c unlimited; cd; $qpa ZYNTHIAN_LOG_LEVEL=20 PYTHONFAULTHANDLER=1 setsid $launcher >/tmp/zynthian.log 2>&1 &"
	else
		# A desktop session in small: the runtime directory and D-Bus session, PipeWire and
		# WirePlumber, a null sink (no sound card in the container) as the default output, then
		# zynthian in the same session
		rt=/run/user/$(id -u zyn)
		install -d -m 700 -o zyn -g zyn "$rt"
		cat >/tmp/session.sh <<-EOS
		pipewire >/tmp/jackd.log 2>&1 &
		sleep 1
		wireplumber >/tmp/wireplumber.log 2>&1 &
		sleep 2
		pw-cli create-node adapter "{ factory.name=support.null-audio-sink node.name=test-sink node.description=test-sink media.class=Audio/Sink audio.position=[FL FR] object.linger=true }" >/dev/null
		sleep 1
		wpctl status >/tmp/wpctl-status.log 2>&1
		cd
		# a null sink is no hardware: pipewire-jack does not flag its ports physical (an ALSA sink on
		# a desktop is), so zynthian is told its main output, as its audio settings would
		export ZYNTHIAN_AUDIO_MAIN_OUTPUT="test-sink:playback_FL|test-sink:playback_FR"
		export $qpa PYTHONFAULTHANDLER=1
		ZYNTHIAN_LOG_LEVEL=20 exec $launcher
		EOS
		chmod a+r /tmp/session.sh
		su zyn -c "ulimit -c unlimited; export XDG_RUNTIME_DIR=$rt; setsid dbus-run-session -- bash /tmp/session.sh >/tmp/zynthian.log 2>&1 &"
	fi
	for i in $(seq 600); do
		grep -q "$ready" /tmp/zynthian.log 2>/dev/null && break
		sleep 1
	done
	grep -q "$ready" /tmp/zynthian.log || { echo "FAIL: zynthian did not start"; tail -40 /tmp/zynthian.log; cp /tmp/*.log /out/; exit 3; }
	echo ">> zynthian started after ${i} s"
	pid=$(pgrep -u zyn -f "zynthian_qt_main\.py|zynthian_main\.py" | head -n 1)
	export RT_READY_S=$i RT_IDLE=10
	# runtime check: up and quiet for a while before the snapshots
	sleep "$RT_IDLE"
	RT_IDLE_TB=$(grep -c Traceback /tmp/zynthian.log || true)
	export RT_IDLE_TB
	t_up=$SECONDS

	if [[ -n $SCENARIOS ]]; then
	# The scenario tests: as against a device (run_scenarios.sh -H HOST -u USER): sshd on the
	# loopback, zyn logs in with its own key (the sessions get zyn'"'"'s runtime directory: no logind
	# here, PipeWire'"'"'s socket is there), passwordless sudo for zyninject.sh'"'"'s remote_exec
	# run_scenarios.sh --local (-L, zynthian-ui 902763a93): no ssh, the commands run directly; older
	# suites (refs before it) get the sshd setup below
	scnlocal=
	grep -q -- "--local" /zui/tests/scenarios/run_scenarios.sh && scnlocal=1
	echo "zyn ALL=(ALL) NOPASSWD: ALL" >/etc/sudoers.d/zyn
	chmod 440 /etc/sudoers.d/zyn
	if [[ -z $scnlocal ]]; then
	ssh-keygen -A >/dev/null
	usermod -p "*" zyn
	install -d -m 700 -o zyn -g zyn /home/zyn/.ssh
	su zyn -c "ssh-keygen -q -t ed25519 -N \"\" -f /home/zyn/.ssh/id_ed25519"
	install -m 600 -o zyn -g zyn /home/zyn/.ssh/id_ed25519.pub /home/zyn/.ssh/authorized_keys
	sshdenv=()
	[[ -z $PIPEWIRE ]] || sshdenv=(-o "SetEnv XDG_RUNTIME_DIR=$rt")
	/usr/bin/sshd -E /out/sshd.log -o ListenAddress=127.0.0.1 -o PasswordAuthentication=no "${sshdenv[@]}"
	keys=
	for i in $(seq 20); do
		keys=$(ssh-keyscan -q 127.0.0.1 2>/dev/null || true)
		[[ -z $keys ]] || break
		sleep 0.5
	done
	printf "%s\n" "$keys" >/home/zyn/.ssh/known_hosts
	chown zyn:zyn /home/zyn/.ssh/known_hosts
	su zyn -c "ssh -o BatchMode=yes 127.0.0.1 \"sudo -n true && echo ssh+sudo ok; env | grep ^XDG_ || true\"" ||
		{ echo "FAIL: ssh to 127.0.0.1 as zyn"; tail -20 /out/sshd.log; }
	scnargs="-H 127.0.0.1"
	else
	scnargs="-L"
	echo ">> scenarios: run_scenarios.sh --local (no sshd)"
	fi
	install -d -o zyn -g zyn /out/scenarios
	echo ">> scenarios"
	t_scn=$SECONDS
	scn=0
	timeout 2400 su zyn -c "XDG_RUNTIME_DIR=$rt /zui/tests/scenarios/run_scenarios.sh $scnargs -u zyn -e -r /out/scenarios $ONLY" 2>&1 |
		tee /out/scenarios.log || scn=$?
	echo ">> scenarios: exit status $scn after $((SECONDS - t_scn)) s"
	echo "$scn $((SECONDS - t_scn))" >/out/scenarios-status.txt
	else
	# As zyninject.sh: the bootstrap only schedules the script on the Qt event loop (the Tk UI: run
	# at once; the script only starts a thread)
	cat >/tmp/snapshot-test/boot.py <<-EOB
	import sys as _zi_sys
	def _zi_run(path="/tmp/snapshot-test/test_snapshots.py", output="/tmp/snapshot-test.jsonl"):
	    try:
	        with open(path) as f:
	            code = compile(f.read(), path, "exec")
	        exec(code, {"__name__": "__zyninject__"})
	    except BaseException:
	        import traceback, json
	        with open(output, "a") as f:
	            f.write(json.dumps({"error": traceback.format_exc()}) + "\n")
	            f.write(json.dumps({"done": True}) + "\n")
	if "PySide6.QtCore" in _zi_sys.modules:
	    _zi_sys.modules["PySide6.QtCore"].QTimer.singleShot(1, _zi_run)
	else:
	    _zi_run()
	EOB
	chmod a+r /tmp/snapshot-test/boot.py
	python3 -c "import sys; sys.remote_exec($pid, \"/tmp/snapshot-test/boot.py\")"
	for i in $(seq 3600); do
		grep -q "\"done\": true" /tmp/snapshot-test.jsonl 2>/dev/null && break
		if ! kill -0 "$pid" 2>/dev/null; then echo "FAIL: zynthian exited during the test"; break; fi
		if (( i % 60 == 0 )); then echo ">> $(grep -c "\"snapshot\"" /tmp/snapshot-test.jsonl 2>/dev/null || true) snapshots after $i s"; fi
		sleep 1
	done
	fi
	if [[ -n $PIPEWIRE ]]; then
		su zyn -c "XDG_RUNTIME_DIR=$rt pw-link -l; echo; XDG_RUNTIME_DIR=$rt pw-cli ls Port" >/out/links.log 2>&1 || true
	fi
	# runtime checks: still up, the autoconnect as left by the last snapshot, a clean shutdown
	RT_ALIVE=no
	kill -0 "$pid" 2>/dev/null && RT_ALIVE=yes
	RT_UP_S=$((SECONDS - t_up + RT_IDLE))
	mainout=
	[[ -z $PIPEWIRE ]] || mainout="test-sink:playback_FL|test-sink:playback_FR"
	su zyn -c "${rt:+XDG_RUNTIME_DIR=$rt }ZYNTHIAN_AUDIO_MAIN_OUTPUT=\"$mainout\" python3 /snapshot-test/runtime.py ports" \
		>/out/runtime.json 2>/out/runtime-ports.log || true
	logpos=$(stat -c %s /tmp/zynthian.log)
	RT_STOP_LIMIT=45
	t_stop=$SECONDS
	pkill -TERM -f zynthian_desktop.sh || kill -TERM "$pid" 2>/dev/null || true
	RT_GONE=no
	while ((SECONDS - t_stop < RT_STOP_LIMIT)); do
		if ! kill -0 "$pid" 2>/dev/null && ! pgrep -u zyn -f zynthian_desktop.sh >/dev/null; then
			RT_GONE=yes
			break
		fi
		sleep 0.5
	done
	RT_STOP_S=$((SECONDS - t_stop))
	sleep 1
	RT_SHUTDOWN_TB=$(tail -c +$((logpos + 1)) /tmp/zynthian.log | grep -c Traceback || true)
	RT_KILLED=no
	tail -c +$((logpos + 1)) /tmp/zynthian.log | grep -q "did.t stop within" && RT_KILLED=yes
	RT_GROUP_LEFT=no
	tail -c +$((logpos + 1)) /tmp/zynthian.log | grep -q "stopping what zynthian left behind" && RT_GROUP_LEFT=yes
	RT_EXIT=$(tail -c +$((logpos + 1)) /tmp/zynthian.log | grep -o "zynthian exit status: [0-9]*" | tail -n 1 || true)
	# what of zynthian is left: the processes of zyn but the audio server, the session and Xvfb
	RT_LEFTOVER=$(pgrep -u zyn -a | grep -vE "^[0-9]+ ([^ ]*/)?(jackd|pipewire|wireplumber|dbus-daemon|dbus-run-session|Xvfb|pw-[a-z]+)( |$)" || true)
	RT_TB_TOTAL=$(grep -c Traceback /tmp/zynthian.log || true)
	# information: the xruns (zynthian counts them; jackd names the clients that were late), the
	# native crashes (a backtrace of each core dump)
	RT_XRUNS=$(grep -o "XRUN! =>count: [0-9]*" /tmp/zynthian.log | tail -n 1 | grep -o "[0-9]*$" || true)
	RT_JACKD_XRUNS=
	[[ -n $PIPEWIRE ]] || RT_JACKD_XRUNS=$(grep -c "JackEngine::XRun" /tmp/jackd.log || true)
	RT_CORE_PATTERN=$(cat /proc/sys/kernel/core_pattern)
	RT_CORES=$(bash /snapshot-test/cores.sh /out)
	export RT_XRUNS RT_JACKD_XRUNS RT_CORE_PATTERN RT_CORES
	export RT_ALIVE RT_UP_S RT_STOP_LIMIT RT_GONE RT_STOP_S RT_SHUTDOWN_TB RT_KILLED RT_GROUP_LEFT RT_EXIT RT_LEFTOVER RT_TB_TOTAL
	cp /tmp/zynthian.log /tmp/jackd.log /tmp/wireplumber.log /tmp/wpctl-status.log /tmp/snapshot-test-meter.log /out/ 2>/dev/null || true
	[[ ! -d /tmp/screenshots ]] || cp -r /tmp/screenshots /out/
	status=0
	if [[ -n $SCENARIOS ]]; then
		status=$scn
		# (no report: the runner didn'"'"'t get to its end; 2: didn'"'"'t run)
		cp /out/scenarios/report.md /out/summary.md 2>/dev/null || { echo "no scenario report (exit status $scn)" >/out/summary.md; status=2; }
		[[ $scn != 124 ]] || status=2
		echo >>/out/summary.md
	else
	cp /tmp/snapshot-test.jsonl /out/results.jsonl 2>/dev/null || touch /out/results.jsonl
	python3 /snapshot-test/report.py /out/results.jsonl --markdown /out/summary.md || status=$?
	fi
	rstatus=0
	python3 /snapshot-test/runtime.py report /out/runtime.json --markdown /out/summary.md || rstatus=$?
	[[ -z $RUNTIME_CHECKS || $status != 0 ]] || status=$rstatus
	chown -R "$HOST_UID:$HOST_GID" /out
	exit $status
'
status=$?
set -e
echo ">> $(( (SECONDS - start) / 60 )) min; results in $out" >&2
if [[ -n ${GITHUB_STEP_SUMMARY:-} && -f $out/skipped.txt ]]; then
	{ echo "### $arch, $ui${pipewire:+ (PipeWire)}: $(cat "$out/skipped.txt")"; echo; } >>"$GITHUB_STEP_SUMMARY"
elif [[ -n ${GITHUB_STEP_SUMMARY:-} && -n $scenarios && -f $out/summary.md ]]; then
	# (report.md's title one level down)
	{ echo "### scenario tests, $arch, $ui${pipewire:+ (PipeWire)}, exit status $status"; echo; sed "s/^# /#### /; s/^## /#### /" "$out/summary.md"; echo; } >>"$GITHUB_STEP_SUMMARY"
elif [[ -n ${GITHUB_STEP_SUMMARY:-} && -f $out/summary.md ]]; then
	{ echo "### factory snapshots, $arch, $ui${content:+ (with content packs)}${pipewire:+ (PipeWire)}"; echo; cat "$out/summary.md"; echo; } >>"$GITHUB_STEP_SUMMARY"
fi
exit $status
