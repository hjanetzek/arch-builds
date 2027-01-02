#!/usr/bin/env python3
"""The recipes of norns-community-scripts and norns-community-mods from norns-ease's manifest.

The same file is nura-builds' scripts/norns-community-recipes.py (APKBUILDs in
aports/engines/norns-community-*) and arch-builds' tools/norns-community-recipes.py (PKGBUILDs in
pkgs/zynthian/norns-community-*): keep the copies alike.

    norns-community-recipes.py [--ref REF] [--if-moved] [--check] [--commit] [--via TEXT] [--cache DIR]

Reads linux/community/bundles.json of hjanetzek/norns-ease at the last commit that changed it or
its patches up to REF (default main; made by its bundles.py: the norns community catalog's MIT/GPL projects that
need nothing built) and writes both recipes:

- one source per entry: GitHub's archive at its commit (<folder>-<sha>.tar.gz), and its git
  submodules (GitHub-hosted, recursively) at the gitlinks, as nura-builds'
  tools/gh-submodule-sources.py finds them; no git clones at build time
- the entry's patches: the manifest's "patches" (norns-ease's linux/community/patches/<folder>/
  NN-<fix>.patch at the manifest commit), all from one more source, norns-ease's archive at the
  manifest commit (norns-ease-<sha>.tar.gz; not one download per patch: raw.githubusercontent.com
  answered one of ~90 with a 503 on 2026-12-29), applied from "$srcdir"/norns-ease-<sha>/ in the
  manifest's order with -p1 inside the entry's tree, checked here to apply; a listed patch that
  isn't in the archive is an error. The entry's "fixes" are informational (a name the manifest's "fixes"
  doesn't describe: a warning); "engines_from" too (shown in the recipe's list)
- prepare(): submodules into place, the manifest's "strip" files removed (the ARM lib/cjson.so:
  norns has cjson built in), the patches; package(): each tree minus .git* and CI files to
  /usr/share/norns/{scripts,mods}/<folder>, its license_files to /usr/share/licenses/<pkg>/<folder>/
- pkgver <norns-ease update/version.txt>_p<the manifest commit's committer time, UTC> (recipe-move.py's
  p-time scheme, as the norns recipe); the same pkgver with other content (patches, this script):
  pkgrel + 1
- sha512sums: of the downloaded archives (each downloaded once, kept in --cache, default
  ${XDG_CACHE_HOME:-~/.cache}/norns-community-recipes); sums the recipe already has for a file name
  (the name carries the commit) are reused, so a re-run downloads only new archives (and the
  patched entries' archives, to check the patches)
- every archive is checked: it unpacks, has no ELF file but the strip ones, no git-lfs pointers

--if-moved: nothing to do when both recipes are at the manifest commit already (norns-release.yml);
a manifest commit older than the recipes' is never moved to (unless --force).
--check: write nothing, exit 1 when a recipe isn't what this would write (stale or edited by hand).
--commit: one git commit for both recipes ("norns-community-scripts, norns-community-mods <ver>:
norns-ease <sha12>'s manifest[ (VIA)]"). Prints "<pkgname> <old version> <new version>" per changed
recipe on stdout, notes on stderr. Needs gh (GitHub's API; GH_TOKEN in CI) and network access.
"""
import argparse, hashlib, json, os, re, subprocess, sys, tarfile, textwrap, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SRC = "hjanetzek/norns-ease"
MANIFEST = "linux/community/bundles.json"
APK = os.path.isdir(os.path.join(ROOT, "aports"))
RECIPES = os.path.join(ROOT, "aports/engines" if APK else "pkgs/zynthian")
KIND = "APKBUILD" if APK else "PKGBUILD"
BUNDLES = {"scripts": "norns-community-scripts", "mods": "norns-community-mods"}
# the SPDX ids a bundle's entries may carry, in the order its license field lists them: the
# manifest's top-level "licenses" (norns-ease, since 2026-12-29); this list only for older manifests
LICENSE_ORDER = ["MIT", "GPL-3.0-or-later", "GPL-2.0-or-later", "Apache-2.0", "Unlicense", "CC0-1.0"]
HEX40 = re.compile(r"^[0-9a-f]{40}$")
CHECK_MARK = "norns-community check: class library compiled"
COMMUNITY = "linux/community"  # the manifest's "patches" are relative to it


