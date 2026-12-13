#!/usr/bin/env python3
"""Release manifests: what a release was built from (docs/release-manifest.md).

Subcommands:

  generate  the manifest (JSON, schema 1) from the recipes (APKBUILD or PKGBUILD) at this checkout,
            the target's source checkouts (nura-builds: targets/<target>.sh REPOS), the published
            package indexes (APKINDEX.tar.gz or a pacman <repo>.db.tar.gz) and the images
  images    the images' entries (name, size, sha256, date, packages) from image files and the
            package lists image.sh writes beside them (<target>-<device>.packages.txt)
  resolve   the target's source repositories resolved to commits (NAME=SHA words for the build,
            nura-builds: ZYNTHIAN_UI_REF=<sha> ...)
  pins      a zynthian-ease release's components (ease-release.yml) checked against the recipes:
            a target checkout is built at the requested commit (--checkout-refs), a recipe must
            pin exactly the requested commit (exit 1 otherwise: moving recipes isn't automated)

The ease-* tags are zynthian-ease's job (its tools/ease-release.py), not the builders'.

A copy of nura-builds' scripts/release-manifest.py (format and reasons: nura-builds'
docs/release-manifest.md); keep the two alike. arch-builds uses generate (recipes in pkgs/, the
pacman databases) and pins (ease-release.yml), not resolve.
"""

import argparse
import concurrent.futures
import datetime
import hashlib
import io
import json
import os
import re
import subprocess
import sys
import tarfile
import zlib

SCHEMA = 1
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
# Owners whose repositories are ours (owned; zynthian-ease tags a set of them at releases); host/owner
OWNED = {"github.com/hjanetzek", "codeberg.org/hjanetzek"}
HEX40 = re.compile(r"[0-9a-f]{40}")


def warn(msg):
    print(f"release-manifest: {msg}", file=sys.stderr)


# ---------------------------------------------------------------------------------------------
# Source URLs -> (repository URL, ref)

_ARCHIVE_EXT = r"(?:\.tar\.gz|\.tar\.bz2|\.tar\.xz|\.tgz|\.zip)"
_PATTERNS = [
    # GitHub, Codeberg (Gitea/Forgejo): /<owner>/<repo>/archive/[refs/tags/|refs/heads/]<ref>.tar.gz
    re.compile(r"^https?://(github\.com|codeberg\.org)/([^/]+)/([^/]+)/archive/"
               r"(?:refs/(?:tags|heads)/)?(.+?)" + _ARCHIVE_EXT + r"$"),
    # GitHub's codeload
    re.compile(r"^https?://codeload\.(github\.com)/([^/]+)/([^/]+)/(?:tar\.gz|zip|legacy\.tar\.gz)/"
               r"(?:refs/(?:tags|heads)/)?([^/]+)$"),
    # raw files at a ref
    re.compile(r"^https?://raw\.(github)usercontent\.com/([^/]+)/([^/]+)/([^/]+)/"),
    # GitHub release assets: the tag
    re.compile(r"^https?://(github\.com)/([^/]+)/([^/]+)/releases/download/([^/]+)/"),
]
# GitLab (and its relatives): https://<host>/<group path>/<repo>/-/archive/<ref>/<file>
_GITLAB = re.compile(r"^https?://([^/]+)/(.+)/([^/]+)/-/archive/([^/]+)/")
_GITPLUS = re.compile(r"^git\+(https?://[^#]+?)(?:\.git)?#(commit|tag|branch)=(.+)$")


def parse_source(src):
    """(repo URL, ref) of a source entry ("[name::]url"), or None if it isn't from a git host"""
    url = src.split("::", 1)[1] if "::" in src else src
    m = _GITPLUS.match(url)
    if m:
        return m.group(1), m.group(3)
    for p in _PATTERNS:
        m = p.match(url)
        if m:
            host = "github.com" if m.group(1) == "github" else m.group(1)
            repo = m.group(3)
            repo = repo[:-4] if repo.endswith(".git") else repo
            return f"https://{host}/{m.group(2)}/{repo}", m.group(4)
    m = _GITLAB.match(url)
    if m:
        return f"https://{m.group(1)}/{m.group(2)}/{m.group(3)}", m.group(4)
    return None


