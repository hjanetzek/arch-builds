#!/usr/bin/env python3
"""Move supercollider (develop) and everything built against its plugin API, together: the
recipes of the overlay repository supercollider-dev (overlays/supercollider-dev/, docs/supercollider.md).

    tools/supercollider-bump.py [--sc REF] [--sc3-plugins REF] [--commit]
    tools/supercollider-bump.py --check

SuperCollider's develop branch still changes its plugin API (docs/supercollider.md): the plugin
recipes (PLUGINS) depend on exactly supercollider's pkgver (depends=("supercollider=$_scver"))
and are rebuilt with every supercollider commit. This script is the one way to move them:

- supercollider to REF (default: develop's head; a branch, tag or commit of
  supercollider/supercollider): _commit, pkgver <base>.r<the commit's committer time,
  UTC>.g<sha7>, pkgrel 1; base from the commit's SCVersion.txt: <major>.<minor - 1>.99.dev for
  <major>.<minor>.0-dev (3.15.0-dev: 3.14.99.dev, newer than every 3.14.x, older than any
  3.15.0*); its submodules (_novasimd, _novatt, _hidapi, _utf8proc) follow the gitlinks
- sc3-plugins to its REF (default: main's head): _commit, pkgver <base>.r<time>.g<sha7> (base:
  the recipe's, the last release tag; raise it by hand after a sc3-plugins release), its
  nova-simd gitlink, _scver; at the same commit only pkgrel + 1
- the other plugin recipes: _scver, and _novasimd/_novatt as supercollider's; pkgrel + 1
- the checksums of every changed source (downloaded, checked to unpack)
- versions only go up: an older supercollider or sc3-plugins commit fails

Nothing to do (both at their REFs, the plugins agreeing): exit 0 without changes. --commit: one
git commit for all of them; after the push, `gh workflow run supercollider-dev.yml` builds and
publishes them into the overlay, supercollider first and the plugins after it (tools/ci-plan.py
orders by depends; a push doesn't start it). --check: no network; exit 1 when a plugin recipe
doesn't name supercollider's pkgver (or its nova-simd/nova-tt commits). Needs gh (GitHub's API) and
network access (not --check). Prints "<pkgname> <old version> <new version>" per moved recipe.
"""
import argparse, importlib.util, os, re, subprocess, sys, tempfile
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
_spec = importlib.util.spec_from_file_location("recipe_move", os.path.join(HERE, "recipe-move.py"))
assert _spec and _spec.loader
mv = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(mv)

# the overlay's recipes (the main repository has Arch's supercollider 3.14.x and its own 3.14
# builds of the plugins in pkgs/engines: not moved here)
OVERLAY = os.path.join(ROOT, "overlays", "supercollider-dev")
SC = "supercollider"
SC_SLUG = "supercollider/supercollider"
SC3 = "sc3-plugins"
SC3_SLUG = "supercollider/sc3-plugins"
# every recipe that builds against supercollider's plugin API (besides sc3-plugins)
PLUGINS = ["supercollider-ptr-plugins", "supercollider-portedplugins", "mi-ugens"]
SC_SUBMODULES = {
    "external_libraries/nova-simd": "_novasimd",
    "external_libraries/nova-tt": "_novatt",
    "external_libraries/hidapi": "_hidapi",
    "external_libraries/utf8proc": "_utf8proc",
}
SC3_SUBMODULES = {"external_libraries/nova-simd": "_novasimd"}
# the variables the plugin recipes take over from supercollider's recipe (those they have)
SHARED = ["_novasimd", "_novatt"]


def note(msg):
    print(f"supercollider-bump: {msg}", file=sys.stderr)


def path(name):
    return os.path.join(OVERLAY, name, "PKGBUILD")


def var(text, name):
    m = re.search(rf"^{name}=(\S+)$", text, re.M)
    return m.group(1) if m else None


def resolve(slug, ref):
    """the commit a ref names, and its committer time (UTC, YYYYMMDDhhmmss)"""
    c = mv.gh(f"repos/{slug}/commits/{ref}")
    t = datetime.fromisoformat(c["commit"]["committer"]["date"].replace("Z", "+00:00"))
    return c["sha"], t.astimezone(timezone.utc).strftime("%Y%m%d%H%M%S")


def sc_base(sha):
    v = mv.raw(SC_SLUG, sha, "SCVersion.txt")
    get = lambda k: re.search(rf"^set\({k} \"?([^\")]*)\"?\)", v, re.M).group(1)
    major, minor, patch, tweak = (get(k) for k in ("SC_VERSION_MAJOR", "SC_VERSION_MINOR",
                                                  "SC_VERSION_PATCH", "SC_VERSION_TWEAK"))
    if patch != "0" or tweak != "-dev" or minor == "0":
        raise mv.Fail(f"{SC_SLUG} {sha[:12]}: SCVersion.txt says {major}.{minor}.{patch}{tweak}, "
                      "not <major>.<minor>.0-dev: a release? Change the recipe by hand")
    return f"{major}.{int(minor) - 1}.99.dev"


def check():
    sc = open(path(SC)).read()
    want = {"_scver": var(sc, "pkgver"), **{k: var(sc, k) for k in SHARED}}
    bad = []
    for name in [SC3] + PLUGINS:
        t = open(path(name)).read()
        if not re.search(r'^depends=\([^)]*"supercollider=\$_scver"', t, re.M):
            bad.append(f'{name}: depends lacks "supercollider=$_scver"')
        for k, v in want.items():
            have = var(t, k)
            if k == "_scver" and have != v:
                bad.append(f"{name}: _scver={have}, supercollider's pkgver is {v}")
            elif k != "_scver" and name != SC3 and have is not None and have != v:
                bad.append(f"{name}: {k}={have}, supercollider's is {v}")
    for b in bad:
        note(b)
    if bad:
        note("run tools/supercollider-bump.py (docs/supercollider.md)")
        return 1
    note(f"every plugin recipe builds against supercollider {want['_scver']}")
    return 0


