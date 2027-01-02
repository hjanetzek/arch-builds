#!/usr/bin/env python3
"""Put a kernel fork branch's patch series into a kernel PKGBUILD.

The PKGBUILD variant of nura-builds' tools/kernel-fork-patches.py (docs/kernel-fork.md there). The
device kernels live in github.com/hjanetzek/linux, one branch per device and kernel release
(linux-xiaomi-hermes-7.3.6); the fork's CI publishes each pushed commit's series
(git format-patch --zero-commit --no-numbered --no-signature of upstream-<version>..branch) as
<branch>-<sha12>.tar.gz in the release series/<branch>. The recipes build kernel.org's tarball plus
that series as numbered patch files in the recipe directory.

  tools/kernel-fork-pkgbuild.py RECIPE_DIR [--branch BRANCH] [--commit SHA] [--series FILE]
                                [--bump] [--pkgver V] [--fork OWNER/REPO]

What it does to RECIPE_DIR/PKGBUILD:
- the series of BRANCH (default: the PKGBUILD's _fork_branch) at SHA (default: the branch's tip
  on the fork, git ls-remote) from the release asset (cached in cache/series/), or a local
  tarball (--series; its series.env must name the commit);
- patch mode (no _fork_series= in the PKGBUILD; linux-xiaomi-hermes): removes the recipe's old
  NNNN-*.patch files and copies the new ones; source=(): the .patch entries replaced by the new
  series, where the old ones were (or after the first entry, the tarball); other entries stay;
- series mode (a _fork_series= line; linux-rpi4-rt, linux-odroid-n2-rt; nura-builds' linux-rpi-rt
  does the same): the recipe pins the series tarball itself, the fork's release asset, which is
  byte-reproducible and never replaced: _fork_series= its URL, source=() has the entry
  "$_fork_series" (added after the first entry when missing; the old .patch entries and files are
  removed), its sha512 from the local tarball; prepare() applies $srcdir/patches/*.patch;
- _fork_branch=, _fork_commit=; pkgver= from --pkgver or the branch name (the part after the last "-");
- with --bump, pkgrel=: 1 for a new pkgver, +1 for a new commit, unchanged commit: exit 3;
- sha512sums=(): local files hashed, downloads keep their old sum (matched by file name) or are
  downloaded once and hashed (a new kernel release), SKIP stays SKIP.

The PKGBUILD's source=( and sha512sums=( must be multi-line arrays ending in ")" on the line of
their last entry (as written by this tool).
"""
import argparse, hashlib, os, re, shutil, subprocess, sys, tarfile, tempfile
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FORK = "hjanetzek/linux"
PATCH = re.compile(r"^\d{4}-.*\.patch$")


def sha512(path):
    h = hashlib.sha512()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def bash_arrays(recipe, names):
    """the PKGBUILD's arrays, as makepkg sees them (sourced in bash)"""
    script = "set +u; cd \"$1\"; . ./PKGBUILD\n" + "".join(
        f'printf "%s\\0" "{n}" "${{#{n}[@]}}" "${{{n}[@]}}"\n' for n in names)
    out = subprocess.run(["bash", "--noprofile", "--norc", "-c", script, "-", recipe],
                         check=True, capture_output=True).stdout.decode().split("\0")[:-1]
    res, i = {}, 0
    while i < len(out):
        n, c = out[i], int(out[i + 1])
        res[n] = out[i + 2:i + 2 + c]
        i += 2 + c
    return res


def set_var(s, var, val, after="pkgrel"):
    if re.search(rf"^{var}=", s, re.M):
        return re.sub(rf"^{var}=.*$", f"{var}={val}", s, count=1, flags=re.M)
    return re.sub(rf"^({after}=.*)$", rf"\1\n{var}={val}", s, count=1, flags=re.M)


def array_block(s, name):
    """(start, end) of NAME=( ... ) up to the closing parenthesis"""
    m = re.search(rf"^{name}=\((.*?)\)\s*$", s, re.M | re.S)
    if not m:
        sys.exit(f"no {name}=( ... ) in the PKGBUILD")
    return m.start(), m.end()


def fetch_series(fork, branch, commit):
    name = f"{branch}-{commit[:12]}.tar.gz"
    cache = os.path.join(ROOT, "cache", "series")
    os.makedirs(cache, exist_ok=True)
    path = os.path.join(cache, name)
    if not os.path.exists(path):
        url = f"https://github.com/{fork}/releases/download/series/{branch}/{name}"
        print(f"downloading {url}")
        try:
            with urllib.request.urlopen(url) as r, open(path + ".part", "wb") as f:
                shutil.copyfileobj(r, f)
        except OSError as e:
            sys.exit(f"{url}: {e} (has the fork's CI published this commit's series?)")
        os.rename(path + ".part", path)
    return path


