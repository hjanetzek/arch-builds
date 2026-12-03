#!/bin/bash
# List the names and provides of Arch's official packages (core, extra) and of out/<arch>/
# ([arch-builds]), one per line, into cache/known-<arch>.txt: apk2pkg.py --known checks the mapped
# dependency names against it.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
arch=${1:-x86_64}
mkdir -p "$ROOT/cache"
"$ROOT/tools/run.sh" --arch "$arch" '
	cd /var/lib/pacman/sync
	for db in *.db; do
		mkdir -p /tmp/db; bsdtar -xf "$db" -C /tmp/db
	done
	awk "/^%(NAME|PROVIDES)%/{f=1;next} /^%/{f=0} f&&NF{sub(/[<>=].*/,\"\");print}" /tmp/db/*/desc | sort -u
' > "$ROOT/cache/known-$arch.txt"
wc -l < "$ROOT/cache/known-$arch.txt"
