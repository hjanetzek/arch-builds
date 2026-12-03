#!/usr/bin/env python3
"""Convert a nura-builds recipe (an Alpine/postmarketOS APKBUILD) into an Arch PKGBUILD.

    tools/apk2pkg.py APKBUILD-DIR OUT-DIR [--depmap tools/depmap.tsv] [--known FILE]

Writes OUT-DIR/PKGBUILD, copies the recipe's local source files (patches, data files), turns
Alpine install scripts into a pacman .install file, and lists what it couldn't map in
OUT-DIR/CONVERT-NOTES. It is a starting point for a hand review (skill apkbuild-to-pkgbuild),
not a build step.

The APKBUILD is parsed by sourcing it in bash (with $srcdir/$pkgdir/$startdir set to markers),
not with regexes: variable values come from bash. Function bodies are copied verbatim from the
file (bash's `declare -F` with extdebug gives the line a function starts at; it ends at the next
line that is just "}"), then adapted: default_prepare becomes explicit `patch` calls, a cd into
the builddir is added, amove/$subpkgdir become moves out of a staging directory in split
packages.

--known FILE: a list of Arch package names (and provides), one per line (e.g. `pacman -Slq` in a
container); dependency names not in it are reported in CONVERT-NOTES.
"""

import argparse
import os
import re
import shutil
import subprocess
import sys

SRCDIR = "@@SRCDIR@@"
PKGDIR = "@@PKGDIR@@"
STARTDIR = "@@STARTDIR@@"
SUBPKGDIR = "@@SUBPKGDIR@@"

ALL_ARCHES = ["x86_64", "aarch64", "armv7h"]
ARCH_MAP = {"x86_64": "x86_64", "aarch64": "aarch64", "armv7": "armv7h"}

# APKBUILD variables the converter knows; other non-underscore ones are reported.
KNOWN_VARS = {
    "pkgname", "pkgver", "pkgrel", "pkgdesc", "url", "arch", "license", "depends",
    "makedepends", "checkdepends", "depends_dev", "makedepends_build", "makedepends_host",
    "install", "triggers", "subpackages", "source", "sha512sums", "builddir", "options",
    "replaces", "provides", "provider_priority", "replaces_priority", "install_if",
    "pkgusers", "pkggroups", "maintainer", "_pmb_groups",
}

# Alpine install-script suffix -> pacman .install function
INSTALL_FUNCS = {
    "pre-install": "pre_install", "post-install": "post_install",
    "pre-upgrade": "pre_upgrade", "post-upgrade": "post_upgrade",
    "pre-deinstall": "pre_remove", "post-deinstall": "post_remove",
}

# Alpine's standard subpackage suffixes whose default split functions Arch doesn't need
# (headers, docs, OpenRC, translations, debug info stay in / leave the main package).
DROP_SPLITS = ("-dev", "-doc", "-openrc", "-lang", "-dbg", "-static", "-bash-completion",
               "-zsh-completion", "-fish-completion")

# Words in function bodies that need a look on Arch.
SUSPICIOUS = [
    (r"\bobjcopy\b|logue_prefix|ld -r\b", "objcopy/ld -r tricks: Arch builds with LTO (options=(!lto) if they fail)"),
    (r"\babuild-meson\b", "abuild-meson: use arch-meson"),
    (r"\bgpep517\b", "gpep517: Arch uses python -m build --wheel --no-isolation / python -m installer"),
    (r"\bdefault_(dev|doc|lang|openrc)\b", "abuild default_* split helper: no makepkg equivalent"),
    (r"\$\{?(CBUILD|CHOST|CTARGET|CTARGET_ARCH|CROSS_COMPILE)\b", "Alpine cross-compile variable"),
    (r"\$\{?JOBS\b", "$JOBS: abuild's job count (makepkg: MAKEFLAGS, or $(nproc))"),
    (r"\$\{?CARCH\b", "$CARCH: Arch values are x86_64, aarch64, armv7h (Alpine: armv7, armhf)"),
    (r"\bmusl\b", "mentions musl: a musl-only workaround can go on glibc"),
    (r"^\s*apk\b|\bapk (add|del|fix|info)\b", "calls apk"),
    (r"/etc/udev/rules\.d", "udev rule in /etc (postmarketOS mkinitfs trigger): Arch ships them in /usr/lib/udev/rules.d"),
    (r"\bpostmarketos\b|\bdeviceinfo\b|\bmkinitfs\b", "postmarketOS-specific"),
]