def owned(repo_url):
    if not repo_url:
        return False
    host_owner = "/".join(repo_url.split("://", 1)[-1].split("/")[:2])
    return host_owner in OWNED


def github_slug(repo_url):
    m = re.match(r"^https://github\.com/([^/]+/[^/]+)$", repo_url or "")
    return m.group(1) if m else None


# ---------------------------------------------------------------------------------------------
# Recipes

_EXTRACT = r'''
for f in "$@"; do
	(
		cd "$(dirname "$f")" || exit 0
		CARCH=x86_64 CBUILD=x86_64 srcdir=/nonexistent pkgdir=/nonexistent startdir=$PWD
		. "./$(basename "$f")" >/dev/null 2>&1
		name=${pkgbase:-${pkgname[0]}}
		src="${source[*]} ${source_x86_64[*]} ${source_aarch64[*]} ${source_armv7h[*]}"
		printf '%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\036' "$f" "$name" \
			"$pkgver" "$pkgrel" "$url" "$_fork_commit" "$_fork_branch" "${_branch:-}" "$src"
	)
done
'''


def read_recipes(dirs):
    files = []
    for d in dirs:
        for root, _, names in os.walk(os.path.join(ROOT, d)):
            for n in ("APKBUILD", "PKGBUILD"):
                if n in names:
                    files.append(os.path.join(root, n))
    files.sort()
    if not files:
        return []
    out = subprocess.run(["bash", "-c", _EXTRACT, "-"] + files, capture_output=True,
                         check=True).stdout.decode(errors="replace")
    recipes = []
    for rec in out.split("\036"):
        if not rec.strip():
            continue
        f, name, ver, rel, url, fcommit, fbranch, branch, src = rec.split("\037")
        apk = f.endswith("APKBUILD")
        recipes.append({
            "path": os.path.relpath(os.path.dirname(f), ROOT),
            "name": name,
            "version": f"{ver}-r{rel}" if apk else f"{ver}-{rel}",
            "url": url,
            "fork_commit": fcommit,
            "fork_branch": fbranch,
            "branch": branch,
            "sources": src.split(),
        })
    return recipes


# ---------------------------------------------------------------------------------------------
# Published package indexes

def _gzip_members(data):
    out = []
    while data:
        d = zlib.decompressobj(31)
        out.append(d.decompress(data))
        data = d.unused_data
    return out


def read_index(path):
    """{origin: [(name, version, arch, build time)]} of an APKINDEX.tar.gz or a pacman database"""
    with open(path, "rb") as f:
        data = f.read()
    origins = {}

    def add(origin, name, version, arch, built):
        origins.setdefault(origin or name, []).append((name, version, arch, int(built or 0)))

    if os.path.basename(path).startswith("APKINDEX"):
        # signed: the signature's gzip stream first, the index's last
        with tarfile.open(fileobj=io.BytesIO(_gzip_members(data)[-1])) as t:
            text = t.extractfile("APKINDEX").read().decode()
        for block in text.strip("\n").split("\n\n"):
            fields = dict((ln[0], ln[2:]) for ln in block.split("\n") if len(ln) > 2 and ln[1] == ":")
            if "P" in fields:
                add(fields.get("o"), fields["P"], fields.get("V", ""), fields.get("A", ""), fields.get("t"))
        return origins
    with tarfile.open(fileobj=io.BytesIO(data)) as t:
        for m in t.getmembers():
            if not m.name.endswith("/desc"):
                continue
            fields, key = {}, None
            for ln in t.extractfile(m).read().decode().split("\n"):
                if ln.startswith("%") and ln.endswith("%"):
                    key = ln.strip("%")
                elif ln and key and key not in fields:
                    fields[key] = ln
            if "NAME" in fields:
                add(fields.get("BASE"), fields["NAME"], fields.get("VERSION", ""), fields.get("ARCH", ""),
                    fields.get("BUILDDATE"))
    return origins


