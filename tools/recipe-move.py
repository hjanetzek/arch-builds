#!/usr/bin/env python3
"""Move recipe-pinned components to the commits a zynthian-ease release asks for (ease-release.yml),
or by hand. The same file is nura-builds' scripts/recipe-move.py (APKBUILDs in aports/, devices/)
and arch-builds' tools/recipe-move.py (PKGBUILDs in pkgs/): keep the copies alike.

  recipe-move.py [--recipes DIR...] [--target T] [--skip NAME]... [--commit] [--release NAME]
                 [--via TEXT] (--components JSON | NAME=OWNER/REPO@REF ...)

JSON: {name: {repo, commit, ref}}, the request's components. NAME=OWNER/REPO@REF: one component,
REF a branch, tag or commit (resolved with git ls-remote). For each component with a recipe of that
name (pkgname) whose source in the component's repository isn't at the commit (as
release-manifest.py pins sees it):

- the commit must be newer: GitHub's compare of the recipe's commit and the requested one says
  "ahead" (a "diverged" one, e.g. after a force push, is moved with a warning when its version is
  higher). An older commit fails: versions only go up (apk, pacman), a rollback can't be moved to.
- the recipe is moved by its scheme (HANDLERS below; recipes not in the table: "git-date" when
  pkgver ends in _git<YYYYMMDD> and the recipe has _commit):
  - git-date: _commit, pkgver <base>_git<commit's committer date, UTC>; base the recipe's, or the
    version the component's source states (version: file and pattern, e.g. CMake's project()).
    Not a newer pkgver (the same day, or an older date): pkgver stays, pkgrel + 1.
  - p-time: as git-date, with pkgver <base>_p<the committer date-time, UTC: YYYYMMDDhhmmss>
    (drivenbymoss: the zynthian runs published such versions).
  - git-time: as p-time, with pkgver <base>_git<YYYYMMDDhhmmss> (arch-builds' ease-mpe: the
    track-branches.sh "time" versions it had before).
  - release: _commit, pkgver the source's version (version: file and pattern); the same version:
    pkgrel + 1.
  - tag: pkgver from a tag at the commit (the request's ref if it is one, else the highest
    v<version> tag at the commit); the source is the tag's archive. No tag at the commit: fails.
    (No recipe uses it since 2026-12-15: uniwidgets, its only one, is a checkout of the zynthian
    targets here and a tracked recipe in arch-builds, both built from its branch's head.)
  - tool: the component's own recipe tool (TOOLS: anton-ctrl's), which writes the whole recipe.
  - submodules (extra): {path: variable}: each submodule's variable (the archive's commit) follows
    the gitlink at the new commit (GitHub's contents API; a nested path, e.g. a/b/c in the
    submodule a/b, at the outer submodule's new commit). Only the variables the recipe has (an
    APKBUILD may need a submodule a PKGBUILD takes from the system); a submodule now in another
    repository, or gone, fails: by hand.
  - file_pins (extra): {variable: (file, pattern)}: a commit the component's source names in a file
    (norns-ease's linux/README.md: libmonome's), the pattern's group at the new commit.
  - pins (extra): a file in the component's repository that pins further sources (fm1player-lv2's
    firmware-sources.txt: core path repository commit); the recipe's variables of those sources'
    archives follow it, path by path, repository and commit (one repository may be pinned at
    several paths and commits: each source is found by its repository and commit in the pin file
    at the recipe's commit; a path moved to another repository gets that repository's archive URL
    and <repository>-$var.tar.gz name). The gated cores' trees ("#gated <core> <reason>" lines)
    aren't the recipe's and are skipped, whatever their commits. Trees added or removed (also by a
    core becoming gated or no longer gated), or the recipe's sources not matching the pin file at
    its commit fail: change those by hand.
  A new pkgver starts at pkgrel 0 (APKBUILD) or 1 (PKGBUILD). Every changed source (the archives
  of the new commits, the new tag) is downloaded, checked to unpack and hashed into sha512sums.
- --commit: one git commit per recipe, "<pkg> <version>: <repo> commit <sha> (ease-release
  <release>)".

Checkouts of the target (--target zynthian: targets/zynthian.sh REPOS, built at the commit), the
--skip ones (arch-builds' tracked recipes: track-branches.sh --ref moves them) and components
without a recipe are left alone (release-manifest.py pins checks them). Prints one line per moved recipe
on stdout: name, recipe dir, old version, new version, old commit, new commit (tab separated);
notes on stderr. Exit 1 (after trying every component) when one couldn't be moved.

Needs git, gh (GitHub's API: compare, commit dates; GH_TOKEN in CI) and network access.
"""
import argparse, hashlib, importlib.util, json, os, re, subprocess, sys, tarfile, tempfile
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
_spec = importlib.util.spec_from_file_location("release_manifest", os.path.join(HERE, "release-manifest.py"))
assert _spec and _spec.loader
rm = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(rm)
HEX40 = re.compile(r"[0-9a-f]{40}")

