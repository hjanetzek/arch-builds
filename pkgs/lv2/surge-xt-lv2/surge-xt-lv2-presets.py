#!/usr/bin/env python3
"""Split the presets of Surge XT's LV2 manifest (written by JUCE's LV2 helper at build time, one
pset:Preset per JUCE program: state Program N) into banks, like zynthian-sys'
sbin/lv2_factory_preset_banks_surge_xt.sh: the bank is the patch category ("Leads/Name" -> bank
Leads, preset Name), for three-part labels the middle part ("Author/Bank/Name" -> bank Bank, preset
"Author/Name"); the bank URIs <plugin>:bank<i> over the sorted bank names.

The program numbers are indices into Surge's patch list at run time: the factory categories first,
then the third-party ones (SurgeStorage::refresh_patchlist), so the factory programs keep their
numbers with or without the third-party patches. The factory presets stay in the plugin's bundle,
the third-party presets go into a bundle of their own (installed with the third-party patches).

usage: surge-xt-lv2-presets.py MANIFEST_FULL MANIFEST_FACTORY BUNDLE THIRDPARTY_BUNDLE

MANIFEST_FULL: JUCE's manifest built with all patches; MANIFEST_FACTORY: the same with the factory
patches only (to find where the factory programs end, and to check that their numbers are the
same); BUNDLE: the plugin's bundle (its manifest.ttl is rewritten, presets.ttl written);
THIRDPARTY_BUNDLE: created with manifest.ttl and presets.ttl.
"""
import os
import re
import sys

PREFIXES = """@prefix lv2:   <http://lv2plug.in/ns/lv2core#> .
@prefix rdfs:  <http://www.w3.org/2000/01/rdf-schema#> .
@prefix pset:  <http://lv2plug.in/ns/ext/presets#> .
@prefix state: <http://lv2plug.in/ns/ext/state#> .
@prefix xsd:   <http://www.w3.org/2001/XMLSchema#> ."""

PRESET_RE = re.compile(
    r'^<(?P<uri>[^>]+)>\n'
    r'\ta pset:Preset ;\n'
    r'\tlv2:appliesTo <(?P<plugin>[^>]+)> ;\n'
    r'\trdfs:label "(?P<label>[^\n]*)" ;\n'
    r'\tstate:state \[ <(?P<key>[^>]+)> "(?P<prog>\d+)"\^\^xsd:int ; \] \.$')


def die(msg):
    sys.exit(f"surge-xt-lv2-presets: {msg}")


def parse(path):
    """The manifest's head (everything but the presets) and its presets, in program order"""
    with open(path, encoding="utf-8") as f:
        blocks = f.read().split("\n\n")
    head, presets = [], []
    for b in blocks:
        b = b.strip("\n")
        if not b:
            continue
        m = PRESET_RE.match(b)
        if m:
            presets.append(m.groupdict())
        elif "pset:Preset" in b:
            die(f"{path}: a preset I can't read:\n{b}")
        else:
            head.append(b)
    for i, p in enumerate(presets):
        if int(p["prog"]) != i:
            die(f"{path}: preset {p['uri']} has program {p['prog']}, expected {i}")
    return head, presets


def esc(s):
    return s.replace("\\", "\\\\").replace('"', '\\"')


def bank_and_title(label):
    parts = label.split("/")
    if len(parts) >= 3:
        return parts[1], parts[0] + "/" + "/".join(parts[2:])
    if len(parts) == 2:
        return parts[0], parts[1]
    return label, label  # INIT


def write_bundle(bundle, head, presets, banks, plugin):
    """manifest.ttl: head, the banks and presets with their type, plugin and label (what lilv and
    zynthian list), rdfs:seeAlso presets.ttl (their state; also how zynthian finds the bundle for
    jalv -B). Returns the number of banks."""
    os.makedirs(bundle, exist_ok=True)
    names = {i: n for n, i in banks.items()}
    used = sorted({banks[bank_and_title(p["label"])[0]] for p in presets})
    man = head[:] if head else [PREFIXES]
    pre = [PREFIXES]
    for i in used:
        man.append(f"<{plugin}:bank{i}>\n\ta pset:Bank ;\n\tlv2:appliesTo <{plugin}> ;\n"
                   f"\trdfs:label \"{esc(names[i])}\" .")
    for p in presets:
        bank, title = bank_and_title(p["label"])
        man.append(f"<{p['uri']}>\n\ta pset:Preset ;\n\tlv2:appliesTo <{plugin}> ;\n"
                   f"\tpset:bank <{plugin}:bank{banks[bank]}> ;\n"
                   f"\trdfs:label \"{esc(title)}\" ;\n\trdfs:seeAlso <presets.ttl> .")
        pre.append(f"<{p['uri']}>\n\ta pset:Preset ;\n\tlv2:appliesTo <{plugin}> ;\n"
                   f"\tstate:state [ <{p['key']}> \"{p['prog']}\"^^xsd:int ; ] .")
    with open(os.path.join(bundle, "manifest.ttl"), "w", encoding="utf-8") as f:
        f.write("\n\n".join(man) + "\n")
    with open(os.path.join(bundle, "presets.ttl"), "w", encoding="utf-8") as f:
        f.write("\n\n".join(pre) + "\n")
    return len(used)


def main():
    if len(sys.argv) != 5:
        die(__doc__)
    full, factory, bundle, thirdparty = sys.argv[1:]
    head, presets = parse(full)
    _, fpresets = parse(factory)
    nf = len(fpresets)  # INIT and the factory programs
    if nf < 100 or len(presets) <= nf:
        die(f"{len(presets)} presets, {nf} of them factory ones: the patches weren't found")
    for a, b in zip(presets, fpresets):
        if (a["uri"], a["label"], a["prog"]) != (b["uri"], b["label"], b["prog"]):
            die(f"factory program {b['prog']} differs with the third-party patches: "
                f"{b['label']!r} vs {a['label']!r}")
    plugin = presets[0]["plugin"]
    banks = {n: i for i, n in enumerate(sorted({bank_and_title(p["label"])[0] for p in presets}))}
    nb = write_bundle(bundle, head, presets[:nf], banks, plugin)
    tb = write_bundle(thirdparty, [], presets[nf:], banks, plugin)
    print(f"surge-xt-lv2-presets: {nf} factory presets (INIT included) in {nb} banks, "
          f"{len(presets) - nf} third-party presets in {tb} banks")


main()
