#!/usr/bin/env python3
"""Summarise tools/bench/flags-bench.sh run output (TSV): per plugin and variant the median of the
mean time per block; A-default in microseconds, the others as speed-up over it (docs/compile-flags.md).

  tools/bench/summarize.py FILE.tsv
"""
import sys, statistics, collections
d = collections.defaultdict(list)
for line in open(sys.argv[1]):
    f = line.rstrip('\n').split('\t')
    if len(f) < 10 or f[2] == 'Block': continue
    d[(f[9], f[0])].append(float(f[6]) * 1e6)  # mean per 256-frame buffer, us
vs = sorted({v for _, v in d})
uris = sorted({u for u, _ in d}, key=lambda u: u)
short = lambda u: u.split('/')[-1].replace('urn:dragonfly:', 'dragonfly ').replace('#', ' ')
print('| plugin | ' + ' | '.join(vs) + ' |')
print('|---|' + '---|' * len(vs))
for u in uris:
    base = statistics.median(d[(u, 'A-default')]) if d.get((u, 'A-default')) else None
    cells = []
    for v in vs:
        x = d.get((u, v))
        if not x: cells.append('build fails'); continue
        m = statistics.median(x)
        spread = (max(x) - min(x)) / m * 100
        if v == 'A-default': cells.append(f'{m:.1f} µs (±{spread/2:.0f} %)')
        else: cells.append(f'{base/m:.2f}x')
    print(f'| {short(u)} | ' + ' | '.join(cells) + ' |')
print()
print('runs per cell:', sorted({len(x) for x in d.values()}))
