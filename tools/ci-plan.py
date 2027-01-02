#!/usr/bin/env python3
"""What to build, in which order (CI's plan job and publish job; works locally too).

  tools/ci-plan.py [--arch ARCH] WORD...
      Order the given recipes: each after the ones among them whose packages it depends on.
  tools/ci-plan.py --plan --arch ARCH [--db FILE] [--manifest FILE] [--sets "a b"] [--summary FILE]
      The recipes of the package sets (sets/) that have to be built for ARCH, in that order.
  tools/ci-plan.py --plan --arch ARCH --dirs "DIR..." [--db FILE] [--summary FILE]
      The recipes in DIR/*/ (an overlay repository's, overlays/<name>, docs/supercollider.md) that
      the database lacks or has at another version, in that order; no sets, no manifest.
  tools/ci-plan.py --cflags --arch ARCH PKGDIR
      The extra compiler flags of the recipe's set on ARCH (sets/*.sh CFLAGS_<arch>).
  tools/ci-plan.py --update-manifest OUT --arch ARCH [--db FILE] [--manifest FILE] PKGBASE...
      The manifest after publishing: entries for the given (just built) pkgbases, adopted entries for
      recipes published at their version without one, the others kept (but those of pkgbases with
      neither a recipe nor a package in the database: renamed or removed recipes).
  tools/ci-plan.py --unbuilt NAME...
      The given package names that no recipe builds (pkgname): tools/ci-publish.sh drops what a new
      package replaces= from the repository only then (a renamed recipe's old name, not a package
      that a -testing variant replaces).

A WORD is a package directory (pkgs/lv2/foo-lv2), a package name (foo-lv2: found under pkgs/*/),
"all" (every recipe in a set) or "default" (iteration 2's five, the smoke test). The order follows
depends, makedepends and checkdepends (names and provides) among the selected recipes. Recipes
whose arch=() has neither ARCH nor any are left out (with a note on stderr).

--plan (nura-builds' plan-packages.py, simplified; sets/README.md): per recipe of the sets for
ARCH, against the published repository database (--db: the release's arch-builds.db, its
%BASE%/%VERSION%) and the manifest published with it (--manifest: {"packages": {pkgbase:
{"version", "hash", "set"}}}):
- not published: build ("new")
- published with another version than the recipe's [epoch:]pkgver-pkgrel: build
- same version, but another recipe hash than the manifest's: build ("recipe changed"; pacman doesn't
  upgrade to the same version, so a warning says to bump pkgrel)
- a set in FORCE_AFTER builds something on ARCH: the whole set is built
- same version and no manifest entry (published before the manifest): up to date ("adopted" by the
  next publish)
The recipe hash covers every file of the recipe directory and the set's CFLAGS for ARCH.

Each PKGBUILD is sourced in bash (as makepkg does), not parsed with regexes; split packages'
package_*() depends aren't looked at (only the global arrays).
"""
import argparse
import hashlib
import json
import os
import subprocess
import sys
import tarfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT = [
    "pkgs/lv2/edrumsynth-lv2",
    "pkgs/lv2/string-machine-lv2",
    "pkgs/lv2/mdt-va-lv2",
    "pkgs/zynthian/zynthian-sys-config",
    "pkgs/lv2/amyx-usbif",
]
FIELDS = ["pkgbase", "pkgname", "epoch", "pkgver", "pkgrel", "provides", "depends", "makedepends",
          "checkdepends", "arch"]


def note(msg):
    print(f"ci-plan: {msg}", file=sys.stderr)


def recipes():
    base = os.path.join(ROOT, "pkgs")
    for group in sorted(os.listdir(base)):
        gdir = os.path.join(base, group)
        if not os.path.isdir(gdir):
            continue
        for name in sorted(os.listdir(gdir)):
            if os.path.isfile(os.path.join(gdir, name, "PKGBUILD")):
                yield f"pkgs/{group}/{name}"


def shell_vars(path, names):
    """Variables of a shell file (a set file), evaluated by bash"""
    script = '. "$1" >/dev/null 2>&1; ' + "; ".join(f'printf "%s\\0" "${{{n}:-}}"' for n in names)
    out = subprocess.run(["bash", "--noprofile", "--norc", "-c", script, "-", path],
                         check=True, capture_output=True, cwd=ROOT).stdout.decode()
    return dict(zip(names, out.split("\0")))


def read_sets():
    """[(set name, settings)] in sets/order"""
    result = []
    for s in open(os.path.join(ROOT, "sets", "order")).read().split():
        v = shell_vars(os.path.join(ROOT, "sets", f"{s}.sh"),
                       ["ARCHES", "DIRS", "PACKAGES", "FORCE_AFTER"])
        result.append((s, v))
    return result