CMAKE_VERSION = r"^\s*project\s*\(\s*[\w.+-]+\s+VERSION\s+([0-9][0-9.]*)"
CARGO_VERSION = r'^version\s*=\s*"([0-9][0-9.]*)"'  # the first one: [package]'s
MESON_VERSION = r"^\s*version\s*:\s*'([0-9][0-9.]*)'"  # the first one: project()'s
# pkgname -> scheme and extras (the module docstring)
HANDLERS = {
    "zynthian-jalv": {"scheme": "git-date"},
    "fm1player-lv2": {"scheme": "git-date", "pins": "firmware-sources.txt"},
    # mdt-lv2's plugins, two recipes of one repository (at different commits)
    "edrumsynth-lv2": {"scheme": "release", "version": ("lxrdrums/CMakeLists.txt", CMAKE_VERSION)},
    "mdt-va-lv2": {"scheme": "git-date", "version": ("va/CMakeLists.txt", CMAKE_VERSION)},
    "anton-ctrl": {"scheme": "tool"},
    "drivenbymoss": {"scheme": "p-time", "version": ("Cargo.toml", CARGO_VERSION)},
    # norns-ease: the norns release in update/version.txt (260819), its git submodules (the ones
    # the recipe builds with: variable per path, as gh-submodule-sources.py names them) and
    # libmonome at the commit linux/README.md names
    "norns": {"scheme": "p-time", "version": ("update/version.txt", r"^\s*([0-9][0-9.]*)\s*$"),
              "submodules": {
                  "crone/softcut": "_crone_softcut",
                  "third-party/link": "_third_party_link",
                  "third-party/link/modules/asio-standalone": "_third_party_link_modules_asio_standalone",
                  "third-party/lua-cjson": "_third_party_lua_cjson",
                  "third-party/readerwriterqueue": "_third_party_readerwriterqueue",
                  "third-party/concurrentqueue": "_third_party_concurrentqueue",
                  "third-party/ease-mpe": "_third_party_ease_mpe",
              },
              "file_pins": {"_libmonome": ("linux/README.md", r"libmonome checkout ([0-9a-f]{40})")}},
    # ease-mpe: the base is native/meson.build's project() version (= ease_mpe.__version__); moved
    # by arch-builds' ease-mpe-release.yml (nura-builds builds it from the zynthian target's checkout)
    "ease-mpe": {"scheme": "git-time", "version": ("native/meson.build", MESON_VERSION)},
    # oscairn (hjanetzek/oscairn dev): the base is CMakeLists.txt's project() VERSION; samplepack,
    # which CMake's FetchContent would clone, is a source archive at OSCAIRN_SAMPLEPACK_COMMIT;
    # moved by arch-builds' oscairn-release.yml (no nura-builds recipe)
    "oscairn": {"scheme": "git-time", "version": ("CMakeLists.txt", CMAKE_VERSION),
                "file_pins": {"_samplepack": ("CMakeLists.txt", r"^set\(OSCAIRN_SAMPLEPACK_COMMIT ([0-9a-f]{40})\)")}},
}
# scheme "tool": the command per recipe kind ({sha}, {file}), run in the repository's root; it
# rewrites the recipe when the commit is newer than the recipe's version (else leaves it)
TOOLS = {
    "anton-ctrl": {
        "APKBUILD": ["python3", "scripts/anton-ctrl-recipe.py", "--release", "{sha}", "{file}"],
        "PKGBUILD": ["tools/anton-ctrl-recipe.sh", "--if-newer", "{sha}", "{file}"],
    },
}


class Fail(Exception):
    pass


def note(msg):
    print(f"recipe-move: {msg}", file=sys.stderr)


# ---------------------------------------------------------------------------------------------
# Versions: apk's and pacman's order (for our versions: numbers, _git/_p/.r suffixes)

_PRE = ("alpha", "beta", "pre", "rc")


def apk_key(v):
    """apk's order: numbers numerically, _alpha.._rc below the plain version, other suffixes
    (_git, _p, ...) above it, a shorter version below a longer one with more numbers"""
    key = []
    for t in re.findall(r"\d+|[a-z]+", v):
        key.append((2, int(t)) if t.isdigit() else ((0, t) if t in _PRE else (4, t)))
    return key + [(1,)]


