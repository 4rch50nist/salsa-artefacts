import argparse, csv
from collections import OrderedDict, Counter, defaultdict

W, K, B = 16, 12, 16
M = (1 << K) - 1
OFFSETS = {
    "rtl":      None,
    "identity": lambda h: h % B,
    "times5":   lambda h: (5 * h) % B,
    "mod8":     lambda h: h % 8,
    "mod4":     lambda h: h % 4,
}

def load(output_csv, requests_csv, g_name="rtl"):
    req = {}
    with open(requests_csv, newline="") as f:
        for r in csv.DictReader(f):
            req[int(r["seq"])] = (int(r["idx"]), int(r.get("delta") or 0))
    g = OFFSETS[g_name]
    nodes = []
    with open(output_csv, newline="") as f:
        for r in csv.DictReader(f):
            seq, bank, rank, st = int(r["seq"]), int(r["bank"]), int(r["rank"]), int(r["set"])
            idx, delta = req[seq]
            hi = idx >> K
            if (rank + hi) % B != bank:
                raise ValueError(f"seq {seq}: bank {bank} != rank {rank} + hi {hi} (mod {B})")
            if g is not None:
                bank = (rank + g(hi)) % B
            nodes.append((seq, bank, rank, st, hi, delta))
    has_delta = any(d != 0 for _, d in req.values())
    return nodes, has_delta, len(req)

def bijective(g_name):
    g = OFFSETS[g_name]
    return g is None or sorted(g(h) for h in range(B)) == list(range(B))

def label(g):
    return "SALSA output as issued" if g == "rtl" else f"software re-placement, g = {g}"

def cmd_check(a):
    pc = lambda v: bin(v).count("1")

    def expected(x):
        out, p = [], x
        while p:
            if p & M:
                out.append(((pc(p & M) + (p >> K)) % B, pc(p & M), p & M))
            p -= p & -p
        return sorted(out)

    drv = {int(r["seq"]): int(r["idx"]) for r in csv.DictReader(open(a.requests_csv))}
    got, cyc = {}, {}
    for r in csv.DictReader(open(a.output_csv)):
        s = int(r["seq"])
        got.setdefault(s, []).append((int(r["bank"]), int(r["rank"]), int(r["set"])))
        cyc.setdefault(s, set()).add(int(r["cycle"]))
    bad = [s for s, x in drv.items() if sorted(got.get(s, [])) != expected(x)]
    one_cycle = all(len(c) == 1 for c in cyc.values())
    in_order = len({min(c) - s for s, c in cyc.items()}) == 1
    print(f"requests {len(drv)}, rows {sum(map(len, got.values()))}, mismatched requests {len(bad)}")
    print(f"each request in one cycle: {one_cycle}; one request per cycle: {in_order}")
    print("first request (x = %d):" % drv[0])
    for b, r, s in sorted(got[0], key=lambda t: -t[1]):
        print(f"   bank {b:2d}  rank {r}  set {s:012b}")
    print("PASS" if not bad and one_cycle and in_order else "FAIL")

def cmd_ddr(a):
    nodes, has_delta, nreq = load(a.output_csv, a.requests_csv, a.g)
    mask = (1 << 32) - 1
    mem, owners, golden, where = defaultdict(int), defaultdict(set), defaultdict(int), {}
    for seq, bank, rank, st, hi, delta in nodes:
        if a.synthetic_deltas:
            delta = seq + 1
        addr, node = bank * (1 << K) + st, hi * (1 << K) + st
        owners[addr].add(node)
        where[node] = addr
        mem[addr] = (mem[addr] + delta) & mask
        golden[node] = (golden[node] + delta) & mask
    shared = {ad: n for ad, n in owners.items() if len(n) > 1}
    wrong = [n for n, ad in where.items() if mem[ad] != golden[n]]
    deltas = has_delta or a.synthetic_deltas
    name = "SALSA output as issued" if a.g == "rtl" else f"software re-placement with g = {a.g}"
    print(f"[ddr {a.g}] {name}; g bijective: {bijective(a.g)}")
    print(f"  {nreq} requests, {len(nodes)} word accesses, {len(where)} distinct nodes, "
          f"{len(owners)} words used of {B * (1 << K)}")
    print(f"  address map: {len(shared)} words shared by more than one node"
          + (f" (e.g. word {next(iter(shared))}: nodes {sorted(next(iter(shared.values())))[:4]})" if shared else ""))
    if deltas:
        print(f"  contents: {len(wrong)} of {len(where)} nodes read back wrong"
              + ("" if has_delta else "  [synthetic deltas]"))
    else:
        print("  contents: not checked (no delta column; add --synthetic-deltas to exercise it)")
    print("  PASS" if not shared and (not deltas or not wrong) else "  FAIL: placement is not safe for a flat memory")