# ---------------------------------------------------------------------------------------------
# Target (nura-builds): source checkouts and the packages built from them

def read_target(target):
    """[(name, url, branch, recipes)], {origin: checkout name} of targets/<target>.sh"""
    path = os.path.join(ROOT, "targets", f"{target}.sh")
    text = open(path).read()
    m = re.search(r'^REPOS="(.*?)"', text, re.S | re.M)
    repos = []
    for ln in (m.group(1) if m else "").splitlines():
        parts = ln.split()
        if len(parts) >= 3:
            repos.append((parts[0], parts[1], parts[2], parts[3] if len(parts) > 3 else "-"))
    src = {}
    for repo, pkg in re.findall(r"--src=@([\w.-]+) ([\w.-]+)", text):
        src.setdefault(pkg, repo)
    return repos, src


def ref_var(name):
    return re.sub(r"[^A-Z0-9]", "_", name.upper()) + "_REF"


def ls_remote(url, ref):
    """the commit of a tag or branch, or None"""
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0")
    try:
        out = subprocess.run(["git", "ls-remote", url, ref, f"refs/tags/{ref}^{{}}"],
                             capture_output=True, timeout=60, env=env).stdout.decode()
    except subprocess.TimeoutExpired:
        return None
    refs = dict((r, s) for s, r in (ln.split("\t", 1) for ln in out.splitlines() if "\t" in ln))
    for r in (f"refs/tags/{ref}^{{}}", f"refs/tags/{ref}", f"refs/heads/{ref}", ref):
        if r in refs:
            return refs[r]
    return None


def resolve_all(pairs, jobs=16):
    """{(url, ref): commit or None} for the refs that aren't commits"""
    todo = sorted({p for p in pairs if p[1] and not HEX40.fullmatch(p[1])})
    res = {}
    with concurrent.futures.ThreadPoolExecutor(jobs) as ex:
        for p, c in zip(todo, ex.map(lambda p: ls_remote(*p), todo)):
            res[p] = c
    return res


# ---------------------------------------------------------------------------------------------
# generate

def component_sources(r):
    """the recipe's git sources [(url, ref)], the kernel fork's series as its commit"""
    out = []
    fork = None
    if r["fork_commit"]:
        for s in r["sources"]:
            p = parse_source(s)
            if p and "/releases/download/" in s:
                fork = p[0]
                break
        if not fork:
            m = re.match(r"^(https://github\.com/[^/]+/[^/]+)", r["url"])
            fork = m.group(1) if m else None
        if fork:
            out.append((fork, r["fork_commit"]))
    for s in r["sources"]:
        p = parse_source(s)
        if not p or (fork and p[0] == fork):
            continue
        if p not in out:
            out.append(p)
    return out