DUMP_SCRIPT = r'''
set -e
__before=" $(compgen -v | tr '\n' ' ') "
srcdir=@@SRCDIR@@ pkgdir=@@PKGDIR@@ startdir=@@STARTDIR@@ subpkgdir=@@SUBPKGDIR@@
CARCH=x86_64 CBUILD=x86_64-alpine-linux-musl CHOST=x86_64-alpine-linux-musl CTARGET_ARCH=x86_64
__before="$__before srcdir pkgdir startdir subpkgdir CARCH CBUILD CHOST CTARGET_ARCH __before "
. ./APKBUILD
for __v in $(compgen -v); do
	case "$__before" in *" $__v "*) continue ;; esac
	case "$__v" in BASH*|FUNCNAME|PIPESTATUS|_|__v) continue ;; esac
	printf 'V\0%s\0%s\0' "$__v" "${!__v}"
done
shopt -s extdebug
for __f in $(compgen -A function); do
	set -- $(declare -F "$__f")
	printf 'F\0%s\0%s\0' "$1" "$2"
done
'''


def dump_apkbuild(recipe_dir):
    """Source the APKBUILD in a clean bash; return (variables, {function: start line})."""
    env = {"PATH": "/usr/bin:/bin", "HOME": "/nonexistent", "LC_ALL": "C"}
    out = subprocess.run(["bash", "--noprofile", "--norc", "-c", DUMP_SCRIPT],
                         cwd=recipe_dir, env=env, capture_output=True, check=False)
    if out.returncode != 0:
        sys.exit(f"sourcing {recipe_dir}/APKBUILD failed:\n{out.stderr.decode()}")
    fields = out.stdout.decode().split("\0")
    variables, functions = {}, {}
    i = 0
    while i + 2 < len(fields):
        kind, name, value = fields[i:i + 3]
        if kind == "V":
            variables[name] = value
        elif kind == "F":
            functions[name] = int(value)
        i += 3
    return variables, functions


def function_text(lines, start):
    """The body lines of the function defined at (1-based) line `start`, up to the next '}'."""
    head = lines[start - 1]
    if head.rstrip().endswith("}") and "{" in head:  # one-liner: name() { ...; }
        inner = head[head.index("{") + 1:head.rstrip().rindex("}")].strip().rstrip(";")
        return ["\t" + inner]
    body = []
    for line in lines[start:]:
        if line.rstrip() == "}":
            return body
        body.append(line)
    sys.exit(f"function at line {start}: no closing '}}' found")


def comments_before(lines, idx):
    """Comment lines directly above line index idx (0-based)."""
    out = []
    j = idx - 1
    while j >= 0 and lines[j].startswith("#"):
        out.insert(0, lines[j])
        j -= 1
    return out


def assignment_lines(lines):
    """{variable: 0-based line index} of top-level assignments (only to place comments and order
    the underscore variables; the values come from bash)."""
    pos = {}
    for i, line in enumerate(lines):
        m = re.match(r"([A-Za-z_][A-Za-z0-9_]*)=", line)
        if m and m.group(1) not in pos:
            pos[m.group(1)] = i
    return pos


class Unexpander:
    """Turns expanded strings back into ones using $pkgname, $pkgver, $_commit etc., so that a
    version or commit bump changes one line. Replacing a value by a reference to a variable with
    that value is always correct; ${} is used where the next character would join the name."""

    def __init__(self, variables):
        cand = []
        for name, value in variables.items():
            if name.startswith("_") and not name.startswith("__") and len(value) >= 4 \
                    and "\n" not in value and " " not in value:
                cand.append((name, value))
        for name in ("pkgname", "pkgver"):
            if len(variables.get(name, "")) >= 3:
                cand.append((name, variables[name]))
        cand.sort(key=lambda nv: -len(nv[1]))
        self.cand = cand

    def __call__(self, s):
        s = s.replace(SRCDIR, "${srcdir}").replace(STARTDIR, "${startdir}")
        for name, value in self.cand:
            pat = re.compile(r"(?<![A-Za-z0-9$])" + re.escape(value) + r"(?![A-Za-z0-9])")
            s = pat.sub("${" + name + "}", s)
        # ${x} -> $x where nothing joins the name
        return re.sub(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}(?![A-Za-z0-9_])", r"$\1", s)