def rpmvercmp(a, b):
    """pacman's (alpm's) rpmvercmp"""
    if a == b:
        return 0
    i = j = 0
    pi, pj = 0, 0
    while i < len(a) and j < len(b):
        while i < len(a) and not a[i].isalnum():
            i += 1
        while j < len(b) and not b[j].isalnum():
            j += 1
        if i >= len(a) or j >= len(b):
            break
        if i - pi != j - pj:
            return -1 if i - pi < j - pj else 1
        pi, pj = i, j
        num = a[pi].isdigit()
        cls = str.isdigit if num else str.isalpha
        while pi < len(a) and cls(a[pi]):
            pi += 1
        while pj < len(b) and cls(b[pj]):
            pj += 1
        sa, sb = a[i:pi], b[j:pj]
        if not sb:
            return 1 if num else -1
        if num:
            sa, sb = sa.lstrip("0"), sb.lstrip("0")
            if len(sa) != len(sb):
                return 1 if len(sa) > len(sb) else -1
        if sa != sb:
            return -1 if sa < sb else 1
        i, j = pi, pj
    if i >= len(a) and j >= len(b):
        return 0
    if (i >= len(a) and not (j < len(b) and b[j].isalpha())) or (i < len(a) and a[i].isalpha()):
        return -1
    return 1


def vercmp(kind, a, b):
    """compare (pkgver, pkgrel) pairs: <0, 0, >0"""
    if kind == "APKBUILD":
        ka, kb = (apk_key(a[0]), int(a[1])), (apk_key(b[0]), int(b[1]))
        return (ka > kb) - (ka < kb)
    return rpmvercmp(a[0], b[0]) or rpmvercmp(str(a[1]), str(b[1]))


def show(kind, ver, rel):
    return f"{ver}-r{rel}" if kind == "APKBUILD" else f"{ver}-{rel}"


# ---------------------------------------------------------------------------------------------
# Recipes

_READ = r'''
cd "$(dirname "$1")" || exit 1
CARCH=x86_64 CBUILD=x86_64 srcdir=/nonexistent pkgdir=/nonexistent startdir=$PWD
. "./$(basename "$1")" >/dev/null 2>&1
printf '%s\0' "${pkgname[0]}" "$pkgver" "$pkgrel" "${_commit:-}" "${source[*]}" "${sha512sums[*]:-}" \
	"${sha256sums[*]:-}${b2sums[*]:-}"
'''


def read(path):
    """a recipe's pkgname, pkgver, pkgrel, _commit, sources [(local name, url)] and sha512sums
    [(sum, name or None)], as the shell (abuild, makepkg) sees it"""
    out = subprocess.run(["bash", "--noprofile", "--norc", "-c", _READ, "-", path], check=True,
                         capture_output=True).stdout.decode()
    name, ver, rel, commit, src, sums, other = out.split("\0")[:7]
    sources = []
    for s in src.split():
        url = s.split("::", 1)[1] if "::" in s else s
        local = s.split("::", 1)[0] if "::" in s else url.rstrip("/").rsplit("/", 1)[-1]
        sources.append((local, url))
    toks = sums.split()
    if path.endswith("APKBUILD"):
        pairs = [(toks[k], toks[k + 1]) for k in range(0, len(toks) - 1, 2)]
    else:
        pairs = [(t, None) for t in toks]
    return {"name": name, "pkgver": ver, "pkgrel": rel, "commit": commit, "sources": sources,
            "sums": pairs, "other_sums": bool(other.strip())}


def set_var(text, var, old, new):
    pat = re.compile(rf"^{re.escape(var)}={re.escape(old)}$", re.M)
    text, n = pat.subn(lambda _: f"{var}={new}", text)
    if n != 1:
        raise Fail(f"can't find the line {var}={old} once")
    return text


# ---------------------------------------------------------------------------------------------
# GitHub

def gh(path, jq=None):
    cmd = ["gh", "api", path] + (["--jq", jq] if jq else [])
    p = subprocess.run(cmd, capture_output=True, text=True)
    if p.returncode:
        raise Fail(f"gh api {path}: {p.stderr.strip() or p.returncode}")
    return p.stdout.strip() if jq else json.loads(p.stdout)


def raw(slug, sha, path):
    try:
        with urllib.request.urlopen(f"https://raw.githubusercontent.com/{slug}/{sha}/{path}", timeout=60) as r:
            return r.read().decode()
    except OSError as e:
        raise Fail(f"{slug} {sha[:12]}: no {path} ({e})")