def generate(a):
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    builder_url = f"https://github.com/{a.builder_repo}"
    recipes = read_recipes(a.recipes)
    indexes = {}
    for spec in a.index or []:
        arch, path = spec.split("=", 1)
        indexes[arch] = read_index(path)

    checkouts = []      # (name, url, ref, commit, recipes)
    src_of = {}
    if a.target:
        repos, src_of = read_target(a.target)
        given = dict(s.split("=", 1) for s in a.checkout or [])
        refs = {}
        # setup.sh's record of the build's checkouts: "name url ref commit"
        for path in a.sources or []:
            for ln in open(path):
                p = ln.split()
                if len(p) == 4:
                    refs[p[0]] = p[2]
                    given.setdefault(p[0], p[3])
        for name, url, branch, rdir in repos:
            ref = refs.get(name) or os.environ.get(ref_var(name)) or branch
            commit = given.get(name) or (ref if HEX40.fullmatch(ref) else None)
            # built from an exact commit: the ref is the target's branch (where releases take it from)
            if HEX40.fullmatch(ref):
                ref = branch
            checkouts.append([name, url, ref, commit, rdir])

    # all (url, ref) to resolve
    pairs = []
    for r in recipes:
        r["git"] = component_sources(r)
        pairs += r["git"]
    pairs += [(c[1], c[2]) for c in checkouts if not c[3]]
    resolved = {} if a.no_resolve else resolve_all(pairs)

    def source_entry(url, ref):
        commit = ref if HEX40.fullmatch(ref or "") else resolved.get((url, ref))
        return {"repo": url, "owned": owned(url), "commit": commit,
                "ref": None if commit == ref else ref}

    notes = []
    components = []

    def packages(origin, recipe_version=None):
        """the origin's packages in each index: per name the newest build (an index may keep
        older versions); a main package at another version than the recipe's is noted"""
        pk = []
        for arch, idx in sorted(indexes.items()):
            newest = {}
            for n, v, _, t in idx.get(origin, []):
                if n not in newest or t > newest[n][1]:
                    newest[n] = (v, t)
            for n, (v, _) in sorted(newest.items()):
                # arch: the repository's (a noarch package is in each)
                pk.append({"name": n, "version": v, "arch": arch})
                if recipe_version and n == origin and v != recipe_version:
                    notes.append(f"{origin} ({arch}): published {v}, the recipe has {recipe_version}"
                                 " (its last build failed, or it is pending)")
        return pk

    by_name = {r["name"]: r for r in recipes}
    # the checkouts' packages (--src builds), the recipe in nura-builds or in the checkout
    for name, url, ref, commit, rdir in checkouts:
        commit = commit or resolved.get((url, ref))
        origins = sorted(o for o, repo in src_of.items() if repo == name)
        if not origins and rdir != "-":
            origins = [name]
        for origin in origins:
            r = by_name.get(origin)
            c = {"name": origin, "from": "checkout",
                 "recipe": r["path"] if r else f"{url}/tree/{commit or ref}/{rdir}" if rdir != "-" else None,
                 "recipe_version": r["version"] if r else None,
                 "repo": url, "owned": owned(url), "commit": commit, "ref": ref if ref != commit else None}
            if r:
                extra = [source_entry(*p) for p in r["git"] if p[0] != url]
                if extra:
                    c["sources"] = extra
                r["done"] = True
            # (no version check: a checkout build has the commit's version, not the recipe's)
            c["packages"] = packages(origin)
            components.append(c)
    for r in recipes:
        if r.get("done"):
            continue
        git = [source_entry(*p) for p in r["git"]]
        # the primary source: the recipe's url's repository, else the first one
        prim = next((g for g in git if g["repo"].rstrip("/") == r["url"].rstrip("/").removesuffix(".git")),
                    git[0] if git else None)
        c = {"name": r["name"], "recipe": r["path"], "recipe_version": r["version"]}
        if prim:
            c.update({"from": "recipe", **prim})
            rest = [g for g in git if g is not prim]
            if r["branch"] and not prim["ref"]:
                c["ref"] = r["branch"]
            if r["fork_branch"] and prim["commit"] == r["fork_commit"]:
                c["ref"] = r["fork_branch"]
            if rest:
                c["sources"] = rest
        elif any("://" in s for s in r["sources"]):
            url = next(s.split("::", 1)[-1] for s in r["sources"] if "://" in s)
            c.update({"from": "tarball", "repo": None, "owned": False, "commit": None, "ref": None, "url": url})
        else:
            # only files in the builder's repository
            c.update({"from": "builder", "repo": builder_url, "owned": owned(builder_url),
                      "commit": a.builder_commit, "ref": None})
        c["packages"] = packages(r["name"], r["version"])
        if indexes and not c["packages"]:
            continue        # not published (another target's, not built for these architectures)
        components.append(c)
    components.sort(key=lambda c: (not c["owned"], c["name"]))
    for c in components:
        for e in [c] + c.get("sources", []):
            if e.get("repo") and e.get("ref") and not e.get("commit"):
                notes.append(f"{c['name']}: {e['repo']} {e['ref']} not resolved to a commit")

    builder = {"repo": a.builder_repo, "url": builder_url, "commit": a.builder_commit}
    if a.run:
        builder["run"] = a.run
    if a.runs:
        builder["runs"] = json.load(open(a.runs))
    m = {"schema": SCHEMA, "release": a.release, "date": now, "builder": builder}
    if a.trigger:
        comp, commit = a.trigger.split("=", 1)
        m["trigger"] = {"component": comp, "commit": commit}
    m["arches"] = sorted(indexes)
    m["components"] = components
    m["images"] = json.load(open(a.images)) if a.images else []
    if a.dry_run:
        # a zynthian-ease dry run: built, not published (the packages: the published index with
        # the run's packages on top)
        m["dry_run"] = True
    m["notes"] = notes
    out = open(a.output, "w") if a.output and a.output != "-" else sys.stdout
    json.dump(m, out, indent=1)
    out.write("\n")
    for n in notes:
        warn(n)


