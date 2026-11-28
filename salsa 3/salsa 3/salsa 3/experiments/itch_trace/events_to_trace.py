import argparse, collections, statistics

SIGN = {"ADD": +1}

ap = argparse.ArgumentParser()
ap.add_argument("events"); ap.add_argument("--symbols", type=int, default=8)
ap.add_argument("--tick", type=int, default=100); ap.add_argument("--limit", type=int, default=0)
ap.add_argument("--out", default="trace.csv"); ap.add_argument("--meta", default="meta.txt")
a = ap.parse_args()
assert 1 <= a.symbols <= 8, "16 anchors hold at most 8 symbols with both sides"

rows, types, bad = [], collections.Counter(), 0
with open(a.events, newline="") as f:
    for n, line in enumerate(f):
        p = [x.strip() for x in line.strip().split(",")]
        if len(p) < 5: continue
        try:
            price, shares = int(p[3]), int(p[4])
        except ValueError:
            if n == 0: continue
            bad += 1; continue
        t, sym, side = p[0].upper(), p[1], p[2].upper()
        if side not in ("B", "S"): bad += 1; continue
        types[t] += 1
        rows.append((t, sym, side, price, shares))

count = collections.Counter(r[1] for r in rows)
top = [s for s, _ in count.most_common(a.symbols)]
slot = {s: i for i, s in enumerate(top)}
anchor = lambda s, side: 2 * slot[s] + (0 if side == "B" else 1)

med = {}
for s in top:
    for side in "BS":
        ps = [r[3] for r in rows if r[1] == s and r[2] == side]
        med[(s, side)] = int(statistics.median(ps)) if ps else 0

kept, drop = 0, 0
with open(a.out, "w", newline="\n") as f:
    f.write("seq,idx,delta\n")
    for t, s, side, price, shares in rows:
        if s not in slot: continue
        lo = (price - med[(s, side)]) // a.tick + 2048
        if not 1 <= lo <= 4095: drop += 1; continue
        idx = anchor(s, side) * 4096 + lo
        f.write(f"{kept},{65536 - idx},{SIGN.get(t, -1) * shares}\n")
        kept += 1
        if a.limit and kept >= a.limit: break

with open(a.meta, "w", newline="\n") as m:
    m.write("workload: events.csv order book, update-only, mirrored coordinates\n")
    m.write(f"geometry: W=16 K=12 B=16; tick={a.tick}; ladder = 4095 levels centred on median\n")
    m.write(f"event types: {dict(types)}; removals: every type except {sorted(SIGN)}\n")
    for s in top:
        m.write(f"  {s:8s} events {count[s]:9d}  bid anchor {anchor(s,'B'):2d} median {med[(s,'B')]}"
                f"  ask anchor {anchor(s,'S'):2d} median {med[(s,'S')]}\n")
    m.write(f"trace rows {kept}; dropped outside ladder {drop}; unparsable rows {bad}\n")
print(open(a.meta).read(), end="")