def note(msg):
    print(msg, file=sys.stderr)


def gh(path, jq=None, missing_ok=False):
    cmd = ["gh", "api", path] + (["--jq", jq] if jq else [])
    for attempt in range(3):
        p = subprocess.run(cmd, capture_output=True, text=True)
        if not p.returncode:
            return p.stdout.strip() if jq else json.loads(p.stdout)
        if missing_ok and "404" in p.stderr:
            return None
    sys.exit(f"gh api {path}: {p.stderr.strip()}")


def file_at(slug, sha, path, missing_ok=False):
    import base64
    data = gh(f"repos/{slug}/contents/{path}?ref={sha}", missing_ok=missing_ok)
    if data is None:
        return None
    return base64.b64decode(data["content"]).decode()


# --- git submodules (as nura-builds' tools/gh-submodule-sources.py) ---------------------------

def gitmodules(slug, sha):
    text = file_at(slug, sha, ".gitmodules", missing_ok=True)
    mods, cur = [], None
    for line in (text or "").splitlines():
        line = line.strip()
        if line.startswith("[submodule"):
            cur = {}
            mods.append(cur)
        elif cur is not None and "=" in line:
            k, v = (s.strip() for s in line.split("=", 1))
            cur[k] = v
    return mods


def gh_repo(url):
    m = re.match(r"(?:https?://|git@)github\.com[/:]([^/]+/[^/]+?)(?:\.git)?/?$", url)
    return m.group(1) if m else None


def submodules(slug, sha, prefix="", out=None):
    """[(path, slug, sha)], outer ones first"""
    out = [] if out is None else out
    for mod in gitmodules(slug, sha):
        path = mod["path"].strip("/")
        entry = gh(f"repos/{slug}/contents/{path}?ref={sha}", missing_ok=True)
        sub = gh_repo(mod.get("url", ""))
        if mod.get("url", "").startswith("../"):  # relative to the superproject's URL
            sub = os.path.normpath(os.path.join(slug, mod["url"])).removesuffix(".git")
        subsha = entry.get("sha") if isinstance(entry, dict) and entry.get("type") == "submodule" else None
        if not subsha:
            note(f"# {slug}: {prefix}{path}: no gitlink at {sha[:12]} (left out)")
            continue
        if not sub:
            sys.exit(f"{slug}: {prefix}{path}: not a GitHub submodule ({mod.get('url')})")
        out.append((prefix + path, sub, subsha))
        submodules(sub, subsha, prefix + path + "/", out)
    return out


# --- downloads ---------------------------------------------------------------------------------

def download(url, dest):
    if os.path.exists(dest):
        return dest
    tmp = dest + ".part"
    for attempt in range(4):
        try:
            with urllib.request.urlopen(url, timeout=600) as r, open(tmp, "wb") as o:
                while b := r.read(1 << 20):
                    o.write(b)
            break
        except OSError as e:
            if attempt == 3:
                sys.exit(f"download {url}: {e}")
    os.rename(tmp, dest)
    return dest


def sha512(path):
    h = hashlib.sha512()
    with open(path, "rb") as i:
        while b := i.read(1 << 20):
            h.update(b)
    return h.hexdigest()


def inspect(path):
    """(top directory, [ELF files], [git-lfs pointers], size unpacked) of a GitHub archive"""
    tops, elf, lfs, size = set(), [], [], 0
    with tarfile.open(path) as t:
        for m in t:
            if m.name == "pax_global_header":
                continue
            top, _, rel = m.name.partition("/")
            tops.add(top)
            if not m.isfile() or not rel:
                continue
            size += m.size
            head = t.extractfile(m).read(64)
            if head.startswith(b"\x7fELF"):
                elf.append(rel)
            elif head.startswith(b"version https://git-lfs.github.com/spec/"):
                lfs.append(rel)
    if len(tops) != 1:
        sys.exit(f"{path}: not one top directory ({sorted(tops)[:4]})")
    return tops.pop(), elf, lfs, size


