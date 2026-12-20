#!/usr/bin/env python3
"""LV2 presets for Vaporizer2's programs, in banks by category (like zynthian-sys'
sbin/generate_lv2_presets_vaporizer2.py: bank = the .vvp's PatchCategory, label = its PatchName).

The programs are indices into the plugin's preset list (VASTPresetData::reloadPresetArray, with
vaporizer2-lv2-preset-order.patch): 0 is the Init patch, then the factory presets, those directly
in Presets/ first (-data), then those in its subfolders (Presets/Extra: -data-extra), each sorted by
path. The program numbers come from JUCE's LV2 helper (it writes one preset per program into
manifest.ttl when the plugin is built; the build lets it find the presets in its user folder), run
once with all presets and once with -data's only: -data's programs must be the prefix, so its presets
keep their numbers with or without -data-extra. The presets go into the plugin's bundle (-data's)
and into a bundle of their own (-data-extra's, installed with their files).

usage: vaporizer2-lv2-presets.py MANIFEST_FULL MANIFEST_DATA PRESETS INSTALLED BUNDLE EXTRA_BUNDLE

MANIFEST_FULL, MANIFEST_DATA: the helper's manifests (all presets; -data's only); PRESETS: the
presets folder the helper saw for MANIFEST_FULL; INSTALLED: where it is installed (the preset URIs
are its files' file: URIs, as zynthian's); BUNDLE: the plugin's bundle (manifest.ttl rewritten,
presets.ttl written); EXTRA_BUNDLE: created with manifest.ttl and presets.ttl.
"""
import os
import re
import sys
import urllib.parse
import xml.etree.ElementTree as ET

PREFIXES = """@prefix lv2:   <http://lv2plug.in/ns/lv2core#> .
@prefix rdfs:  <http://www.w3.org/2000/01/rdf-schema#> .
@prefix pset:  <http://lv2plug.in/ns/ext/presets#> .
@prefix state: <http://lv2plug.in/ns/ext/state#> .
@prefix xsd:   <http://www.w3.org/2001/XMLSchema#> ."""

# zynthian-sys' generate_lv2_presets_vaporizer2.py
CATEGORIES = {
    "AR": "Arpeggio", "AT": "Atmosphere", "BA": "Bass", "BR": "Brass", "BL": "Bells",
    "CH": "Chord", "DK": "Drum kit", "DR": "Drums", "DL": "Drum loop", "FX": "Effect",
    "GT": "Guitar", "IN": "Instrument", "KB": "Keyboard", "LD": "Lead", "MA": "Mallet",
    "OR": "Organ", "OC": "Orchestral", "PD": "Pad", "PN": "Piano", "PL": "Plucked",
    "RI": "Riser", "RD": "Reed", "ST": "String", "SY": "Synth", "SQ": "Sequence",
    "TG": "Trancegate", "VC": "Vocal", "WW": "Woodwind",
}

PRESET_RE = re.compile(
    r'^<(?P<uri>[^>]+)>\n'
    r'\ta pset:Preset ;\n'
    r'\tlv2:appliesTo <(?P<plugin>[^>]+)> ;\n'
    r'\trdfs:label "(?P<label>[^\n]*)" ;\n'
    r'\tstate:state \[ <(?P<key>[^>]+)> "(?P<prog>\d+)"\^\^xsd:int ; \] \.$')


def die(msg):
    sys.exit(f"vaporizer2-lv2-presets: {msg}")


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


def patch_info(path):
    """PatchName and PatchCategory of a .vvp (its root element's attributes)"""
    try:
        for _, el in ET.iterparse(path, events=("start",)):
            return el.attrib.get("PatchName", ""), el.attrib.get("PatchCategory", "")
    except ET.ParseError as e:
        print(f"vaporizer2-lv2-presets: {path}: {e}; name and category from the file name")
    return "", ""


def read_presets(folder):
    """{the helper's label: preset} for the .vvp files in folder: the helper names a program
    category + " " + name, from the file name (category = its first 3 characters, name = the
    rest) until the plugin has read the files, then from the file (PatchCategory, PatchName)"""
    labels = {}
    for d, _, files in os.walk(folder):
        for f in files:
            if not f.endswith(".vvp"):
                continue
            path = os.path.join(d, f)
            stem = f[:-4]
            name, cat = patch_info(path)
            p = {"rel": os.path.relpath(path, folder), "extra": d != folder,
                 "name": (name.strip() or stem[3:].strip() or stem),
                 "cat": (cat.strip() or stem[:2])}
            for label in {stem[:3] + " " + stem[3:], (cat + " " + name) if cat else name}:
                if label in labels and labels[label] is not p:
                    die(f"two presets with the label {label!r}: {labels[label]['rel']}, {p['rel']}")
                labels[label] = p
    return labels