def bump_rel(text, old):
    return mv.set_var(text, "pkgrel", old["pkgrel"], str(int(old["pkgrel"]) + 1))


def move(args, tmp):
    moved = []  # (pkgname, old version, new version)
    # supercollider
    p = path(SC)
    old = mv.read(p)
    text = open(p).read()
    sha, when = resolve(SC_SLUG, args.sc)
    if sha != old["commit"]:
        ver = f"{sc_base(sha)}.r{when}.g{sha[:7]}"
        if mv.rpmvercmp(ver, old["pkgver"]) <= 0:
            raise mv.Fail(f"supercollider {sha[:12]} ({ver}) isn't newer than the recipe's {old['pkgver']}")
        text = mv.set_var(text, "_commit", old["commit"], sha)
        text = mv.set_var(text, "pkgver", old["pkgver"], ver)
        text = mv.set_var(text, "pkgrel", old["pkgrel"], "1")
        text, changed = mv.move_submodules(text, SC_SLUG, sha, SC_SUBMODULES)
        for c in changed:
            note(f"supercollider: submodule {c}")
        new = mv.rehash(p, text, old, tmp)
        moved.append((SC, f"{old['pkgver']}-{old['pkgrel']}", f"{new['pkgver']}-{new['pkgrel']}"))
    sc = open(p).read()
    scver = var(sc, "pkgver")
    shared = {k: var(sc, k) for k in SHARED}

    # sc3-plugins
    p = path(SC3)
    old = mv.read(p)
    text = open(p).read()
    sha3, when3 = resolve(SC3_SLUG, args.sc3_plugins)
    changed_any = False
    if sha3 != old["commit"]:
        base = old["pkgver"].split(".r", 1)[0]
        ver = f"{base}.r{when3}.g{sha3[:7]}"
        if mv.rpmvercmp(ver, old["pkgver"]) <= 0:
            raise mv.Fail(f"sc3-plugins {sha3[:12]} ({ver}) isn't newer than the recipe's {old['pkgver']}")
        text = mv.set_var(text, "_commit", old["commit"], sha3)
        text = mv.set_var(text, "pkgver", old["pkgver"], ver)
        text = mv.set_var(text, "pkgrel", old["pkgrel"], "1")
        text, changed = mv.move_submodules(text, SC3_SLUG, sha3, SC3_SUBMODULES)
        for c in changed:
            note(f"sc3-plugins: submodule {c}")
        changed_any = True
    if var(text, "_scver") != scver:
        text = mv.set_var(text, "_scver", var(text, "_scver"), scver)
        if sha3 == old["commit"]:
            text = bump_rel(text, old)
        changed_any = True
    if changed_any:
        new = mv.rehash(p, text, old, tmp)
        moved.append((SC3, f"{old['pkgver']}-{old['pkgrel']}", f"{new['pkgver']}-{new['pkgrel']}"))

    # the other plugins
    for name in PLUGINS:
        p = path(name)
        old = mv.read(p)
        text = orig = open(p).read()
        if var(text, "_scver") != scver:
            text = mv.set_var(text, "_scver", var(text, "_scver"), scver)
        for k, v in shared.items():
            have = var(text, k)
            if have is not None and have != v:
                text = mv.set_var(text, k, have, v)
        if text == orig:
            continue
        text = bump_rel(text, old)
        new = mv.rehash(p, text, old, tmp)
        moved.append((name, f"{old['pkgver']}-{old['pkgrel']}", f"{new['pkgver']}-{new['pkgrel']}"))
    return moved, sha, sha3


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--sc", default="develop", help="supercollider ref (default develop)")
    ap.add_argument("--sc3-plugins", default="main", help="sc3-plugins ref (default main)")
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--commit", action="store_true")
    args = ap.parse_args()
    if args.check:
        return check()
    # a failure leaves every recipe as it was
    saved = {n: open(path(n)).read() for n in [SC, SC3] + PLUGINS}
    with tempfile.TemporaryDirectory() as tmp:
        try:
            moved, sha, sha3 = move(args, tmp)
        except mv.Fail as e:
            note(str(e))
            for n, text in saved.items():
                open(path(n), "w").write(text)
            return 1
    if not moved:
        note("supercollider, sc3-plugins and the plugins are at their refs already")
        return 0
    for m in moved:
        print(*m)
    if check():
        return 1
    if args.commit:
        files = [path(n) for n, _, _ in moved]
        vers = dict((n, v) for n, _, v in moved)
        head = ", ".join(f"{n} {vers[n]}" for n in (SC, SC3) if n in vers) or "plugins"
        msg = (f"supercollider-dev: {head}: supercollider develop {sha[:12]}, sc3-plugins {sha3[:12]} "
               f"(tools/supercollider-bump.py)\n\n"
               "Rebuilt against it, with the exact supercollider dependency: " +
               ", ".join(n for n, _, _ in moved if n != SC) + ".\n")
        subprocess.run(["git", "-C", ROOT, "add", "--"] + files, check=True)
        subprocess.run(["git", "-C", ROOT, "commit", "-q", "-m", msg, "--"] + files, check=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