def tags_at(url, sha):
    """the tags of a repository that point at sha (annotated ones peeled)"""
    out = subprocess.run(["git", "ls-remote", "--tags", url], capture_output=True, text=True, timeout=60,
                         env=dict(os.environ, GIT_TERMINAL_PROMPT="0")).stdout
    found = set()
    for line in out.splitlines():
        s, _, r = line.partition("\t")
        if s == sha and r.startswith("refs/tags/"):
            found.add(r[len("refs/tags/"):].removesuffix("^{}"))
    return sorted(found)


_downloads = {}


def sha512_archive(url, tmp):
    """sha512 of a downloaded archive, which has to unpack"""
    if url in _downloads:
        return _downloads[url]
    f = os.path.join(tmp, f"dl{len(_downloads)}")
    for attempt in range(3):
        try:
            with urllib.request.urlopen(url, timeout=600) as r, open(f, "wb") as o:
                while b := r.read(1 << 20):
                    o.write(b)
            break
        except OSError as e:
            if attempt == 2:
                raise Fail(f"download {url}: {e}")
    try:
        with tarfile.open(f) as t:
            for _ in t:
                pass
    except (tarfile.TarError, OSError, EOFError) as e:
        raise Fail(f"{url} doesn't unpack ({e})")
    h = hashlib.sha512()
    with open(f, "rb") as i:
        while b := i.read(1 << 20):
            h.update(b)
    os.unlink(f)
    _downloads[url] = h.hexdigest()
    return _downloads[url]


# ---------------------------------------------------------------------------------------------
# Moving one recipe

def source_version(slug, sha, spec):
    path, pat = spec
    m = re.search(pat, raw(slug, sha, path), re.M | re.I)
    if not m:
        raise Fail(f"{slug} {sha[:12]}: no version in {path}")
    return m.group(1)


def read_pins(slug, sha, pinfile):
    """the pin file's trees at a commit, without the gated cores' ("#gated <core> <reason>" lines:
    left out of the build and the recipe): ({path: (repository URL, commit)}, {gated path: core})"""
    lines = raw(slug, sha, pinfile).splitlines()
    gated = {m.group(1) for m in (re.match(r"#gated\s+(\S+)", l) for l in lines) if m}
    out, skipped = {}, {}
    for line in lines:
        f = line.split()
        if not f or f[0].startswith("#"):
            continue
        if len(f) < 4 or not HEX40.fullmatch(f[3]):
            raise Fail(f"{pinfile} at {sha[:12]}: can't read '{line}'")
        if f[1] in out or f[1] in skipped:
            raise Fail(f"{pinfile} at {sha[:12]}: the path {f[1]} twice")
        if f[0] in gated:
            skipped[f[1]] = f[0]
        else:
            out[f[1]] = (rm.repo_url(f[2]), f[3])
    return out, skipped