def esc(s):
    return s.replace("\\", "\\\\").replace('"', '\\"')


def write_bundle(bundle, head, presets, plugin):
    """manifest.ttl: head, the banks and presets with their type, plugin, bank and label (what
    lilv and zynthian list), rdfs:seeAlso presets.ttl (their state; also how zynthian finds the
    bundle for jalv -B). Returns the number of banks."""
    os.makedirs(bundle, exist_ok=True)
    banks = sorted({p["cat"] for p in presets})
    man = head[:] if head else [PREFIXES]
    pre = [PREFIXES]
    for c in banks:
        man.append(f"<{plugin}#bank_{c}>\n\ta pset:Bank ;\n\tlv2:appliesTo <{plugin}> ;\n"
                   f"\trdfs:label \"{esc(CATEGORIES.get(c, c))}\" .")
    for p in presets:
        man.append(f"<{p['uri']}>\n\ta pset:Preset ;\n\tlv2:appliesTo <{plugin}> ;\n"
                   f"\tpset:bank <{plugin}#bank_{p['cat']}> ;\n"
                   f"\trdfs:label \"{esc(p['name'])}\" ;\n\trdfs:seeAlso <presets.ttl> .")
        pre.append(f"<{p['uri']}>\n\ta pset:Preset ;\n\tlv2:appliesTo <{plugin}> ;\n"
                   f"\tstate:state [ <{p['key']}> \"{p['prog']}\"^^xsd:int ; ] .")
    with open(os.path.join(bundle, "manifest.ttl"), "w", encoding="utf-8") as f:
        f.write("\n\n".join(man) + "\n")
    with open(os.path.join(bundle, "presets.ttl"), "w", encoding="utf-8") as f:
        f.write("\n\n".join(pre) + "\n")
    return len(banks)


def main():
    if len(sys.argv) != 7:
        die(__doc__)
    full, data, folder, installed, bundle, extra_bundle = sys.argv[1:]
    head, programs = parse(full)
    _, dprograms = parse(data)
    labels = read_presets(folder)
    nfiles = len({id(p) for p in labels.values()})
    nd = len(dprograms)  # Init and -data's presets
    if len(programs) != nfiles + 1:
        die(f"{len(programs)} programs for {nfiles} presets (and Init): the helper didn't see them")
    for a, b in zip(programs, dprograms):
        if (a["uri"], a["label"], a["prog"]) != (b["uri"], b["label"], b["prog"]):
            die(f"program {b['prog']} differs with -data-extra's presets: {b['label']!r} vs {a['label']!r}")
    init, programs = programs[0], programs[1:]
    if init["label"] != "SY Init Patch":
        die(f"program 0 is {init['label']!r}, not the Init patch")
    plugin = init["plugin"]
    out = [dict(init, name="Init Patch", cat="SY", extra=False)]
    for prog in programs:
        p = labels.get(prog["label"])
        if p is None:
            die(f"program {prog['prog']} {prog['label']!r}: no such preset file")
        if p.get("prog") is not None:
            die(f"programs {p['prog']} and {prog['prog']} are both {p['rel']}")
        if p["extra"] != (int(prog["prog"]) >= nd):
            die(f"program {prog['prog']} ({p['rel']}): -data's presets aren't the first {nd - 1}")
        p.update(prog, uri="file://" + urllib.parse.quote(os.path.join(installed, p["rel"]), safe="/'+"))
        out.append(p)
    plugin_presets = [p for p in out if not p["extra"]]
    extra_presets = [p for p in out if p["extra"]]
    nb = write_bundle(bundle, head, plugin_presets, plugin)
    eb = write_bundle(extra_bundle, [], extra_presets, plugin)
    print(f"vaporizer2-lv2-presets: {len(plugin_presets)} presets (Init included) in {nb} banks, "
          f"{len(extra_presets)} in -data-extra in {eb} banks")


main()
