#!/bin/bash
# Install zynthian-ui from the published repository (release ARCH) in a fresh container and start
# it headless: jackd with the dummy driver, QT_QPA_PLATFORM=offscreen, the Qt UI, as a user, for
# 90 seconds; then check the log (iteration 5's done criterion).
#
#   tools/test-zynthian.sh [ARCH]     (default x86_64)
#
# x86_64: the official archlinux image as it is; aarch64/armv7h: arch-builds-<arch>:<date>
# (ALARM's root filesystem plus base-devel, tools/lib.sh). Fails if the QML UI didn't load, an
# import failed, or a Python traceback other than python-lilv's known deallocator noise appears.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

arch=${1:-x86_64}
if [[ $arch == x86_64 ]]; then
	set_docker_arch_opts x86_64
	image=$UPSTREAM_IMAGE_x86_64
	docker pull -q "$image" >/dev/null
else
	ensure_image "$arch"
	image=$IMAGE
fi
c=arch-builds-test-zynthian-$$
trap 'docker rm -f "$c" >/dev/null 2>&1 || true' EXIT
docker run --rm --name "$c" "${DOCKER_ARCH_OPTS[@]}" --shm-size=1g -v "$ROOT/keys:/keys:ro" \
	-e ARCH="$arch" "$image" bash -euc '
	pacman-key --init >/dev/null 2>&1
	pacman-key --add /keys/arch-builds.asc >/dev/null 2>&1
	pacman-key --lsign-key '"$PUBLISHED_KEY"' >/dev/null 2>&1
	printf "[arch-builds]\nServer = %s\n" "'"${PUBLISHED_URL//\$arch/\$ARCH}"'" >>/etc/pacman.conf
	pacman -Syu --noconfirm >/dev/null
	pacman -S --noconfirm jack2 zynthian-ui zynthian-webconf drivenbymoss edrumsynth-lv2 >/dev/null
	pacman -Q zynthian-ui zyncoder zynthian-jalv zynthian-data zynthian-sys-config sooperlooper \
		python-pyalsaaudio drivenbymoss zynthian-webconf zynthian-packages
	userdel -r alarm >/dev/null 2>&1 || true
	useradd -m -G audio zyn
	su zyn -c "cd
		(jackd -d dummy -r 48000 -p 256 >/tmp/jackd.log 2>&1 &)
		sleep 3
		QT_QPA_PLATFORM=offscreen ZYNTHIAN_UI=qt ZYNTHIAN_LOG_LEVEL=10 timeout -s TERM 90 zynthian >/tmp/z.log 2>&1 || true"
	grep -E "QML UI loaded|EXITING ZYNTHIAN|ERROR" /tmp/z.log || true
	echo "DBM drivers loaded: $(grep -c "Loaded ctrldev driver class .zynthian_ctrldev_dbm" /tmp/z.log || true)"
	ok=1
	grep -q "QML UI loaded" /tmp/z.log || { echo "FAIL: the QML UI did not load"; ok=; }
	if grep -E "ImportError|ModuleNotFoundError|No module named" /tmp/z.log | grep -v tkinterweb; then
		echo "FAIL: import errors"; ok=
	fi
	# python-lilv (Arch 0.28) raises in UIs.__del__ (AttributeError: no attribute world): noise
	if grep -A3 "^Traceback" /tmp/z.log | grep -E "Error|Exception" | grep -v "no attribute .world."; then
		echo "FAIL: tracebacks"; ok=
	fi
	[[ -n $ok ]] || { tail -60 /tmp/z.log; exit 1; }
	echo "OK: zynthian-ui started headless on $ARCH"
'