def move_pins(text, info, slug, have, sha, pinfile, primary):
    """the recipe's variables of the sources pinned in the component's pin file. A repository may
    be pinned at several paths and commits (nested submodules: felucca-bsp, fm1-base): each source
    is matched by its commit in the pin file at the recipe's commit (have), then follows its
    paths' commits at the new one (sha)"""
    (old, old_gated), (new, new_gated) = read_pins(slug, have, pinfile), read_pins(slug, sha, pinfile)
    recipe = set()
    for _, u in info["sources"]:
        p = rm.parse_source(u)
        if p and rm.repo_url(p[0]) != primary:
            recipe.add((rm.repo_url(p[0]), p[1]))
    pinned = set(old.values())
    if recipe != pinned:
        diff = sorted(f"{u.rsplit('/', 1)[-1]} {c[:12]}" for u, c in recipe ^ pinned)
        raise Fail(f"the recipe's sources aren't {pinfile} at its commit {have[:12]} ({', '.join(diff)}): "
                   "fix the recipe by hand")
    if set(old) != set(new):
        # (a gated core's trees are no trees here: when gating changes, its trees come or go too)
        def why(path, gated, word):
            return f" ({word} gated: {gated[path]})" if path in gated else ""
        extra = [p + why(p, old_gated, "was") for p in sorted(set(new) - set(old))]
        gone = [p + why(p, new_gated, "now") for p in sorted(set(old) - set(new))]
        raise Fail(f"{pinfile} at {sha[:12]} pins other trees than at {have[:12]}"
                   f"{' (new: ' + ', '.join(extra) + ')' if extra else ''}"
                   f"{' (no longer: ' + ', '.join(gone) + ')' if gone else ''}: add or remove them by hand")
    moves = {}  # (url, old commit) -> {(new url, new commit)}: a path may move to another repository
    for path, (url, commit) in old.items():
        moves.setdefault((url, commit), set()).add(new[path])
    for (url, commit), to in moves.items():
        if len(to) > 1:
            raise Fail(f"{pinfile} at {sha[:12]}: {url} {commit[:12]} splits into {len(to)} trees "
                       "(a source each): by hand")
    if len({next(iter(t)) for t in moves.values()}) != len(moves):
        raise Fail(f"{pinfile} at {sha[:12]}: two sources of one repository at one commit now: by hand")
    # each source's variable, found before any is changed (two may swap commits)
    plan = []
    for (url, commit), to in sorted(moves.items()):
        nurl, ncommit = next(iter(to))
        if (nurl, ncommit) == (url, commit):
            continue
        names = [m.group(1) for m in
                 re.finditer(rf"{re.escape(url)}/archive/\$\{{?(_\w+)\}}?\.tar\.gz", text)]
        names = [n for n in names if re.search(rf"^{n}={commit}$", text, re.M)]
        if len(names) != 1:
            raise Fail(f"the source of {url} at {commit[:12]} isn't the archive of one $_variable")
        plan.append((names[0], url, commit, nurl, ncommit))
    changed = []
    for var, url, commit, nurl, ncommit in plan:
        if ncommit != commit:
            text = set_var(text, var, commit, ncommit)
        if nurl != url:
            # another repository: its archive URL, and the local name <repository>-$var.tar.gz (in
            # source and, APKBUILD, sha512sums) after its name
            v = rf"\$(?:\{{{var}\}}|{var}\b)"
            text, n = re.subn(rf"{re.escape(url)}(/archive/{v}\.tar\.gz)", lambda m: nurl + m.group(1), text)
            if n != 1:
                raise Fail(f"the archive URL of {url} (${var}) isn't in the recipe once")
            ob, nb = url.rsplit("/", 1)[-1], nurl.rsplit("/", 1)[-1]
            if ob != nb:
                text = re.sub(rf"(?<![\w.-]){re.escape(ob)}-({v}\.tar\.gz)", lambda m: nb + "-" + m.group(1), text)
        what = f"{url.removeprefix('https://github.com/')} to {nurl.removeprefix('https://github.com/')} " \
            if nurl != url else f"{url.rsplit('/', 1)[-1]} "
        changed.append(f"{what}({var}) {commit[:12]} to {ncommit[:12]}")
    return text, changed


def gitlink(slug, sha, path):
    """a submodule's repository (owner/name on GitHub) and commit at a commit of slug"""
    e = gh(f"repos/{slug}/contents/{path}?ref={sha}")
    if not isinstance(e, dict) or e.get("type") != "submodule":
        raise Fail(f"{slug} {sha[:12]}: {path} isn't a submodule")
    m = re.match(r"(?:https?://|git@)github\.com[/:]([^/]+/[^/]+?)(?:\.git)?/?$", e.get("submodule_git_url", ""))
    if not m:
        raise Fail(f"{slug} {sha[:12]}: the submodule {path} isn't on GitHub ({e.get('submodule_git_url')})")
    return m.group(1), e["sha"]


def move_submodules(text, slug, sha, mapping):
    """the recipe's submodule variables to the gitlinks at sha (handler extra "submodules")"""
    resolved, changed = {}, []
    for path in sorted(mapping, key=lambda p: p.count("/")):
        outer = max((p for p in resolved if path.startswith(p + "/")), key=len, default=None)
        where, at, rel = (*resolved[outer], path[len(outer) + 1:]) if outer else (slug, sha, path)
        var = mapping[path]
        m = re.search(rf"^{var}=([0-9a-f]{{40}})$", text, re.M)
        if not m:
            if any(p.startswith(path + "/") and re.search(rf"^{mapping[p]}=", text, re.M) for p in mapping):
                raise Fail(f"{var} ({path}) is missing, but a submodule inside it is pinned")
            continue  # a submodule this recipe doesn't build with
        sub, subsha = gitlink(where, at, rel)
        resolved[path] = (sub, subsha)
        if not re.search(rf"github\.com/{re.escape(sub)}/archive/\$\{{?{var}\}}?\.tar\.gz", text, re.I):
            raise Fail(f"the submodule {path} is {sub} now, the recipe's ${var} another repository's: by hand")
        if m.group(1) != subsha:
            text = set_var(text, var, m.group(1), subsha)
            changed.append(f"{path} {m.group(1)[:12]} to {subsha[:12]}")
    return text, changed