# --- the recipes -------------------------------------------------------------------------------

def read_recipe(path):
    """{pkgver, pkgrel, sums: {file: sha512}, text} of the committed recipe, or None"""
    if not os.path.exists(path):
        return None
    text = open(path).read()
    v = dict(re.findall(r"^(pkgver|pkgrel|_manifest)=(\S+)$", text, re.M))
    sums = {}
    m = re.search(r"^sha512sums=[\"(](.*?)[\")]$", text, re.M | re.S)
    if m and APK:
        for line in m.group(1).split("\n"):
            if line.strip():
                s, f = line.split()
                sums[f] = s
    elif m:
        vals = re.findall(r"'([0-9a-f]{128})'", m.group(1))
        # PKGBUILD: the sums follow source=() in order; matched by order below in sources()
        v["sum_list"] = vals
    v["sums"] = sums
    v["text"] = text
    return v


def pkgbuild_sources(text):
    m = re.search(r"^source=\((.*?)\)$", text, re.M | re.S)
    out = []
    for s in re.findall(r'"([^"]+)"', m.group(1) if m else ""):
        out.append(s.split("::")[0].rsplit("/", 1)[-1])
    return out


def license_of(entries):
    have = {e["license"] for e in entries}
    unknown = have - set(LICENSE_ORDER)
    if unknown:
        sys.exit(f"licences not in the manifest's \"licenses\": {sorted(unknown)}")
    return " AND ".join(l for l in LICENSE_ORDER if l in have)


def sh_quote_ok(s):
    if not re.fullmatch(r"[A-Za-z0-9._/+@-]+", s):
        sys.exit(f"a path this script won't put in a recipe unquoted: {s!r}")
    return s