def bash_dq(s):
    """Double-quoted bash string keeping $references."""
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("`", "\\`") + '"'


def bash_sq(s):
    return "'" + s.replace("'", "'\\''") + "'"


def bash_array(name, items, quote=bash_sq):
    if not items:
        return None
    one = f"{name}=(" + " ".join(quote(x) for x in items) + ")"
    if len(one) <= 100:
        return one
    pad = " " * (len(name) + 2)
    return f"{name}=(" + quote(items[0]) + "".join("\n" + pad + quote(x) for x in items[1:]) + ")"


def load_depmap(path):
    m = {}
    with open(path) as f:
        for line in f:
            line = line.split("#", 1)[0].rstrip("\n")
            if not line.strip():
                continue
            parts = line.split("\t")
            if len(parts) < 2:
                parts = line.split()
            if len(parts) >= 2:
                m[parts[0].strip()] = parts[1].strip()
    return m


class DepMapper:
    def __init__(self, depmap, known, notes):
        self.depmap, self.known, self.notes = depmap, known, notes

    def map_one(self, dep, field):
        """Alpine dependency -> Arch name ('' to drop)."""
        if dep.startswith("!"):
            self.notes.append(f"{field}: conflict marker {dep} dropped (Arch: conflicts=)")
            return ""
        m = re.match(r"([^<>=~]+)(.*)", dep)
        name, ver = m.group(1), m.group(2)
        if name in self.depmap:
            out = self.depmap[name]
        elif name.startswith(("so:", "cmd:", "pc:")):
            self.notes.append(f"{field}: {dep} not in depmap.tsv: find the Arch package "
                              f"(pacman -F in a container) and add it")
            return name
        else:
            base = name
            for suf in ("-dev", "-libs", "-static"):
                if base.endswith(suf):
                    base = base[:-len(suf)]
                    break
            if base in self.depmap:
                out = self.depmap[base]
            elif base.startswith("py3-"):
                out = "python-" + base[4:]
            else:
                out = base
        if out == "-":
            if field in ("depends", "makedepends", "checkdepends"):
                self.notes.append(f"{field}: {dep} dropped (base, base-devel or glibc has it; "
                                  f"a comment about it may be left over)")
            return ""
        if self.known is not None and out not in self.known:
            self.notes.append(f"{field}: {dep} -> {out}: not an Arch package (or provide): "
                              f"check, add to depmap.tsv")
        if ver:
            ver = ver.replace("~", ">=")  # apk's fuzzy ~ is closest to >=
            if re.search(r"-r\d+$", ver):
                ver = re.sub(r"-r\d+$", "", ver)
        return out + ver

    def map_list(self, s, field):
        out = []
        for dep in s.split():
            a = self.map_one(dep, field)
            if a and a not in out:
                out.append(a)
        return out


def map_arch(s, notes):
    toks = s.split()
    neg = {t[1:] for t in toks if t.startswith("!")}
    pos = [t for t in toks if not t.startswith("!")]
    if pos == ["noarch"]:
        return ["any"]
    if "all" in pos:
        arches = list(ALL_ARCHES)
    else:
        arches = [ARCH_MAP[t] for t in pos if t in ARCH_MAP]
        dropped = [t for t in pos if t not in ARCH_MAP]
        if dropped:
            notes.append(f"arch: dropped {' '.join(dropped)} (no Arch / ALARM equivalent)")
    arches = [a for a in arches if not any(ARCH_MAP.get(n) == a for n in neg)]
    return arches