def set_vars(setname, arch):
    return shell_vars(os.path.join(ROOT, "sets", f"{setname}.sh"),
                      [f"EXCLUDE_{arch}", f"CFLAGS_{arch}"])


def set_members():
    """recipe directory -> set name (the first set that lists it), in set order"""
    members = {}
    all_recipes = list(recipes())
    for s, v in read_sets():
        for d in v["DIRS"].split():
            d = d.rstrip("/")
            for r in all_recipes:
                if r.startswith(d + "/"):
                    members.setdefault(r, s)
        for name in v["PACKAGES"].split():
            for r in all_recipes:
                if os.path.basename(r) == name:
                    members.setdefault(r, s)
    return members


def resolve(word):
    if word == "all":
        return list(set_members())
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
    one = lambda f: info[f][0] if info[f] else ""
    info["base"] = one("pkgbase") or info["pkgname"][0]
    epoch = one("epoch")
    info["version"] = (f"{epoch}:" if epoch and epoch != "0" else "") + \
        f'{one("pkgver")}-{one("pkgrel")}'
    return info


def arch_ok(info, arch):
    return arch in info["arch"] or "any" in info["arch"]


def order(dirs, info):
    """depth-first, keeping the given order where nothing forces another"""
    owner = {}
    # a package's own name wins over another recipe's provides (zynthian-ui-testing provides
    # zynthian-ui: what depends on zynthian-ui is built after zynthian-ui)
    for d in dirs:
        for n in info[d]["provides"]:
            owner.setdefault(n, d)
    for d in dirs:
        for n in info[d]["pkgname"]:
            owner[n] = d
    result, state = [], {}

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
        result.append(d)

    for d in dirs:
        visit(d, [])
    return result


def recipe_hash(pkgdir, cflags):
    """Hash of a recipe directory (every file, by relative path and content) and its set's CFLAGS"""
    path = os.path.join(ROOT, pkgdir)
    h = hashlib.sha256()
    for root, dirs, files in os.walk(path):
        dirs[:] = sorted(d for d in dirs if d not in (".git", "src", "pkg"))
        for f in sorted(files):
            if f.endswith((".pkg.tar.zst", ".log")):
                continue
            p = os.path.join(root, f)
            h.update(os.path.relpath(p, path).encode() + b"\0")
            with open(p, "rb") as fh:
                h.update(hashlib.sha256(fh.read()).digest())
    if cflags:
        h.update(b"\0cflags: " + cflags.encode())
    return h.hexdigest()[:16]


def read_db(path):
    """pkgbase -> version of a pacman repository database (a tar archive of <pkg>/desc files)"""
    published = {}
    if not path or not os.path.exists(path):
        return published
    with tarfile.open(path) as t:
        for m in t.getmembers():
            if not m.name.endswith("/desc"):
                continue
            fields, key = {}, None
            for line in t.extractfile(m).read().decode().splitlines():
                if line.startswith("%") and line.endswith("%"):
                    key = line.strip("%")
                elif line and key and key not in fields:
                    fields[key] = line
            base = fields.get("BASE") or fields.get("NAME")
            if base:
                published[base] = fields.get("VERSION")
    return published


def read_manifest(path):
    if not path or not os.path.exists(path):
        return {}
    with open(path) as f:
        return json.load(f).get("packages", {})


def plan_dirs(args):
    """--plan --dirs: an overlay's recipes against its database (versions only: an overlay has no
    manifest, a changed recipe needs a new version anyway, pacman wouldn't take it otherwise)"""
    published = read_db(args.db)
    todo, reasons, info = [], {}, {}
    for top in args.dirs.split():
        top = top.rstrip("/")
        for name in sorted(os.listdir(os.path.join(ROOT, top))):
            d = f"{top}/{name}"
            if not os.path.isfile(os.path.join(ROOT, d, "PKGBUILD")):
                continue
            i = info[d] = read(d)
            if not arch_ok(i, args.arch):
                continue
            pub = published.get(i["base"])
            if pub == i["version"]:
                continue
            todo.append(d)
            reasons[d] = "new" if pub is None else f"{pub} -> {i['version']}"
    result = order(todo, info)
    for d in result:
        note(f"{args.arch}: {d} ({reasons[d]})")
    if not result:
        note(f"{args.arch}: nothing to build")
    if args.summary:
        with open(args.summary, "a") as f:
            f.write(f"### plan {args.arch} ({args.dirs})\n\n")
            f.write("".join(f"- {d}: {reasons[d]}\n" for d in result) or "nothing to build\n")
            f.write("\n")
    if result:
        print("\n".join(result))