def generate(kind, entries, manifest, info, pkgrel, srcs, fixes_doc, nease):
    """the recipe's text. srcs: [(name, url, sha512)]; info[folder] = {top, subs, strip, ...};
    nease: the top directory of norns-ease's archive when there are patches"""
    pkg = BUNDLES[kind]
    dest = f"/usr/share/norns/{kind}"
    lic = license_of(entries)
    L = []
    L.append("# Maintainer: arch-builds <https://github.com/hjanetzek/arch-builds>" if not APK else
             "# Contributor: Hannes Janetzek <hannes.janetzek@gmail.com>")
    L.append(f"# GENERATED by {'scripts' if APK else 'tools'}/norns-community-recipes.py from norns-ease's")
    L.append(f"# {MANIFEST}: don't edit, change the script or the patches and run it.")
    L.append(f"# The norns community {kind} norns-ease's manifest bundles (its bundles.py: MIT/GPL projects of")
    L.append("# the norns community catalog that need nothing built), each at its commit in")
    L.append(f"# {dest}/<folder>; norns-run links them into dust/code. Data only: depends on norns.")
    L.append("# Licence texts: /usr/share/licenses/$pkgname/<folder>/. Not in it: each project's .git* and CI")
    L.append("# files, and the manifest's strip files (the 32-bit ARM lib/cjson.so many ship: norns has cjson")
    L.append("# built in, and abuild refuses ELF files in a noarch package).")
    L.append(f"# Off-norns fixes: norns-ease's {COMMUNITY}/patches/<folder>/NN-<fix>.patch, the manifest's")
    L.append("# \"patches\" per entry (from norns-ease's archive at the manifest commit, applied in that order);")
    L.append("# its fixes:")
    for f, d in fixes_doc.items():
        L += textwrap.wrap(f"{f}: {d}", 98, initial_indent="#   ", subsequent_indent="#     ")
    L.append(f"# Update: {'scripts' if APK else 'tools'}/norns-community-recipes.py --commit [--ref <norns-ease commit>]")
    L.append("# (norns-release.yml runs it with --if-moved for each norns-ease commit it gets).")
    L.append(f"# {len(entries)} {kind}:")
    for e in entries:
        ef = e.get("engines_from")  # informational: the bundled project whose engine it uses
        ef = ", ".join(ef) if isinstance(ef, list) else ef
        fx = ", ".join(e.get("fixes", []))
        L.append(f"#   {e['folder']}  {gh_repo(e['url'])}  {e['license']}" + (f"  (engine of {ef})" if ef else "")
                 + (f"  [{fx}]" if fx else ""))
    L.append(f"pkgname={pkg}")
    L.append(f"pkgver={manifest['pkgver']}")
    L.append(f"pkgrel={pkgrel}")
    L.append(f"_manifest={manifest['sha']}")
    desc = (f"norns community {kind}: {len(entries)} MIT/GPL {kind} from the norns community catalog")
    if APK:
        L.append(f'pkgdesc="{desc}"')
        L.append('url="https://github.com/monome/norns-community"')
        L.append('arch="noarch"')
        L.append(f'license="{lic}"')
        L.append('depends="norns"')
        L.append('checkdepends="norns supercollider sc3-plugins supercollider-portedplugins mi-ugens" # pmbootstrap: depends aren\'t installed for check()')
        L.append('source="')
        L += [f"\t{n}::{u}" if u else f"\t{n}" for n, u, _ in srcs]
        L.append('\t"')
        L.append('builddir="$srcdir"')
    else:
        L.append(f'pkgdesc="{desc}"')
        L.append("arch=('any')")
        L.append('url="https://github.com/monome/norns-community"')
        L.append(f"license=('{lic}')")
        L.append("depends=('norns')")
        L.append("checkdepends=('norns' 'supercollider' 'sc3-plugins' 'supercollider-portedplugins' 'mi-ugens')")
        L.append("# data: nothing to strip; purge would drop *.pod files anywhere")
        L.append("options=('!strip' '!debug' '!purge')")
        L.append("source=(" + "\n        ".join(f'"{n}::{u}"' if u else f'"{n}"' for n, u, _ in srcs) + ")")
        L.append("sha512sums=(" + "\n            ".join(f"'{s}'" for _, _, s in srcs) + ")")
    L.append("")
    L.append("# _sub TREE PATH FROM: a git submodule's archive into its place (copied: archives may be shared)")
    L.append("_sub() {")
    L.append('\trm -rf "${srcdir:?}/$1/$2"')
    L.append('\tmkdir -p "$srcdir/$1/$2"')
    L.append('\tcp -a "$srcdir/$3"/. "$srcdir/$1/$2"/')
    L.append("}")
    L.append("")
    L.append("# _put FOLDER TREE LICENSE_FILE...: a tree to its folder, minus git and CI files, and its licences")
    L.append("_put() {")
    L.append(f'\tlocal t="$srcdir/$2" d="$pkgdir{dest}/$1" l="$pkgdir/usr/share/licenses/$pkgname/$1"')
    L.append("\tshift 2")
    L.append('\tmkdir -p "$d"')
    L.append('\tcp -a "$t"/. "$d"/')
    L.append('\tfind "$d" -depth \\( -name .git -o -name .github -o -name .gitignore -o -name .gitmodules \\')
    L.append('\t\t-o -name .gitattributes -o -name .travis.yml -o -name .gitlab-ci.yml -o -name .circleci \\')
    L.append('\t\t-o -name .DS_Store \\) -exec rm -rf {} +')
    L.append('\tfor x; do install -Dm644 "$t/$x" "$l/$x"; done')
    L.append("}")
    L.append("")
    L.append("prepare() {")
    L.append('\tcd "$srcdir"')
    if nease:  # the patches: norns-ease's archive at the manifest commit
        L.append(f'\tlocal p="$srcdir"/{sh_quote_ok(nease)}/{COMMUNITY}')
    for e in entries:
        i = info[e["folder"]]
        for path, top in i["subs"]:
            L.append(f"\t_sub {sh_quote_ok(i['top'])} {sh_quote_ok(path)} {sh_quote_ok(top)}")
        for s in e.get("strip", []):
            L.append(f"\trm {sh_quote_ok(i['top'])}/{sh_quote_ok(s)}")
        for p in i["patches"]:
            L.append(f'\tpatch -d {i["top"]} -p1 -i "$p"/{sh_quote_ok(p)}')
    L.append("}")
    L.append("")
    other = "/usr/share/norns/" + ("mods" if kind == "scripts" else "scripts")
    L.append("# every bundled .sc file compiled together with norns' classes (sc/core, sc/engines) and the")
    L.append("# plugins' (the system's Extensions), as sclang compiles all of dust on a norns: one file it")
    L.append(f"# rejects breaks every norns' SuperCollider (with the installed {other} when there is one)")
    L.append("check() {")
    L.append('\tlocal c="$srcdir"/sccheck d n')
    L.append('\trm -rf "$c"')
    L.append('\tmkdir -p "$c"/home "$c"/ext')
    L.append("\t# it only compiles: no StartUp actions (norns' Crone and some scripts boot a server there)")
    L.append('\tcat > "$c"/ext/NornsCommunityCheck.sc <<-EOF')
    L.append("\t\t+ StartUp {")
    L.append('\t\t\t*run { "norns-community check: StartUp actions skipped".postln }')
    L.append("\t\t}")
    L.append("\tEOF")
    L.append("\t{")
    L.append('\t\techo "includePaths:"')
    L.append('\t\techo "  - $c/ext"')
    L.append(f"\t\tfor d in /usr/share/norns/sc/core /usr/share/norns/sc/engines {other}; do")
    L.append('\t\t\t[ ! -d "$d" ] || echo "  - $d"')
    L.append("\t\tdone")
    L.append("\t\tfor d in \\")
    for e in entries:
        L.append(f"\t\t\t{info[e['folder']]['top']} \\")
    L.append("\t\t\t; do")
    L.append('\t\t\techo "  - $srcdir/$d"')
    L.append("\t\tdone")
    L.append('\t\techo "excludeDefaultPaths: false"')
    L.append('\t} > "$c"/sclang_conf.yaml')
    L.append(f"\techo '\"{CHECK_MARK}\".postln; 0.exit;' > \"$c\"/check.scd")
    L.append("\t# shellcheck disable=SC2046 # the directories, one per line")
    L.append("\tn=$(find $(sed -n '/\\/ext$/d; s/^  - //p' \"$c\"/sclang_conf.yaml) -name '*.sc' | wc -l)")
    L.append('\techo "norns-community check: sclang on $n .sc files"')
    L.append("\t# a language port of its own (-u); stopped once the marker (or the failed compile) is in its")
    L.append("\t# log, should it not exit")
    L.append('\tHOME="$c"/home XDG_CONFIG_HOME="$c"/home XDG_DATA_HOME="$c"/home QT_QPA_PLATFORM=offscreen \\')
    L.append('\t\tsclang -u 57999 -l "$c"/sclang_conf.yaml "$c"/check.scd < /dev/null > "$c"/log 2>&1 &')
    L.append("\tp=$!")
    L.append("\tn=0")
    L.append('\twhile kill -0 $p 2>/dev/null && [ $n -lt 600 ]; do')
    L.append(f"\t\tif grep -qF '{CHECK_MARK}' \"$c\"/log || grep -q 'ERROR: Library has not been compiled' \"$c\"/log; then")
    L.append("\t\t\tsleep 2")
    L.append("\t\t\tbreak")
    L.append("\t\tfi")
    L.append("\t\tsleep 1")
    L.append("\t\tn=$((n + 1))")
    L.append("\tdone")
    L.append("\tkill $p 2>/dev/null || true")
    L.append("\twait $p 2>/dev/null || true")
    L.append('\t# sclang only warns about a comment open at the end of a file (lissadron), but it breaks norns:')
    L.append('\t# "Open ended" (3.14), "Unclosed string." (3.15\'s lexer, comments too). 3.15\'s compiler prints')
    L.append('\t# "Error:" boxes that still compile, each followed by "From version 3.16.0 onwards the preceding')
    L.append('\t# error will be a compilation failure" (duplicate identifiers: splnkr, Eastwind): a warning here')
    L.append('\tgrep -E "ERROR|Error:|Open ended|Unclosed|From version|norns-community check" "$c"/log || true')
    L.append(f"\tif grep -qE 'ERROR|Open ended|Unclosed' \"$c\"/log || ! grep -qF '{CHECK_MARK}' \"$c\"/log; then")
    L.append('\t\ttail -n 60 "$c"/log')
    L.append('\t\treturn 1')
    L.append("\tfi")
    L.append("\tn=$(grep -c 'From version .* onwards the preceding error will be a compilation failure' \"$c\"/log || true)")
    L.append('\t[ "$n" = 0 ] || echo "norns-community check: WARNING: $n error(s) above that a later SuperCollider (3.16) rejects"')
    L.append("}")
    L.append("")
    L.append("package() {")
    for e in entries:
        lf = " ".join(sh_quote_ok(x) for x in e["license_files"])
        L.append(f"\t_put {sh_quote_ok(e['folder'])} {sh_quote_ok(info[e['folder']]['top'])} {lf}")
    L.append('\t# the archives\' modes as they are, readable for all')
    L.append(f'\tchmod -R u=rwX,go=rX "$pkgdir{dest}"')
    L.append("}")
    if APK:
        L.append("")
        L.append('sha512sums="')
        L += [f"{s}  {n}" for n, _, s in srcs]
        L.append('"')
    return "\n".join(L) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--ref", default="main")
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--commit", action="store_true")
    ap.add_argument("--via", default="")
    ap.add_argument("--if-moved", action="store_true")
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--cache", default=os.path.join(os.environ.get("XDG_CACHE_HOME") or
                                                    os.path.expanduser("~/.cache"), "norns-community-recipes"))
    a = ap.parse_args()
    os.makedirs(a.cache, exist_ok=True)

    ref = gh(f"repos/{SRC}/commits/{a.ref}", ".sha")
    # the manifest commit: the last one up to REF that changed bundles.json or the patches
    sha = gh(f"repos/{SRC}/commits?sha={ref}&path={MANIFEST}&per_page=1", ".[0].sha")
    if not HEX40.match(sha or ""):
        sys.exit(f"{SRC} {ref[:12]}: no commit with {MANIFEST}")
    psha = gh(f"repos/{SRC}/commits?sha={ref}&path={COMMUNITY}/patches&per_page=1", ".[0].sha")
    if HEX40.match(psha or "") and psha != sha and \
            gh(f"repos/{SRC}/compare/{sha}...{psha}", ".status") == "ahead":
        sha = psha
    date = gh(f"repos/{SRC}/commits/{sha}", ".commit.committer.date")
    base = file_at(SRC, sha, "update/version.txt").strip()
    if not re.fullmatch(r"\d[\d.]*", base) or not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", date):
        sys.exit(f"{SRC} {sha[:12]}: version {base!r}, date {date!r}")
    manifest = {"sha": sha, "pkgver": f"{base}_p{re.sub(r'[^0-9]', '', date)}"}
    data = json.loads(file_at(SRC, sha, MANIFEST))
    lic = data.get("licenses")
    if lic is not None:
        if not (isinstance(lic, list) and lic and all(isinstance(x, str) and x for x in lic)):
            sys.exit(f"{MANIFEST}: \"licenses\" isn't a list of SPDX ids: {lic!r}")
        LICENSE_ORDER[:] = lic
    else:
        note(f"{MANIFEST} has no \"licenses\": the script's own list")
    note(f"{SRC} {ref[:12]}: manifest of {sha[:12]} ({date}), pkgver {manifest['pkgver']}: "
         f"{len(data['scripts'])} scripts, {len(data['mods'])} mods")

    olds = {k: read_recipe(os.path.join(RECIPES, p, KIND)) for k, p in BUNDLES.items()}
    have = {o.get("_manifest") for o in olds.values() if o}
    if a.if_moved and not a.check and have == {sha} and all(olds.values()):
        note(f"the recipes are at {sha[:12]}'s manifest: nothing to do")
        return 0
    for h in sorted(have - {sha, None}):  # versions only go up: no moving back to an older manifest
        status = gh(f"repos/{SRC}/compare/{h}...{sha}", ".status")
        if status not in ("ahead", "diverged") and not a.check and not a.force:
            note(f"the recipes' manifest {h[:12]} is newer than {sha[:12]}'s ({status}): nothing to do (--force)")
            return 0

    # the patches' source: norns-ease's archive at the manifest commit, {path below its top: bytes}
    # of the patch files in it
    nname = f"norns-ease-{sha}.tar.gz"
    nurl = f"https://github.com/{SRC}/archive/{sha}.tar.gz"
    nfp = download(nurl, os.path.join(a.cache, nname))
    nsum, nfiles, ntops = sha512(nfp), {}, set()
    with tarfile.open(nfp) as t:
        for m in t:
            if m.name == "pax_global_header":
                continue
            top, _, rel = m.name.partition("/")
            ntops.add(top)
            if m.isfile() and rel.startswith(f"{COMMUNITY}/patches/") and rel.endswith(".patch"):
                nfiles[rel] = t.extractfile(m).read()
    if len(ntops) != 1:
        sys.exit(f"{nname}: not one top directory ({sorted(ntops)[:4]})")
    nease = ntops.pop()
    note(f"{nname}: {os.path.getsize(nfp) / 2**20:.1f} MiB, {len(nfiles)} patch files, top {nease}")

    changed, failed = [], False
    for kind, pkg in BUNDLES.items():
        entries = data[kind]
        rdir = os.path.join(RECIPES, pkg)
        path = os.path.join(rdir, KIND)
        old = olds[kind]
        known = dict(old["sums"]) if old else {}
        if old and not APK:
            known = dict(zip(pkgbuild_sources(old["text"]), old.get("sum_list", [])))
        srcs, seen, info, unpacked, npatch = [], {}, {}, 0, 0
        for e in entries:
            f, c = e["folder"], e["commit"]
            unknown = [x for x in e.get("fixes", []) if x not in data.get("fixes", {})]
            if unknown:  # informational only
                note(f"::warning::{f}: fixes the manifest doesn't describe: {unknown}")
            if not HEX40.match(c):
                sys.exit(f"{f}: commit {c!r}")
            slug = gh_repo(e["url"])
            if not slug:
                sys.exit(f"{f}: not a GitHub URL: {e['url']}")
            # its patches: in norns-ease's archive at the manifest commit, under linux/community
            mine = []
            for rel in e.get("patches", []):
                if not re.fullmatch(r"patches/[^/]+/[A-Za-z0-9._-]+\.patch", rel):
                    sys.exit(f"{f}: patch path {rel!r}")
                if f"{COMMUNITY}/{rel}" not in nfiles:
                    sys.exit(f"{f}: its patch {COMMUNITY}/{rel} isn't in {nname} (the manifest lists it)")
                mine.append(rel)
            arch = [(f"{f}-{c}.tar.gz", f"https://github.com/{slug}/archive/{c}.tar.gz", "", [])]
            for spath, sslug, ssha in submodules(slug, c):
                name = f"{sslug.split('/')[1]}-{ssha}.tar.gz"
                arch.append((name, f"https://github.com/{sslug}/archive/{ssha}.tar.gz", spath, []))
            i = {"subs": [], "patches": mine}
            for n, (name, url, spath, _) in enumerate(arch):
                fp = download(url, os.path.join(a.cache, name))
                top, elf, lfs, size = inspect(fp)
                s = sha512(fp)
                if name in known and known[name] != s:
                    sys.exit(f"{name}: sha512 differs from the recipe's (GitHub's archive changed?)")
                unpacked += size
                bad = [x for x in elf if (spath + "/" + x if spath else x) not in e.get("strip", [])]
                if bad:
                    sys.exit(f"{f}: ELF files not in the manifest's strip: {bad}")
                if lfs:
                    sys.exit(f"{f}: git-lfs pointers instead of files: {lfs[:3]}")
                if n == 0:
                    i["top"] = top
                else:
                    i["subs"].append((spath, top))
                if name in seen and seen[name] != url:
                    sys.exit(f"{name}: two sources of that name")
                if name in seen and n == 0:
                    sys.exit(f"{f}: its archive {name} is another source's too")
                if name not in seen:
                    seen[name] = url
                    srcs.append((name, url, s))
            info[f] = i
            if mine:  # the patches apply (on the tree with its submodules and strips)
                npatch += len(mine)
                check_patches(a.cache, f, arch, e, mine, nfiles)
        if npatch:  # one source for all the patches
            if nname in seen:
                sys.exit(f"{nname}: two sources of that name")
            if nname in known and known[nname] != nsum:
                sys.exit(f"{nname}: sha512 differs from the recipe's (GitHub's archive changed?)")
            srcs.append((nname, nurl, nsum))
        tops = [info[e["folder"]]["top"] for e in entries] + ([nease] if npatch else [])
        if len(set(tops)) != len(tops):
            sys.exit(f"{pkg}: two entries unpack to the same directory")
        note(f"{pkg}: {len(entries)} {kind}, {len(srcs)} sources, {unpacked / 2**20:.0f} MiB unpacked")

        pkgrel = "0" if APK else "1"
        if old and old.get("pkgver") == manifest["pkgver"]:
            pkgrel = old["pkgrel"]
        text = generate(kind, entries, manifest, info, pkgrel, srcs, data.get("fixes", {}), nease if npatch else None)
        if old and text == old["text"]:
            note(f"{pkg}: {KIND} up to date ({manifest['pkgver']}-{pkgrel})")
            continue
        if old and old.get("pkgver") == manifest["pkgver"]:
            pkgrel = str(int(pkgrel) + 1)
            text = generate(kind, entries, manifest, info, pkgrel, srcs, data.get("fixes", {}), nease if npatch else None)
        if a.check:
            note(f"{pkg}: {KIND} isn't what the script writes for {sha[:12]}")
            failed = True
            continue
        os.makedirs(rdir, exist_ok=True)
        open(path, "w").write(text)
        oldv = f"{old['pkgver']}-{old['pkgrel']}" if old else "-"
        newv = f"{manifest['pkgver']}-{pkgrel}"
        print(f"{pkg} {oldv} {newv}")
        changed.append((pkg, rdir, newv))
    if failed:
        return 1
    if a.commit and changed:
        for _, rdir, _ in changed:
            subprocess.run(["git", "-C", ROOT, "add", rdir], check=True)
        vers = {v for _, _, v in changed}
        ver = vers.pop() if len(vers) == 1 else ", ".join(v for _, _, v in changed)
        if APK:
            ver = re.sub(r"-(\d+)$", r"-r\1", ver)
        msg = (f"{', '.join(p for p, _, _ in changed)} {ver}: norns-ease {sha[:12]}'s manifest"
               + (f" ({a.via})" if a.via else "") + "\n\nWritten by norns-community-recipes.py from "
               f"{SRC} {sha} ({MANIFEST}).\n")
        subprocess.run(["git", "-C", ROOT, "commit", "-q", "-m", msg], check=True)
    return 0