def move_file_pins(text, slug, sha, pins):
    changed = []
    for var, (path, pat) in pins.items():
        m = re.search(rf"^{var}=([0-9a-f]{{40}})$", text, re.M)
        if not m:
            raise Fail(f"no {var}=<commit> in the recipe")
        n = re.search(pat, raw(slug, sha, path), re.M)
        if not n or not HEX40.fullmatch(n.group(1)):
            raise Fail(f"{slug} {sha[:12]}: no commit for {var} in {path}")
        if n.group(1) != m.group(1):
            text = set_var(text, var, m.group(1), n.group(1))
            changed.append(f"{var} ({path}) {m.group(1)[:12]} to {n.group(1)[:12]}")
    return text, changed


def rehash(path, text, old, tmp):
    """write text, then the checksums of the sources that changed (APKBUILD: with their names)"""
    open(path, "w").write(text)
    new = read(path)
    if old["other_sums"] or len(old["sums"]) != len(old["sources"]):
        raise Fail("the recipe needs sha512sums, one per source (no sha256sums/b2sums)")
    if len(new["sources"]) != len(old["sources"]):
        raise Fail("the number of sources changed")
    apk = path.endswith("APKBUILD")
    for k, ((oname, ourl), (nname, nurl)) in enumerate(zip(old["sources"], new["sources"])):
        if ourl == nurl and oname == nname:
            continue
        osum = old["sums"][k][0]
        nsum = sha512_archive(nurl, tmp)
        if text.count(osum) != 1:
            raise Fail(f"the checksum of {oname} isn't in the recipe once")
        if apk:
            # the line "<sum>  <name>": the name as written may hold variables (then it follows them)
            m = re.search(rf"^(\s*){osum}(\s+)(\S+)$", text, re.M)
            if not m:
                raise Fail(f"no checksum line for {oname}")
            written = m.group(3) if "$" in m.group(3) else nname
            text = text[:m.start()] + f"{m.group(1)}{nsum}{m.group(2)}{written}" + text[m.end():]
        else:
            text = text.replace(osum, nsum)
    open(path, "w").write(text)
    chk = read(path)
    for k, (local, url) in enumerate(chk["sources"]):
        s, n = chk["sums"][k]
        if apk and n != local:
            raise Fail(f"sha512sums names {n} for the source {local}")
        if url != old["sources"][k][1] and s != sha512_archive(url, tmp):
            raise Fail(f"the checksum of {local} didn't apply")
    return chk