def convert_body(body, unexpand, builddir_expr, staging, is_sub):
    """Adapt a copied function body to makepkg."""
    text = "\n".join(body)
    if staging:
        if is_sub:
            # Alpine: $pkgdir is the main package's directory, $subpkgdir this one's
            text = re.sub(r"\$\{?pkgdir\}?", "$srcdir/staging", text)
            text = re.sub(r"\$\{?subpkgdir\}?", "$pkgdir", text)
            # Alpine: $pkgname is the main package's name in a subpackage function too; makepkg
            # sets it to the package being built: the main name is $pkgbase there
            text = re.sub(r"\$\{?pkgname\}?(?![A-Za-z0-9_])", "$pkgbase", text)
        else:
            text = re.sub(r"\$\{?pkgdir\}?", "$srcdir/staging", text)
    text = re.sub(r"(?m)^(\s*)amove\b", r"\1_amove", text)
    # bare: the reference may sit inside a quoted string already ("$builddir/$d")
    text = re.sub(r"\$\{?builddir\}?", lambda m: builddir_expr, text)
    return text.split("\n")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("recipe")
    ap.add_argument("outdir")
    here = os.path.dirname(os.path.abspath(__file__))
    ap.add_argument("--depmap", default=os.path.join(here, "depmap.tsv"))
    ap.add_argument("--known", help="file with Arch package names, one per line")
    args = ap.parse_args()

    recipe = os.path.abspath(args.recipe)
    apkbuild = os.path.join(recipe, "APKBUILD")
    lines = open(apkbuild).read().split("\n")
    v, funcs = dump_apkbuild(recipe)
    notes = []
    depmap = load_depmap(args.depmap) if os.path.exists(args.depmap) else {}
    known = None
    if args.known:
        known = set(open(args.known).read().split())
    deps = DepMapper(depmap, known, notes)
    unexpand = Unexpander(v)
    apos = assignment_lines(lines)

    pkgname = v["pkgname"]
    group = os.path.basename(os.path.dirname(recipe))
    out = []
    out.append("# Maintainer: arch-builds <https://github.com/hjanetzek/arch-builds>")
    out.append(f"# Converted from nura-builds aports/{group}/{pkgname} "
               f"({v.get('pkgver')}-r{v.get('pkgrel')}) by tools/apk2pkg.py.")
    first = min(apos.values()) if apos else 0
    for line in lines[:first]:
        if line.startswith("#") and not re.match(r"#\s*(Contributor|Maintainer):", line):
            out.append(line)

    def comment(var):
        if var in apos:
            c = comments_before(lines, apos[var])
            # the file's header block is printed already
            if c and apos[var] - len(c) > 0 and apos[var] != first:
                return c
        return []

    # subpackages
    subs = []  # (name, func)
    for sp in v.get("subpackages", "").split():
        parts = sp.split(":")
        name = parts[0].replace(PKGDIR, "")
        func = parts[1] if len(parts) > 1 and parts[1] else None
        if name.startswith(pkgname) and name[len(pkgname):] in DROP_SPLITS and func is None:
            notes.append(f"subpackages: {name} dropped (Arch keeps its files in {pkgname})")
            continue
        if func is None:
            func = name.rsplit("-", 1)[-1] if "-" in name else name
            notes.append(f"subpackages: {name} uses abuild's default function {func}(): "
                         f"write package_{name}() by hand")
        if name.startswith(pkgname) and name[len(pkgname):] in DROP_SPLITS:
            notes.append(f"subpackages: {name} has its own function {func}(): kept as a split; "
                         f"check whether Arch needs it")
        subs.append((name, func))

    # sources and checksums
    sums = {}
    for line in v.get("sha512sums", "").strip().split("\n"):
        p = line.split()
        if len(p) == 2:
            sums[p[1]] = p[0]
    install_scripts = v.get("install", "").split()
    sources, checksums, patches, local_files = [], [], [], []
    for s in v.get("source", "").split():
        fname = s.split("::", 1)[0] if "::" in s else s.rsplit("/", 1)[-1]
        if s in install_scripts or fname in install_scripts:
            continue  # pacman's .install file isn't a source
        if "://" not in s:
            local_files.append(s)
        sources.append(unexpand(s))
        checksums.append(sums.get(fname, "SKIP"))
        if fname not in sums:
            notes.append(f"sha512sums: no checksum for {fname}")
        if fname.endswith((".patch", ".diff")):
            patches.append(fname)

    builddir = v.get("builddir") or f"{SRCDIR}/{pkgname}-{v.get('pkgver')}"
    builddir_expr = unexpand(builddir)

    # underscore variables, in file order
    uvars = sorted((n for n in v if n.startswith("_") and not n.startswith("__")
                    and n != "_pmb_groups"),
                   key=lambda n: apos.get(n, 10**9))
    for n in v:
        if not n.startswith("_") and n not in KNOWN_VARS:
            notes.append(f"variable {n}={v[n]!r}: not converted")
    for n in ("triggers", "install_if", "pkgusers", "pkggroups", "depends_dev",
              "provider_priority", "replaces_priority", "makedepends_build",
              "makedepends_host", "_pmb_groups"):
        if v.get(n, "").strip():
            hint = {
                "triggers": "write an alpm hook (/usr/share/libalpm/hooks/*.hook)",
                "pkgusers": "a sysusers.d file", "pkggroups": "a sysusers.d file",
                "depends_dev": "the -dev split's dependencies: add to depends if headers need them",
                "_pmb_groups": "postmarketOS: handle in the session package",
            }.get(n, "not converted")
            notes.append(f"{n}={v[n].strip()!r}: {hint}")

    # header fields
    if len(subs):
        names = [s[0] for s in subs] + [pkgname]
        out.append("# split package: the main package goes last, after the others have moved "
                   "their files out of the staging directory")
        out.append(f"pkgbase={pkgname}")
        out.append(bash_array("pkgname", names))
    else:
        out.append(f"pkgname={pkgname}")
    for n in uvars:
        out += comment(n)
        val = v[n].replace(SRCDIR, "${srcdir}").replace(STARTDIR, "${startdir}")
        if "\n" in val:
            out.append(f"{n}={bash_sq(val)}")
        else:
            out.append(f"{n}={bash_sq(val) if re.search(r'[^A-Za-z0-9._+/:@%-]', val) else val}")
    out.append(f"pkgver={v['pkgver']}")
    out.append("pkgrel=1")
    out.append(f"pkgdesc={bash_dq(v.get('pkgdesc', ''))}")
    out.append(bash_array("arch", map_arch(v.get("arch", "all"), notes)))
    out.append(f"url={bash_dq(v.get('url', ''))}")
    lic = v.get("license", "").strip()
    if re.search(r"\bcustom\b", lic):
        notes.append(f"license {lic!r}: 'custom' -> LicenseRef-<name>, and install the licence file")
    out.append(bash_array("license", [lic] if lic else []) or "license=()")
    for field in ("depends", "makedepends", "checkdepends"):
        out += comment(field)
        arr = bash_array(field, deps.map_list(v.get(field, ""), field))
        if arr:
            out.append(arr)
    if v.get("provides", "").strip():
        out += comment("provides")
        out.append(bash_array("provides", deps.map_list(v["provides"], "provides")))
        notes.append("provides: add conflicts=() if they replace each other")
    if v.get("replaces", "").strip():
        # Alpine's replaces lets this package overwrite the other's files; pacman's means
        # "obsoletes" (-Syu removes the other package): not the same, left commented out
        out += comment("replaces")
        out.append("# Alpine replaces (may overwrite its files), not pacman's (obsoletes): "
                   + (bash_array("replaces", v["replaces"].split()) or ""))
        notes.append("replaces: commented out: Alpine's means 'may overwrite its files', "
                     "pacman's 'obsoletes it'; use conflicts=/replaces= only for a rename")
    # options
    opts = []
    for o in v.get("options", "").split():
        if o == "!check":
            # makepkg has no such option: check() runs when the PKGBUILD has one (makepkg
            # --nocheck skips it). nura-builds turned it off almost everywhere; try with it on.
            if "check" in funcs:
                notes.append("options: !check dropped; the APKBUILD's check() is kept: remove "
                             "it if the tests can't run on Arch")
        elif o == "!strip":
            opts.append(o)
        else:
            notes.append(f"options: {o} dropped (no makepkg equivalent)")
    if opts:
        out += comment("options")
        out.append(bash_array("options", opts))
    # install scripts
    installs = {}  # owner package -> {func: body}
    for script in install_scripts:
        owner, _, kind = script.rpartition(".")
        if kind not in INSTALL_FUNCS:
            notes.append(f"install: {script}: unknown script type")
            continue
        body = open(os.path.join(recipe, script)).read().rstrip("\n").split("\n")
        if body and body[0].startswith("#!"):
            body = body[1:]
        while body and body[-1].strip() in ("exit 0", ""):
            body.pop()
        installs.setdefault(owner, {})[INSTALL_FUNCS[kind]] = body
        notes.append(f"install: {script} -> {owner}.install {INSTALL_FUNCS[kind]}() (pacman "
                     f"passes the new version as $1, and the old one as $2 on upgrade)")
    # in a split package a global install= would apply to every package: set it in the
    # owner's package function instead
    if pkgname in installs and not subs:
        out.append(f"install={pkgname}.install")
    out += comment("source")
    out.append(bash_array("source", sources, quote=bash_dq) or "source=()")
    out.append(bash_array("sha512sums", checksums) or "sha512sums=()")

    staging = bool(subs)
    if staging:
        out.append("")
        out.append("# Alpine's split model: package() installs everything once (here into "
                   "$srcdir/staging, in the first")
        out.append("# package function makepkg runs, inside fakeroot), subpackages move their "
                   "parts out (amove).")
        out.append("_amove() {")
        out.append("\tlocal p")
        out.append('\tfor p in "$@"; do')
        out.append('\t\tp=${p#/}')
        out.append('\t\tmkdir -p "$pkgdir/$(dirname "$p")"')
        out.append('\t\tmv "$srcdir/staging/$p" "$pkgdir/$(dirname "$p")"/')
        out.append("\tdone")
        out.append("}")

    def fields_in_body(body, name):
        """Alpine string assignments to package fields in a package function -> arrays."""
        body2 = []
        for line in body:
            m = re.match(r'\s*(pkgdesc|depends|provides|replaces|license|install_if)="(.*)"\s*$',
                         line)
            if m:
                key, val = m.groups()
                if key == "pkgdesc":
                    body2.append(f"\tpkgdesc={bash_dq(val)}")
                elif key == "license":
                    body2.append(f"\tlicense=({bash_sq(val)})")
                elif key in ("depends", "provides", "replaces"):
                    items = []
                    for tok in val.split():
                        if re.fullmatch(r"\$\{?[A-Za-z_][A-Za-z0-9_]*\}?", tok):
                            items.append(tok)  # a list in a variable: word-split
                            notes.append(f"subpackage {name}: {key} from {tok}: map its "
                                         f"names by hand")
                        elif "$" in tok:
                            # e.g. "$pkgname=$pkgver-r$pkgrel": Alpine's -rN is pacman's -N
                            items.append(bash_dq(tok.replace("-r$pkgrel", "-$pkgrel")))
                        else:
                            a = deps.map_one(tok, f"{name} {key}")
                            if a:
                                items.append(bash_sq(a))
                    body2.append(f"\t{key}=(" + " ".join(items) + ")")
                else:
                    notes.append(f"subpackage {name}: {key} dropped")
            else:
                if re.search(r'(^|[\s);])(depends|provides|replaces|license|arch|options)=["\']', line):
                    notes.append(f"package {name}: string assignment to an array field "
                                 f"left as it is: {line.strip()}")
                body2.append(line)
        return body2

    def emit_func(name, body, cd=True, extra_top=()):
        out.append("")
        out.append(f"{name}() {{")
        out.extend(extra_top)
        if cd:
            out.append(f"\tcd {bash_dq(builddir_expr)}")
        out.extend(body)
        out.append("}")

    # prepare(): default_prepare -> explicit patches
    patch_lines = [f'\tpatch -Np1 -i "$srcdir/{unexpand(p)}"' for p in patches]
    if "prepare" in funcs:
        body = function_text(lines, funcs["prepare"])
        new = []
        for line in body:
            if line.strip() == "default_prepare":
                new.extend(patch_lines)
            else:
                new.append(line)
        if patches and not any(l.strip() == "default_prepare" for l in body):
            notes.append("prepare() doesn't call default_prepare: patches not applied (as in "
                         "Alpine)")
        emit_func("prepare", convert_body(new, unexpand, builddir_expr, False, False))
    elif patches:
        emit_func("prepare", patch_lines)

    for f in ("build", "check"):
        if f in funcs:
            emit_func(f, convert_body(function_text(lines, funcs[f]), unexpand, builddir_expr,
                                      False, False))
    if not staging:
        if "package" in funcs:
            emit_func("package", fields_in_body(convert_body(
                function_text(lines, funcs["package"]), unexpand, builddir_expr, False, False),
                pkgname))
        else:
            notes.append("no package() function")
    else:
        stage_body = fields_in_body(convert_body(function_text(lines, funcs["package"]), unexpand,
                                  builddir_expr, True, False), pkgname) if "package" in funcs else []
        out.append("")
        out.append("# package() of the APKBUILD, into $srcdir/staging; run once")
        out.append("_stage() {")
        out.append('\t[[ -e $srcdir/staging ]] && return 0')
        out.append('\tmkdir -p "$srcdir/staging"')
        out.append("\t(")
        out.append(f"\tcd {bash_dq(builddir_expr)}")
        out.extend(stage_body)
        out.append("\t)")
        out.append("}")
        for name, func in subs:
            if func not in funcs:
                notes.append(f"subpackage {name}: function {func}() not found")
                body = []
            else:
                body = convert_body(function_text(lines, funcs[func]), unexpand, builddir_expr,
                                    True, True)
            top = ["\t_stage"]
            body2 = fields_in_body(body, name)
            if name in installs:
                body2.insert(0, f"\tinstall={name}.install")
            emit_func(f"package_{name}", body2, cd=False, extra_top=top)
        main_body = ["\t_stage", '\tcp -a "$srcdir/staging"/. "$pkgdir"/']
        if pkgname in installs:
            main_body.insert(0, f"\tinstall={pkgname}.install")
        emit_func(f"package_{pkgname}", main_body, cd=False)

    for f in funcs:
        if f not in ("prepare", "build", "check", "package") and f not in [s[1] for s in subs]:
            notes.append(f"function {f}() not converted (not a known abuild function or "
                         f"subpackage function)")
            emit_func(f, function_text(lines, funcs[f]), cd=False)

    text = "\n".join(out) + "\n"
    if "default_prepare" in text:
        notes.append("default_prepare still referenced")
    for pat, why in SUSPICIOUS:
        for i, line in enumerate(text.split("\n"), 1):
            if re.search(pat, line):
                notes.append(f"PKGBUILD line {i}: {why}: {line.strip()}")
    made = [d for d in deps.map_list(v.get("makedepends", ""), "makedepends")]
    libs = [d for d in v.get("makedepends", "").split() if d.endswith("-dev")]
    notes.append("runtime depends: Alpine adds shared-library dependencies itself, makepkg "
                 "doesn't; add them by hand (namcap on the built package; glibc, and for C++ "
                 "libgcc libstdc++: Arch split gcc-libs)" +
                 (f"; candidates from -dev makedepends: "
                  f"{' '.join(deps.map_one(d, 'hint') for d in libs)}" if libs else ""))
    del made

    os.makedirs(args.outdir, exist_ok=True)
    with open(os.path.join(args.outdir, "PKGBUILD"), "w") as f:
        f.write(text)
    for lf in local_files:
        shutil.copy2(os.path.join(recipe, lf), os.path.join(args.outdir, lf))
    for owner, fns in installs.items():
        with open(os.path.join(args.outdir, f"{owner}.install"), "w") as f:
            f.write(f"# from nura-builds aports/{group}/{pkgname}: "
                    f"{' '.join(s for s in install_scripts if s.startswith(owner + '.'))}\n")
            for fn, body in fns.items():
                f.write(f"\n{fn}() {{\n")
                f.write("\n".join(("\t" + l) if l.strip() else "" for l in body) + "\n}\n")
    with open(os.path.join(args.outdir, "CONVERT-NOTES"), "w") as f:
        f.write(f"# tools/apk2pkg.py notes for {pkgname} (from aports/{group}/{pkgname}); "
                f"review, fix, then delete this file\n")
        seen = set()
        for n in notes:
            if n not in seen:
                seen.add(n)
                f.write(f"- {n}\n")
    print(f"{args.outdir}: PKGBUILD, {len(local_files)} local files, {len(installs)} install "
          f"files, {len(seen)} notes")


if __name__ == "__main__":
    main()
