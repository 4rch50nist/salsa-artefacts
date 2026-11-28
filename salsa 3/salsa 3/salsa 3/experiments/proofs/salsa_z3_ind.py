import sys, time
from z3 import BitVec, BitVecVal, ULT, UGT, UGE, If, And, Implies, Not, Solver, Extract, LShR, URem, unsat, sat

def config(W):
    b = next(b for b in range(1, W) if W - b <= (1 << b))
    return b, W - b, 1 << b

def check(claim, N):
    s = Solver(); s.add(Not(claim)); t = time.time(); r = s.check()
    return ("proved" if r == unsat else ("COUNTEREXAMPLE " + str(s.model()) if r == sat else str(r))), round(time.time() - t, 2)

def lemmas(W):
    b, K, B = config(W)
    N = W + 2
    v = BitVec("v", N)
    lim = BitVecVal(1 << W, N); lomask = BitVecVal((1 << K) - 1, N)
    def ctz(x):
        e = BitVecVal(W, N)
        for i in reversed(range(W)): e = If(Extract(i, i, x) == 1, BitVecVal(i, N), e)
        return e
    alive = lambda x: And(x != 0, ULT(x, lim))
    banked = lambda x: And(alive(x), (x & lomask) != 0)
    hi = lambda x: LShR(x, K)
    out = {}
    for name, nxt in (("update", v + (v & -v)), ("query", v & (v - 1))):
        out[f"L-{name}-step"] = check(Implies(And(banked(v), banked(nxt)), And(hi(nxt) == hi(v), UGT(ctz(nxt), ctz(v)))), N)
        out[f"L-{name}-prefix"] = check(Implies(And(alive(v), (v & lomask) == 0, alive(nxt)), (nxt & lomask) == 0), N)
        out[f"L-{name}-rank<K"] = check(Implies(banked(v), ULT(ctz(v), BitVecVal(K, N))), N)
    c1, c2, h = BitVec("c1", N), BitVec("c2", N), BitVec("h", N)
    out["L-rotation"] = check(Implies(And(ULT(c1, c2), ULT(c2, BitVecVal(K, N)), ULT(h, BitVecVal(B, N))),
                                      URem(c1 + h, BitVecVal(B, N)) != URem(c2 + h, BitVecVal(B, N))), N)
    return dict(W=W, B=B, K=K, registers=(1 << b) - 1, nodes_per_bank=(1 << K) - 1), out

if __name__ == "__main__":
    lo, hi_ = int(sys.argv[1]), int(sys.argv[2])
    for W in range(lo, hi_ + 1):
        cfg, res = lemmas(W)
        ok = all(r == "proved" for r, _ in res.values())
        print(cfg, "ALL PROVED" if ok else res, f"({sum(t for _, t in res.values()):.1f} s)", flush=True)