def extract_series(tarball, commit, dest):
    """the patch files of the tarball into dest (only plain NNNN-*.patch files are taken)"""
    env = {}
    with tarfile.open(tarball) as t:
        for m in t.getmembers():
            base = os.path.basename(m.name)
            if not m.isfile():
                continue
            if base == "series.env":
                for line in t.extractfile(m).read().decode().splitlines():
                    if "=" in line:
                        k, v = line.split("=", 1)
                        env[k.strip()] = v.strip()
            elif PATCH.match(base):
                with open(os.path.join(dest, base), "wb") as f:
                    f.write(t.extractfile(m).read())
    if env.get("SHA") and not env["SHA"].startswith(commit) and not commit.startswith(env["SHA"]):
        sys.exit(f"{tarball}: series.env names {env['SHA'][:12]}, not {commit[:12]}")
    return env


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("recipe")
    ap.add_argument("--branch")
    ap.add_argument("--commit")
    ap.add_argument("--series", help="a local series tarball instead of the release asset")
    ap.add_argument("--fork", default=FORK)
    ap.add_argument("--bump", action="store_true")
    ap.add_argument("--pkgver", help="pkgver (default: from the branch name)")
    a = ap.parse_args()

    recipe = os.path.abspath(a.recipe)
    pkgbuild = os.path.join(recipe, "PKGBUILD")
    s = open(pkgbuild).read()
    old = bash_arrays(recipe, ["source", "sha512sums", "pkgver", "pkgrel", "_fork_branch",
                               "_fork_commit"])
    one = lambda n: old[n][0] if old[n] else ""
    branch = a.branch or one("_fork_branch")
    if not branch:
        sys.exit("no --branch and no _fork_branch in the PKGBUILD")
    m = re.match(r"^.*-(\d+\.\d+(?:\.\d+)?(?:_rc\d+)?)$", branch)
    if not m and not a.pkgver:
        sys.exit(f"{branch}: no kernel version at the end of the branch name (--pkgver)")
    pkgver = a.pkgver or m.group(1)

    commit = a.commit
    remote = subprocess.run(["git", "ls-remote", f"https://github.com/{a.fork}",
                             f"refs/heads/{branch}"], check=True, capture_output=True,
                            text=True).stdout.split()
    if not commit:
        if not remote:
            sys.exit(f"{branch} isn't on {a.fork}")
        commit = remote[0]
    elif len(commit) != 40:
        sys.exit("--commit: the full 40-hex SHA")
    elif remote and remote[0] != commit:
        print(f"note: {branch} is at {remote[0][:12]} on {a.fork}, packaging {commit[:12]}")

    tarball = a.series or fetch_series(a.fork, branch, commit)
    if a.bump:
        if pkgver != one("pkgver"):
            rel = "1"
        elif commit != one("_fork_commit"):
            rel = str(int(one("pkgrel")) + 1)
        else:
            print(f"{pkgbuild}: already at {commit[:12]}")
            sys.exit(3)
        s = re.sub(r"^pkgrel=.*$", f"pkgrel={rel}", s, count=1, flags=re.M)

    series_mode = re.search(r"^_fork_series=", s, re.M) is not None
    series_url = f"https://github.com/{a.fork}/releases/download/series/{branch}/{branch}-{commit[:12]}.tar.gz"
    with tempfile.TemporaryDirectory() as tmp:
        extract_series(tarball, commit, tmp)
        patches = sorted(f for f in os.listdir(tmp) if PATCH.match(f))
        if not patches:
            sys.exit(f"{tarball}: no patches")
        for f in os.listdir(recipe):
            if PATCH.match(f):
                os.remove(os.path.join(recipe, f))
        if not series_mode:
            for f in patches:
                shutil.copy(os.path.join(tmp, f), recipe)

    s = re.sub(r"^pkgver=.*$", f"pkgver={pkgver}", s, count=1, flags=re.M)
    s = set_var(s, "_fork_branch", branch)
    s = set_var(s, "_fork_commit", commit, after="_fork_branch")
    if series_mode:
        s = set_var(s, "_fork_series", f'"{series_url}"', after="_fork_commit")

    # source=(): the entries as written (one per line), the series where the old one was
    st, en = array_block(s, "source")
    body = s[st:en]
    lines = body[len("source=("):body.rstrip().rindex(")")].split("\n")
    entries = [l.strip() for l in lines if l.strip()]
    is_patch = lambda e: PATCH.match(e.strip("'\"").split("::")[0].rsplit("/", 1)[-1])
    first = next((i for i, e in enumerate(entries) if is_patch(e)), None)
    keep = [e for e in entries if not is_patch(e)]
    at = len([e for e in entries[:first] if not is_patch(e)]) if first is not None else 1
    if series_mode:
        if not any("$_fork_series" in e or "${_fork_series}" in e for e in keep):
            keep[at:at] = ['"$_fork_series"']
    else:
        keep[at:at] = patches
    s = s[:st] + "source=(" + "\n\t".join(keep) + ")" + s[en:]
    open(pkgbuild, "w").write(s)

    # sha512sums=(): from the expanded new source array
    fname = lambda src: src.split("::")[0] if "::" in src else src.rsplit("/", 1)[-1]
    known = {fname(src): h for src, h in zip(old["source"], old["sha512sums"])}
    new = bash_arrays(recipe, ["source"])["source"]
    sums = []
    for src in new:
        name = fname(src)
        url = src.split("::", 1)[1] if "::" in src else src
        if "://" not in url:
            sums.append(sha512(os.path.join(recipe, name)))
        elif series_mode and url == series_url:
            sums.append(sha512(tarball))
        elif url.startswith("git+") or known.get(name) == "SKIP":
            sums.append("SKIP")
        elif name in known:
            sums.append(known[name])
        else:
            print(f"downloading {url} for its sha512")
            h = hashlib.sha512()
            with urllib.request.urlopen(url) as r:
                for b in iter(lambda: r.read(1 << 20), b""):
                    h.update(b)
            sums.append(h.hexdigest())
    st, en = array_block(s, "sha512sums")
    s = s[:st] + "sha512sums=(" + "\n\t".join(f"'{h}'" for h in sums) + ")" + s[en:]
    open(pkgbuild, "w").write(s)
    rel = re.search(r"^pkgrel=(\S+)", s, re.M).group(1)
    print(f"{pkgbuild}: {pkgver}-{rel}, {len(patches)} patches of {branch} ({commit[:12]})"
          + (f", series mode ({series_url.rsplit('/', 1)[1]})" if series_mode else ""))


if __name__ == "__main__":
    main()
