#!/usr/bin/env python3
"""Order package directories for building: the ones a package depends on first.

  tools/ci-plan.py [--arch ARCH] WORD...

A WORD is a package directory (pkgs/lv2/foo-lv2), a package name (foo-lv2: found under pkgs/*/),
"all" (every recipe under pkgs/ except pkgs/base/hello-*) or "default" (iteration 2's five, the
smoke test). Prints the directories, one per line, so that each comes after the ones among them
whose packages it depends on (depends, makedepends, checkdepends; names and provides). With
--arch, recipes whose arch=() has neither ARCH nor any are left out (with a note on stderr).

Each PKGBUILD is sourced in bash (as makepkg does), not parsed with regexes; split packages'
package_*() depends aren't looked at (only the global arrays).
"""
import argparse
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT = [
    "pkgs/lv2/edrumsynth-lv2",
    "pkgs/lv2/string-machine-lv2",
    "pkgs/lv2/mdt-va-lv2",
    "pkgs/zynthian/zynthian-sys-config",
    "pkgs/lv2/amyboard-usbif",
]
FIELDS = ["pkgname", "provides", "depends", "makedepends", "checkdepends", "arch"]


def recipes():
    base = os.path.join(ROOT, "pkgs")
    for group in sorted(os.listdir(base)):
        gdir = os.path.join(base, group)
        if not os.path.isdir(gdir):
            continue
        for name in sorted(os.listdir(gdir)):
            if os.path.isfile(os.path.join(gdir, name, "PKGBUILD")):
                yield f"pkgs/{group}/{name}"


def resolve(word):
    if word == "all":
        return [r for r in recipes() if not r.startswith("pkgs/base/hello-")]
    if word == "default":
        return list(DEFAULT)
    path = word.rstrip("/")
    if os.path.isfile(os.path.join(ROOT, path, "PKGBUILD")):
        return [os.path.relpath(os.path.join(ROOT, path), ROOT)]
    found = [r for r in recipes() if os.path.basename(r) == word]
    if not found:
        sys.exit(f"ci-plan: no recipe {word!r}")
    return found


def read(pkgdir):
    script = "set +u; srcdir=/nonexistent; pkgdir=/nonexistent; cd \"$1\"; . ./PKGBUILD\n"
    for f in FIELDS:
        script += f'printf "%s\\0" "{f}" "${{#{f}[@]}}" "${{{f}[@]}}"\n'
    out = subprocess.run(["bash", "--noprofile", "--norc", "-c", script, "-",
                          os.path.join(ROOT, pkgdir)],
                         check=True, capture_output=True).stdout.decode()
    items = out.split("\0")[:-1]
    info, i = {}, 0
    while i < len(items):
        name, n = items[i], int(items[i + 1])
        info[name] = items[i + 2:i + 2 + n]
        i += 2 + n
    strip = lambda d: d.split("=")[0].split("<")[0].split(">")[0]
    info["provides"] = [strip(p) for p in info["provides"]]
    info["needs"] = {strip(d) for f in ("depends", "makedepends", "checkdepends") for d in info[f]}
    return info


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--arch")
    ap.add_argument("words", nargs="+")
    args = ap.parse_args()

    dirs = []
    for w in args.words:
        for d in resolve(w):
            if d not in dirs:
                dirs.append(d)
    info = {d: read(d) for d in dirs}
    if args.arch:
        for d in list(dirs):
            if args.arch not in info[d]["arch"] and "any" not in info[d]["arch"]:
                print(f"ci-plan: {d}: not for {args.arch}", file=sys.stderr)
                dirs.remove(d)
    owner = {}
    for d in dirs:
        for n in info[d]["pkgname"] + info[d]["provides"]:
            owner[n] = d

    # depth-first, keeping the given order where nothing forces another
    order, state = [], {}

    def visit(d, chain):
        if state.get(d) == "done":
            return
        if state.get(d) == "active":
            sys.exit("ci-plan: dependency cycle: " + " -> ".join(chain + [d]))
        state[d] = "active"
        for n in sorted(info[d]["needs"]):
            dep = owner.get(n)
            if dep and dep != d:
                visit(dep, chain + [d])
        state[d] = "done"
        order.append(d)

    for d in dirs:
        visit(d, [])
    print("\n".join(order))


if __name__ == "__main__":
    main()