def simulate(nodes, lines, ways, policy, window=None):
    sets = lines // ways
    bits = sets.bit_length() - 1

    def fold(s):
        f = 0
        while s and bits:
            f ^= s & (sets - 1)
            s >>= bits
        return f

    mru = policy == "MRU"
    cache = [[OrderedDict() for _ in range(sets)] for _ in range(B)]
    hit = miss = ev = alias = 0
    trav = Counter()
    series, w = [], dict(hit=0, miss=0, ev=0, alias=0, full=0, req=0)
    cur_seq, n, m, wend = None, 0, 0, window

    def close_req():
        trav[(n, m)] += 1
        if window:
            w["req"] += 1
            w["full"] += (m == 0)

    def flush():
        acc = w["hit"] + w["miss"]
        series.append((wend, w["ev"], w["alias"], w["hit"] / acc if acc else 0,
                       w["full"] / w["req"] if w["req"] else 0))

    for seq, bank, rank, st, hi, _ in nodes:
        if seq != cur_seq:
            if cur_seq is not None:
                close_req()
            cur_seq, n, m = seq, 0, 0
            while window and seq >= wend:
                flush()
                w = dict(hit=0, miss=0, ev=0, alias=0, full=0, req=0)
                wend += window
        n += 1
        line, node = cache[bank][fold(st)], (hi, st)
        if node in line:
            line.move_to_end(node)
            hit += 1
            if window:
                w["hit"] += 1
            continue
        miss += 1
        m += 1
        if window:
            w["miss"] += 1
        if len(line) >= ways:
            victim, _ = line.popitem(last=mru)
            ev += 1
            if window:
                w["ev"] += 1
            if victim[1] == st and victim[0] != hi:
                alias += 1
                if window:
                    w["alias"] += 1
        line[node] = True
    if cur_seq is not None:
        close_req()
    if window:
        flush()
    reqs = sum(trav.values())
    full = sum(c for (nn, mm), c in trav.items() if mm == 0)
    mhist, bylen = Counter(), {}
    for (nn, mm), c in trav.items():
        mhist[mm] += c
        t = bylen.setdefault(nn, [0, 0])
        t[0] += c
        t[1] += c * (mm == 0)
    return dict(acc=hit + miss, miss_rate=miss / (hit + miss), ev=ev, alias=alias, reqs=reqs, full=full / reqs,
                mean_miss=sum(mm * c for (nn, mm), c in trav.items()) / reqs,
                mhist=mhist, bylen=bylen, series=series)

def describe(g, lines, ways, pol, r):
    hist = ", ".join(f"{k}: {100*v/r['reqs']:.2f}%" for k, v in sorted(r["mhist"].items()) if k <= 4)
    more = sum(v for k, v in r["mhist"].items() if k > 4)
    if more:
        hist += f", >4: {100*more/r['reqs']:.2f}%"
    lens = ", ".join(f"n={k}: {100*v[1]/v[0]:.1f}%" for k, v in sorted(r["bylen"].items()))
    return (f"[{g}, {lines} lines/bank, {ways}-way {pol}] {label(g)}; g bijective: {bijective(g)}\n"
            f"  node level:      miss rate {100*r['miss_rate']:.3f}%, evictions {r['ev']}, alias evictions {r['alias']}\n"
            f"  traversal level: fully cached {100*r['full']:.2f}% of {r['reqs']} requests, "
            f"mean misses per request {r['mean_miss']:.4f}\n"
            f"    misses per request: {hist}\n"
            f"    fully cached by banked chain length: {lens}\n")