def plan(args):
    if args.dirs:
        return plan_dirs(args)
    published = read_db(args.db)
    manifest = read_manifest(args.manifest)
    members = set_members()
    wanted = args.sets.split() if args.sets else None
    todo, reasons, building_sets, info = [], {}, set(), {}
    for s, v in read_sets():
        if wanted and s not in wanted:
            continue
        if args.arch not in v["ARCHES"].split():
            continue
        sv = set_vars(s, args.arch)
        exclude = set(sv[f"EXCLUDE_{args.arch}"].split())
        forced_by = [f for f in v["FORCE_AFTER"].split() if f in building_sets]
        for d in [r for r, rs in members.items() if rs == s]:
            if os.path.basename(d) in exclude:
                continue
            i = info[d] = read(d)
            if not arch_ok(i, args.arch):
                continue
            h = recipe_hash(d, sv[f"CFLAGS_{args.arch}"])
            pub, known = published.get(i["base"]), manifest.get(i["base"])
            if forced_by:
                reason = f"after {' '.join(forced_by)}"
            elif pub is None:
                reason = "new"
            elif pub != i["version"]:
                reason = f"{pub} -> {i['version']}"
            elif known is not None and known.get("hash") != h:
                reason = "recipe changed"
                print(f"::warning::{d}: recipe changed at the published version {pub} ({args.arch}): "
                      "bump pkgrel, pacman doesn't upgrade to the same version", file=sys.stderr)
            else:
                continue
            todo.append(d)
            reasons[d] = reason
            building_sets.add(s)
    result = order(todo, info)
    for d in result:
        note(f"{args.arch}: {d} ({reasons[d]})")
    if not result:
        note(f"{args.arch}: nothing to build")
    if args.summary:
        with open(args.summary, "a") as f:
            f.write(f"### plan {args.arch}\n\n")
            f.write("".join(f"- {d}: {reasons[d]}\n" for d in result) or "nothing to build\n")
            f.write("\n")
    if result:
        print("\n".join(result))


def update_manifest(args):
    published = read_db(args.db)
    manifest = read_manifest(args.manifest)
    built = set(args.words)
    members = set_members()
    for d in recipes():
        i = read(d)
        if i["base"] not in built and (i["base"] in manifest or
                                       published.get(i["base"]) != i["version"]):
            continue
        s = members.get(d, "")
        cflags = set_vars(s, args.arch)[f"CFLAGS_{args.arch}"] if s else ""
        manifest[i["base"]] = {"version": i["version"], "hash": recipe_hash(d, cflags), "set": s}
        if i["base"] not in built:
            note(f"{args.arch}: adopted {i['base']} {i['version']}")
    bases = {read(d)["base"] for d in recipes()}
    for base in [b for b in manifest if b not in bases and b not in published]:
        note(f"{args.arch}: {base} has no recipe and isn't published: out of the manifest")
        del manifest[base]
    with open(args.update_manifest, "w") as f:
        json.dump({"arch": args.arch, "packages": dict(sorted(manifest.items()))}, f, indent=1)
        f.write("\n")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--arch")
    ap.add_argument("--plan", action="store_true")
    ap.add_argument("--cflags", action="store_true")
    ap.add_argument("--update-manifest", metavar="OUT")
    ap.add_argument("--unbuilt", action="store_true")
    ap.add_argument("--db")
    ap.add_argument("--manifest")
    ap.add_argument("--sets")
    ap.add_argument("--dirs")
    ap.add_argument("--summary")
    ap.add_argument("words", nargs="*")
    args = ap.parse_args()

    if args.plan:
        if not args.arch:
            sys.exit("ci-plan: --plan needs --arch")
        return plan(args)
    if args.cflags:
        (d,) = [resolve(w)[0] for w in args.words]
        s = set_members().get(d)
        print(set_vars(s, args.arch)[f"CFLAGS_{args.arch}"] if s else "")
        return
    if args.unbuilt:
        names = {n for d in recipes() for n in read(d)["pkgname"]}
        print("\n".join(w for w in args.words if w not in names))
        return
    if args.update_manifest:
        if not args.arch:
            sys.exit("ci-plan: --update-manifest needs --arch")
        return update_manifest(args)
    if not args.words:
        ap.error("no recipes given")

    dirs = []
    for w in args.words:
        for d in resolve(w):
            if d not in dirs:
                dirs.append(d)
    info = {d: read(d) for d in dirs}
    if args.arch:
        for d in list(dirs):
            if not arch_ok(info[d], args.arch):
                note(f"{d}: not for {args.arch}")
                dirs.remove(d)
    print("\n".join(order(dirs, info)))


if __name__ == "__main__":
    main()