def check_patches(cache, folder, arch, entry, mine, nfiles):
    import shutil, tempfile
    with tempfile.TemporaryDirectory(dir=cache) as t:
        tree = None
        for n, (name, _, spath, _) in enumerate(arch):
            fp = os.path.join(cache, name)
            if not os.path.exists(fp):
                sys.exit(f"{folder}: {name} not in the cache")
            d = os.path.join(t, f"s{n}")
            os.mkdir(d)
            with tarfile.open(fp) as tf:
                tf.extractall(d, filter="data")
            (top,) = os.listdir(d)
            if n == 0:
                tree = os.path.join(d, top)
            else:
                dst = os.path.join(tree, spath)
                shutil.rmtree(dst, ignore_errors=True)
                shutil.copytree(os.path.join(d, top), dst, symlinks=True)
        for s in entry.get("strip", []):
            os.unlink(os.path.join(tree, s))
        for p in mine:
            r = subprocess.run(["patch", "-d", tree, "-p1"], input=nfiles[f"{COMMUNITY}/{p}"],
                               capture_output=True)
            out = r.stdout.decode(errors="replace") + r.stderr.decode(errors="replace")
            if r.returncode or "offset" in out or "fuzz" in out:
                sys.exit(f"{folder}: {p} doesn't apply cleanly:\n{out}")


if __name__ == "__main__":
    sys.exit(main())