def cache_single(a, loaded, g, lines, ways, pol, plt):
    assert lines % ways == 0 and (lines // ways) & (lines // ways - 1) == 0, "lines/ways must be a power of two"
    tag = a.tag or f"{g}_{pol.lower()}_{ways}w_{lines}l"
    r = simulate(loaded[g], lines, ways, pol, a.window)
    txt = describe(g, lines, ways, pol, r)
    print(txt, end="")
    open(f"cache_{tag}_summary.txt", "w", newline="\n").write(txt)
    with open(f"cache_{tag}_series.csv", "w", newline="") as f:
        wr = csv.writer(f, lineterminator="\n")
        wr.writerow(["seq", "evictions", "alias_evictions", "hit_rate", "fully_cached_rate"])
        wr.writerows(r["series"])
    s = r["series"]
    t = [x[0] for x in s]
    fig, ax = plt.subplots(3, 1, figsize=(9, 7), sharex=True)
    ax[0].plot(t, [x[1] for x in s], label="evictions")
    ax[0].plot(t, [x[2] for x in s], label="alias evictions")
    ax[0].set_ylabel(f"per {a.window} requests")
    ax[0].legend(fontsize=8)
    ax[1].plot(t, [x[3] for x in s], color="k")
    ax[1].set_ylabel("node hit rate")
    ax[2].plot(t, [x[4] for x in s], color="tab:green")
    ax[2].set_ylabel("fully cached\nrequests")
    ax[2].set_xlabel("request (one per cycle)")
    for x in ax:
        x.grid(alpha=0.3)
    fig.suptitle(f"Cache behind SALSA: {label(g)}, {lines} lines/bank, {ways}-way {pol}", fontsize=10)
    fig.tight_layout()
    fig.savefig(f"cache_{tag}.png", dpi=140)

def cache_sweep(loaded, GS, POLS, WAYS, LINES, plt):
    rows, results = [], {}
    for g in GS:
        for pol in POLS:
            for ways in WAYS:
                for lines in LINES:
                    if lines % ways or (lines // ways) & (lines // ways - 1):
                        continue
                    r = simulate(loaded[g], lines, ways, pol)
                    results[(g, pol, ways, lines)] = r
                    print(describe(g, lines, ways, pol, r), end="", flush=True)
                    h = r["mhist"]
                    rows.append([g, bijective(g), pol, ways, lines, round(r["miss_rate"], 6), r["ev"], r["alias"],
                                 round(r["full"], 6), round(r["mean_miss"], 6),
                                 *[round(h.get(k, 0) / r["reqs"], 6) for k in range(4)],
                                 round(sum(v for k, v in h.items() if k >= 4) / r["reqs"], 6)])
    with open("cache_sweep.csv", "w", newline="") as f:
        wr = csv.writer(f, lineterminator="\n")
        wr.writerow(["g", "bijective", "policy", "ways", "lines_per_bank", "miss_rate", "evictions",
                     "alias_evictions", "fully_cached", "mean_misses_per_request",
                     "p_0_miss", "p_1_miss", "p_2_miss", "p_3_miss", "p_4plus_miss"])
        wr.writerows(rows)
    fig, ax = plt.subplots(len(POLS), 2, figsize=(11, 4 * len(POLS)), squeeze=False)
    colors = {w: c for w, c in zip(sorted(WAYS), ["tab:blue", "tab:orange", "tab:green", "tab:purple"])}
    for i, pol in enumerate(POLS):
        for ways in WAYS:
            for g in GS:
                pts = [(l, results[(g, pol, ways, l)]) for l in LINES if (g, pol, ways, l) in results]
                if not pts:
                    continue
                ls, lab = ("-" if bijective(g) else "--"), f"{ways}-way, g={g}"
                ax[i][0].plot([p[0] for p in pts], [100 * p[1]["miss_rate"] for p in pts], ls, marker="o",
                              color=colors[ways], label=lab)
                ax[i][1].plot([p[0] for p in pts], [100 * p[1]["full"] for p in pts], ls, marker="o",
                              color=colors[ways], label=lab)
        ax[i][0].set_ylabel(f"{pol}: node miss rate (%)")
        ax[i][0].set_yscale("log")
        ax[i][1].set_ylabel(f"{pol}: fully cached requests (%)")
        for x in ax[i]:
            x.set_xscale("log", base=2)
            x.set_xticks(LINES)
            x.set_xticklabels(LINES)
            x.set_xlabel("cache lines per bank")
            x.grid(alpha=0.3, which="both")
        ax[i][1].legend(fontsize=7)
    fig.suptitle("Cache size sweep behind SALSA: solid = bijective g, dashed = merged g", fontsize=10)
    fig.tight_layout()
    fig.savefig("cache_sweep.png", dpi=140)
    mid = sorted(LINES)[len(LINES) // 2]
    fig, ax = plt.subplots(1, len(POLS), figsize=(5.5 * len(POLS), 3.8), squeeze=False)
    for i, pol in enumerate(POLS):
        width = 0.8 / len(GS)
        for j, g in enumerate(GS):
            k = (g, pol, min(WAYS), mid)
            if k not in results:
                continue
            h, n = results[k]["mhist"], results[k]["reqs"]
            xs = list(range(6))
            ys = [100 * h.get(x, 0) / n for x in xs[:-1]] + [100 * sum(v for kk, v in h.items() if kk >= 5) / n]
            ax[0][i].bar([x + j * width for x in xs], ys, width, label=f"g={g}")
        ax[0][i].set_xticks([x + 0.4 - width / 2 for x in range(6)])
        ax[0][i].set_xticklabels(["0", "1", "2", "3", "4", "5+"])
        ax[0][i].set_yscale("log")
        ax[0][i].set_xlabel("misses in one request's chain")
        ax[0][i].set_ylabel("requests (%)")
        ax[0][i].legend(fontsize=8)
        ax[0][i].grid(alpha=0.3, axis="y")
        ax[0][i].set_title(f"{mid} lines/bank, {min(WAYS)}-way {pol}", fontsize=9)
    fig.tight_layout()
    fig.savefig("cache_sweep_hist.png", dpi=140)
    print("wrote cache_sweep.csv, cache_sweep.png, cache_sweep_hist.png")

def cmd_cache(a):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    if a.sweep and a.lines == "64" and a.ways == "1" and a.policy == "LRU" and a.g == "rtl":
        a.lines, a.ways, a.policy, a.g = "4,8,16,32,64", "1,2,4", "LRU,MRU", "rtl,mod8"
    lst = lambda s, f=str: [f(x) for x in s.split(",") if x]
    LINES, WAYS, POLS, GS = lst(a.lines, int), lst(a.ways, int), [p.upper() for p in lst(a.policy)], lst(a.g)
    loaded = {g: load(a.output_csv, a.requests_csv, g)[0] for g in GS}
    if a.sweep:
        cache_sweep(loaded, GS, POLS, WAYS, LINES, plt)
    else:
        cache_single(a, loaded, GS[0], LINES[0], WAYS[0], POLS[0], plt)

def main():
    ap = argparse.ArgumentParser(prog="models.py")
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("check", "ddr", "cache"):
        p = sub.add_parser(name)
        p.add_argument("output_csv")
        p.add_argument("requests_csv")
        if name in ("ddr", "cache"):
            p.add_argument("--g", default="rtl")
        if name == "ddr":
            p.add_argument("--synthetic-deltas", action="store_true")
        if name == "cache":
            p.add_argument("--policy", default="LRU")
            p.add_argument("--lines", default="64")
            p.add_argument("--ways", default="1")
            p.add_argument("--window", type=int, default=5000)
            p.add_argument("--tag", default=None)
            p.add_argument("--sweep", action="store_true")
    a = ap.parse_args()
    {"check": cmd_check, "ddr": cmd_ddr, "cache": cmd_cache}[a.cmd](a)

if __name__ == "__main__":
    main()
