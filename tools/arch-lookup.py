#!/usr/bin/env python3
"""Look up nura-builds recipes in Arch's official repositories and the AUR.

    tools/arch-lookup.py RECIPE-DIR... > cache/arch-lookup.tsv

For each recipe (a directory with an APKBUILD): its nura-builds version, its patches, then
archlinux.org's package search JSON for name candidates (the name, without -lv2, with .lv2, with
an lv2- prefix, plus the names in EXTRA below), then a keyword search for the base name if none
matched; and the AUR RPC (v5 info) for the same candidates. One request at a time, with a pause
between them. Output: TSV (recipe, group, version, patches, arch matches, keyword hits, aur
matches); docs/arch-differences.md is written from it by hand.
"""

import json
import os
import subprocess
import sys
import time
import urllib.parse
import urllib.request

ARCH = "https://archlinux.org/packages/search/json/"
AUR = "https://aur.archlinux.org/rpc/v5/info"
UA = {"User-Agent": "arch-builds-lookup/1 (package survey)"}
PAUSE = 1.0

# Known upstream names that the name rules don't produce.
EXTRA = {
    "calf-lv2": ["calf"], "guitarix-lv2": ["guitarix"], "geonkick-lv2": ["geonkick"],
    "zam-plugins-lv2": ["zam-plugins"], "dragonfly-reverb-lv2": ["dragonfly-reverb"],
    "infamous-lv2": ["infamousplugins"], "invada-lv2": ["invada-studio-plugins-lv2"],
    "distrho-ports-lv2": ["distrho-ports"], "dpf-plugins-lv2": ["dpf-plugins"],
    "odin2-lv2": ["odin2-synthesizer", "odin2"], "helm-lv2": ["helm-synth", "helm"],
    "swh-lv2": ["swh-plugins"], "x42-plugins": ["x42-plugins"], "artyfx-lv2": ["artyfx", "openav-artyfx"],
    "mda-lv2": ["mda.lv2"], "eq10q-lv2": ["eq10q"], "fluidplug-lv2": ["fluidplug"],
    "surge-xt-lv2": ["surge-xt"], "dexed-lv2": ["dexed"], "amsynth-lv2": ["amsynth"],
    "synthv1-lv2": ["synthv1"], "samplv1-lv2": ["samplv1"], "padthv1-lv2": ["padthv1"],
    "gxplugins-lv2": ["gxplugins.lv2", "guitarix-plugins"], "ams-lv2": ["ams-lv2"],
    "fabla-lv2": ["openav-fabla", "fabla"], "foo-yc20-lv2": ["foo-yc20"],
    "mod-caps-lv2": ["caps-lv2", "caps"], "mod-mda-lv2": ["mda.lv2"],
    "chow-tape-model-lv2": ["chow-tape-model"], "byod-lv2": ["byod"],
    "vaporizer2-lv2": ["vaporizer2"], "neural-amp-modeler-lv2": ["neural-amp-modeler-lv2"],
    "aida-x-lv2": ["aida-x"], "monique-lv2": ["monique-monosynth"],
    "sfizz": ["sfizz", "sfizz-lv2"], "setbfree": ["setbfree"], "puredata": ["pd"],
    "pd-cyclone": ["pd-cyclone"], "pd-iemlib": ["pd-iemlib"], "libgig": ["libgig"],
    "linuxsampler": ["linuxsampler"], "fluid-soundfont": ["soundfont-fluid"],
    "zynaddsubfx": ["zynaddsubfx"], "aeolus": ["aeolus"], "rt-tests": ["rt-tests"],
    "sooperlooper": ["sooperlooper"], "drivenbymoss": ["drivenbymoss", "bitwig-drivenbymoss"],
    "jv880-lv2": ["jv880"], "geonkick": ["geonkick"], "string-machine-lv2": ["string-machine"],
    "punk-console-lv2": ["punk-console"], "regrader-lv2": ["regrader"],
    "talentedhack-lv2": ["talentedhack"], "triceratops-lv2": ["triceratops"],
    "zynthian-jalv": ["jalv"], "pd-osc": ["pd-osc"], "pd-ggee": ["pd-ggee"],
    "ykchorus-lv2": ["ykchorus"], "shiro-lv2": ["shiro-plugins"], "roboverb-lv2": ["roboverb"],
    "miniopl3-lv2": ["miniopl3"], "kr106-lv2": ["kr106"], "jc303-lv2": ["jc303"],
    "lv2-examples": ["lv2"], "abgate-lv2": ["abgate"], "bolliedelay-lv2": ["bolliedelay"],
    "qmidiarp-lv2": ["qmidiarp"], "mod-pitchshifter-lv2": ["mod-pitchshifter"],
    "mod-distortion-lv2": ["mod-distortion"], "ratatouille-lv2": ["ratatouille.lv2"],
    "cloudreverb-lv2": ["cloudreverb"], "granulator-lv2": ["granulator"],
    "chow-centaur-lv2": ["chow-centaur", "chowcentaur"], "ripplerx-lv2": ["ripplerx"],
    "dusk-audio-lv2": ["dusk-audio"], "aether-lv2": ["aether"],
}


def get(url):
    time.sleep(PAUSE)
    req = urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def candidates(name):
    base = name[:-4] if name.endswith("-lv2") else name
    c = [name, base, base + ".lv2", "lv2-" + base, base + "-lv2", base + "-plugins"]
    c += EXTRA.get(name, [])
    out = []
    for x in c:
        if x not in out:
            out.append(x)
    return base, out


def recipe_info(d):
    """pkgver-rpkgrel and the patch names, from sourcing the APKBUILD."""
    script = ('srcdir=/s pkgdir=/p CARCH=x86_64; . ./APKBUILD >/dev/null 2>&1; '
              'printf "%s\\n" "$pkgname" "$pkgver-r$pkgrel"; '
              'for s in $source; do s=${s%%::*}; s=${s##*/}; '
              'case $s in *.patch|*.diff) printf "%s " "$s";; esac; done; echo')
    out = subprocess.run(["bash", "--noprofile", "--norc", "-c", script], cwd=d,
                         capture_output=True, text=True, env={"PATH": "/usr/bin:/bin"})
    lines = out.stdout.split("\n")
    return lines[0], lines[1], lines[2].strip()


def main():
    print("\t".join(["recipe", "group", "nura", "patches", "arch", "keyword", "aur"]))
    for d in sys.argv[1:]:
        d = d.rstrip("/")
        if not os.path.exists(os.path.join(d, "APKBUILD")):
            continue
        name, ver, patches = recipe_info(d)
        group = os.path.basename(os.path.dirname(d))
        base, cands = candidates(name)
        arch = []
        for c in cands:
            res = get(ARCH + "?" + urllib.parse.urlencode({"name": c}))["results"]
            for r in res:
                if r["arch"] in ("x86_64", "any"):
                    arch.append(f"{r['repo']}/{r['pkgname']} {r['pkgver']}-{r['pkgrel']}")
                    break
        keyword = []
        if not arch:
            res = get(ARCH + "?" + urllib.parse.urlencode({"q": base}))["results"]
            keyword = sorted({r["pkgname"] for r in res})[:8]
        q = "&".join("arg[]=" + urllib.parse.quote(c) for c in cands)
        aur = [f"{r['Name']} {r['Version']}" for r in get(AUR + "?" + q).get("results", [])]
        print("\t".join([name, group, ver, patches, "; ".join(arch), " ".join(keyword),
                         "; ".join(aur)]), flush=True)


if __name__ == "__main__":
    main()