# ---------------------------------------------------------------------------------------------
# images

def images(a):
    out = []
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    for f in a.files:
        if not os.path.isfile(f):
            continue
        h = hashlib.sha256()
        with open(f, "rb") as fh:
            for chunk in iter(lambda: fh.read(1 << 20), b""):
                h.update(chunk)
        name = os.path.basename(f)
        # the package list of the image's rootfs: <prefix>.packages.txt, the longest prefix
        d = os.path.dirname(f) or "."
        lists = sorted((p for p in os.listdir(d) if p.endswith(".packages.txt")
                        and name.startswith(p[:-len(".packages.txt")])), key=len)
        pk = []
        if lists:
            for ln in open(os.path.join(d, lists[-1])):
                parts = ln.split()
                if len(parts) >= 2:
                    pk.append({"name": parts[0], "version": parts[1],
                               **({"arch": parts[2]} if len(parts) > 2 else {})})
        else:
            warn(f"{name}: no package list beside it")
        e = {"name": name, "size": os.path.getsize(f), "sha256": h.hexdigest(),
             "date": a.date or now}
        if a.arch:
            e["arch"] = a.arch
        e["packages"] = pk
        out.append(e)
    json.dump(out, sys.stdout, indent=1)
    sys.stdout.write("\n")


# ---------------------------------------------------------------------------------------------
# resolve

def resolve(a):
    repos, _ = read_target(a.target)
    given = dict(s.split("=", 1) for s in a.ref or [])
    words, lines = [], []
    for name, url, branch, _ in repos:
        ref = given.get(name) or os.environ.get(ref_var(name)) or branch
        commit = ref if HEX40.fullmatch(ref) else ls_remote(url, ref)
        if not commit:
            sys.exit(f"release-manifest: {name}: {url} {ref} not found")
        words.append(f"{ref_var(name)}={commit}")
        lines.append(f"{name} {url} {ref} {commit}\n")
        warn(f"{name}: {ref} -> {commit}")
    if a.sources_out:
        # setup.sh's sources.txt format, for generate --sources
        open(a.sources_out, "w").writelines(lines)
    print(" ".join(words))


# ---------------------------------------------------------------------------------------------
# pins

def repo_url(repo):
    """https://github.com/<owner>/<repo> of "owner/repo" or a URL"""
    repo = repo.rstrip("/").removesuffix(".git")
    return repo if "://" in repo else f"https://github.com/{repo}"