def move_one(name, comp, recipe, opts, tmp):
    """move a recipe to the component's commit; None when it is there already"""
    repo, want, wref = rm.repo_url(comp["repo"]), comp["commit"], comp.get("ref")
    prim = next((p for p in rm.component_sources(recipe) if rm.repo_url(p[0]) == repo), None)
    if not prim:
        raise Fail(f"the recipe {recipe['path']} doesn't build from {repo}")
    url, ref = prim
    have = ref if HEX40.fullmatch(ref) else rm.ls_remote(url, ref)
    if have == want:
        note(f"{name}: {recipe['path']} {recipe['version']} pins {want[:12]}, as asked")
        return None
    if not have:
        raise Fail(f"the recipe's {ref} in {repo} doesn't resolve")
    slug = rm.github_slug(repo)
    if not slug:
        raise Fail(f"{repo} isn't on GitHub (the compare and the commit dates need GitHub's API)")
    rdir = os.path.join(ROOT, recipe["path"])
    kind = "APKBUILD" if os.path.isfile(os.path.join(rdir, "APKBUILD")) else "PKGBUILD"
    path = os.path.join(rdir, kind)
    info = read(path)
    h = HANDLERS.get(name)
    if not h and info["commit"] and re.search(r"_git\d{8}$", info["pkgver"]):
        h = {"scheme": "git-date"}
    if not h:
        raise Fail(f"no recipe-move handler for {name} ({recipe['path']}: pkgver {info['pkgver']}); "
                   "add one to HANDLERS or move the recipe by hand")

    status = gh(f"repos/{slug}/compare/{have}...{want}", ".status")
    if status == "behind":
        raise Fail(f"{want[:12]} ({wref or 'commit'}) is older than the recipe's {have[:12]} "
                   f"({recipe['version']}): versions only go up, a recipe can't move back (roll back "
                   "by fixing forward: revert, then release)")
    if status == "identical":  # the same commit by another name
        return None
    if status == "diverged":
        note(f"::warning::{name}: {want[:12]} isn't a descendant of the recipe's {have[:12]} (diverged): "
             "moved if its version is higher")
    elif status != "ahead":
        raise Fail(f"GitHub's compare of {have[:12]} and {want[:12]}: {status!r}")

    first = "0" if kind == "APKBUILD" else "1"
    old = (info["pkgver"], info["pkgrel"])
    date = gh(f"repos/{slug}/commits/{want}", ".commit.committer.date")  # 2026-12-13T11:49:57Z
    if not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", date):
        raise Fail(f"{slug} {want[:12]}: commit date {date!r}")
    text = open(path).read()
    extras = []
    scheme = h["scheme"]

    if scheme == "tool":
        cmd = [a.format(sha=want, file=path) for a in TOOLS[name][kind]]
        p = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
        sys.stderr.write(p.stderr)
        if p.returncode:
            raise Fail(f"{' '.join(cmd[:2])} failed")
        new = read(path)
        if new["commit"] != want:
            raise Fail(f"{cmd[1] if cmd[0] == 'python3' else cmd[0]} left the recipe at {new['commit'][:12]} "
                       f"({show(kind, *old)}): {want[:12]}'s version isn't newer")
        ver = (new["pkgver"], new["pkgrel"])
    else:
        if scheme in ("git-date", "p-time", "git-time", "release"):
            if not info["commit"]:
                raise Fail(f"{recipe['path']} has no _commit")
            if info["commit"] != have:
                raise Fail(f"{recipe['path']}: _commit isn't the source's commit")
            text = set_var(text, "_commit", have, want)
        srcver = source_version(slug, want, h["version"]) if h.get("version") else None
        if scheme in ("git-date", "p-time", "git-time"):
            sep, digits = {"git-date": ("_git", 8), "p-time": ("_p", 14), "git-time": ("_git", 14)}[scheme]
            m = re.fullmatch(rf"(.*){sep}(\d{{{digits}}})", info["pkgver"])
            if not m:
                raise Fail(f"pkgver {info['pkgver']} doesn't end in {sep}<{'YYYYMMDDhhmmss'[:digits]}>")
            base = srcver or m.group(1)
            ver = (f"{base}{sep}{re.sub(r'[^0-9]', '', date)[:digits]}", first)
            if vercmp(kind, ver, old) <= 0:
                if base != m.group(1):
                    raise Fail(f"{want[:12]}: version {ver[0]} isn't newer than {show(kind, *old)}")
                ver = (old[0], str(int(old[1]) + 1))
        elif scheme == "release":
            if not srcver:
                raise Fail("scheme release without a version source")
            ver = (srcver, first)
            if vercmp(kind, ver, old) <= 0:
                if srcver != old[0]:
                    raise Fail(f"{want[:12]} states version {srcver}, older than {show(kind, *old)}")
                ver = (old[0], str(int(old[1]) + 1))
        elif scheme == "tag":
            src0 = re.search(r"/archive/(?:refs/tags/)?(v?)\$\{?pkgver\}?\.tar\.gz", text)
            if not src0:
                raise Fail("scheme tag: the source isn't the archive of [v]$pkgver")
            prefix = src0.group(1)
            tags = [t for t in tags_at(url, want) if re.fullmatch(rf"{prefix}\d[0-9A-Za-z._]*", t)]
            if wref in tags:
                tag = wref
            elif tags:
                tag = max(tags, key=lambda t: apk_key(t[len(prefix):]))
            else:
                raise Fail(f"no {prefix}<version> tag at {want[:12]} in {repo}: tag the commit first")
            ver = (tag[len(prefix):], first)
            if vercmp(kind, ver, old) <= 0:
                raise Fail(f"tag {tag} isn't newer than the recipe's {show(kind, *old)}")
            extras.append(f"tag {tag}")
        else:
            raise Fail(f"unknown scheme {scheme}")
        if h.get("pins"):
            text, changed = move_pins(text, info, slug, have, want, h["pins"], repo)
            if changed:
                extras.append(f"{h['pins']}: " + ", ".join(changed))
        if h.get("submodules"):
            text, changed = move_submodules(text, slug, want, h["submodules"])
            if changed:
                extras.append("submodules: " + ", ".join(changed))
        if h.get("file_pins"):
            text, changed = move_file_pins(text, slug, want, h["file_pins"])
            if changed:
                extras.append(", ".join(changed))
        if ver[0] != old[0]:
            text = set_var(text, "pkgver", old[0], ver[0])
        text = set_var(text, "pkgrel", old[1], ver[1])
        new = rehash(path, text, info, tmp)
        if (new["pkgver"], new["pkgrel"]) != ver:
            raise Fail("the version didn't apply")
    if vercmp(kind, ver, old) <= 0:
        raise Fail(f"{show(kind, *ver)} isn't newer than {show(kind, *old)}")

    version = show(kind, *ver)
    if opts.commit:
        subject = gh(f"repos/{slug}/commits/{want}", '.commit.message | split("\n")[0]')
        rel = f" (ease-release {opts.release})" if opts.release else ""
        body = (f"{slug} {wref + ' ' if wref and wref != want else ''}at {want} (\"{subject}\", committed "
                f"{date}); the recipe had {have[:12]} ({show(kind, *old)})."
                + "".join(f"\n{e}." for e in extras)
                + f"\nMoved by {os.path.relpath(__file__, ROOT)}"
                + (f" for {opts.via}" if opts.via else "") + ".")
        subprocess.run(["git", "-C", ROOT, "add", "--", path], check=True)
        subprocess.run(["git", "-C", ROOT, "commit", "-q", "-F", "-"], check=True, text=True,
                       input=f"{name} {version}: {slug} commit {want[:12]}{rel}\n\n{body}\n")
    print("\t".join([name, recipe["path"], show(kind, *old), version, have, want]), flush=True)
    note(f"{name}: {show(kind, *old)} -> {version} ({slug} {have[:12]} -> {want[:12]}"
         + "".join(f"; {e}" for e in extras) + ")")
    return version


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--components", metavar="JSON", help="{name: {repo, commit, ref}}")
    p.add_argument("--recipes", nargs="+", help="recipe directories (default: pkgs, or aports devices)")
    p.add_argument("--target", help="targets/<target>.sh: its checkouts aren't recipes (nura-builds)")
    p.add_argument("--skip", action="append", default=[], metavar="NAME",
                   help="a component moved elsewhere (arch-builds: track-branches.sh's)")
    p.add_argument("--commit", action="store_true", help="a git commit per moved recipe")
    p.add_argument("--release", help="the release's name, for the commit messages")
    p.add_argument("--via", help="who moved it (the run's URL), for the commit messages")
    p.add_argument("move", nargs="*", metavar="NAME=OWNER/REPO@REF")
    a = p.parse_args()
    comps = json.load(open(a.components)) if a.components else {}
    for m in a.move:
        mm = re.fullmatch(r"([a-z0-9][a-z0-9._+-]*)=([\w.-]+/[\w.-]+)@(\S+)", m)
        if not mm:
            p.error(f"{m}: not NAME=OWNER/REPO@REF")
        n, repo, ref = mm.groups()
        sha = ref if HEX40.fullmatch(ref) else rm.ls_remote(rm.repo_url(repo), ref)
        if not sha:  # an abbreviated commit
            try:
                sha = gh(f"repos/{repo}/commits/{ref}", ".sha")
            except Fail:
                sha = None
        if not sha:
            sys.exit(f"recipe-move: {repo} has no {ref}")
        comps[n] = {"repo": repo, "commit": sha, "ref": ref}
    if not comps:
        p.error("no components")
    dirs = a.recipes or (["pkgs"] if os.path.isdir(os.path.join(ROOT, "pkgs")) else ["aports", "devices"])
    checkouts = {n for n, *_ in rm.read_target(a.target)[0]} if a.target else set()
    recipes = {r["name"]: r for r in rm.read_recipes(dirs)}
    problems = []
    with tempfile.TemporaryDirectory(prefix="recipe-move.") as tmp:
        for name, c in sorted(comps.items()):
            if name in checkouts or name in a.skip:
                continue
            if name not in recipes:
                note(f"{name}: no recipe of that name (left to release-manifest.py pins)")
                continue
            if not HEX40.fullmatch(c.get("commit") or ""):
                problems.append(f"{name}: no commit ({c.get('commit')!r})")
                continue
            rdir = os.path.join(ROOT, recipes[name]["path"])
            saved = {f: open(f).read() for f in (os.path.join(rdir, k) for k in ("APKBUILD", "PKGBUILD"))
                     if os.path.isfile(f)}
            try:
                move_one(name, c, recipes[name], a, tmp)
            except Fail as e:
                for f, t in saved.items():  # a half-moved recipe back as it was
                    open(f, "w").write(t)
                problems.append(f"{name}: {e}")
    for x in problems:
        print(f"::error::recipe-move: {x}", file=sys.stderr)
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