def pins(a):
    """a release's components ({name: {repo, commit, ref}}): the target's checkouts are built at
    the commit (written to --checkout-refs as NAME=SHA lines for resolve --ref); every other
    component needs a recipe of that name whose source in the component's repository is pinned
    at exactly that commit (a tag is resolved). Exit 1 when one isn't."""
    comps = json.load(open(a.components))
    checkouts = {}
    if a.target:
        checkouts = {name: url for name, url, _, _ in read_target(a.target)[0]}
    recipes = {r["name"]: r for r in read_recipes(a.recipes)}
    problems, refs, todo = [], [], []
    for name, c in sorted(comps.items()):
        repo, want, wref = repo_url(c.get("repo", "")), c.get("commit") or "", c.get("ref")
        if not HEX40.fullmatch(want):
            problems.append(f"{name}: no commit in the request ({want!r})")
            continue
        if name in checkouts:
            if repo_url(checkouts[name]) != repo:
                problems.append(f"{name}: the target checks out {checkouts[name]}, the release names {repo}")
            else:
                refs.append(f"{name}={want}")
                print(f"{name}: checkout of {repo} at {want[:12]} ({wref or 'commit'})")
            continue
        r = recipes.get(name)
        if not r:
            problems.append(f"{name}: no recipe of that name in {', '.join(a.recipes)}")
            continue
        prim = next((p for p in component_sources(r) if repo_url(p[0]) == repo), None)
        if not prim:
            problems.append(f"{name}: the recipe {r['path']} doesn't build from {repo}")
            continue
        todo.append((name, r, prim, want, wref))
    resolved = resolve_all([t[2] for t in todo])
    for name, r, (url, ref), want, wref in todo:
        have = ref if HEX40.fullmatch(ref) else resolved.get((url, ref))
        if have == want:
            print(f"{name}: {r['path']} {r['version']} pins {want[:12]} ({ref if ref != have else 'commit'}), as asked")
        else:
            shown = ref if ref == have or not have else f"{ref} = {have}"
            problems.append(f"{name}: the recipe {r['path']} ({r['version']}) builds {shown or '?'}, the release "
                            f"wants {want} ({wref or 'commit'}): recipe-move.py didn't move it (its error above; "
                            "an older commit can't be moved to) - move the recipe by a commit")
    if a.checkout_refs:
        with open(a.checkout_refs, "w") as f:
            f.writelines(x + "\n" for x in refs)
    for p_ in problems:
        print(f"::error::{p_}")
    if problems:
        sys.exit(1)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    g = sub.add_parser("generate")
    g.add_argument("--recipes", nargs="+", default=["aports", "devices"], help="recipe directories")
    g.add_argument("--target", help="targets/<target>.sh: the source checkouts (nura-builds)")
    g.add_argument("--checkout", action="append", metavar="NAME=SHA", help="a checkout's commit")
    g.add_argument("--sources", action="append", metavar="FILE",
                   help="setup.sh's sources.txt (the checkouts' refs and commits)")
    g.add_argument("--index", action="append", metavar="ARCH=PATH", help="a published index")
    g.add_argument("--images", help="images JSON (the images subcommand)")
    g.add_argument("--builder-repo", default=os.environ.get("GITHUB_REPOSITORY", "hjanetzek/nura-builds"))
    g.add_argument("--builder-commit", default=os.environ.get("GITHUB_SHA"))
    g.add_argument("--run", help="the run's URL")
    g.add_argument("--runs", help="JSON list of the build runs ({arch, run, commit})")
    g.add_argument("--release", help="the zynthian-ease release name (ease-YYYY-MM-DD[-N])")
    g.add_argument("--trigger", metavar="COMPONENT=SHA")
    g.add_argument("--dry-run", action="store_true", help="a dry run's manifest (\"dry_run\": true)")
    g.add_argument("--no-resolve", action="store_true", help="don't resolve tags/branches (no network)")
    g.add_argument("-o", "--output")
    i = sub.add_parser("images")
    i.add_argument("--arch")
    i.add_argument("--date")
    i.add_argument("files", nargs="*")
    r = sub.add_parser("resolve")
    r.add_argument("--target", required=True)
    r.add_argument("--ref", action="append", metavar="NAME=REF")
    r.add_argument("--sources-out", metavar="FILE", help="also as a sources.txt (name url ref commit)")
    n = sub.add_parser("pins")
    n.add_argument("--components", required=True, metavar="JSON", help="{name: {repo, commit, ref}}")
    n.add_argument("--recipes", nargs="+", default=["aports", "devices"], help="recipe directories")
    n.add_argument("--target", help="targets/<target>.sh: its checkouts are built at the commit")
    n.add_argument("--checkout-refs", metavar="FILE", help="the checkouts' NAME=SHA lines")
    a = p.parse_args()
    if a.cmd == "generate" and not a.builder_commit:
        a.builder_commit = subprocess.run(["git", "-C", ROOT, "rev-parse", "HEAD"], capture_output=True,
                                          text=True).stdout.strip() or None
    {"generate": generate, "images": images, "resolve": resolve, "pins": pins}[a.cmd](a)


if __name__ == "__main__":
    main()
