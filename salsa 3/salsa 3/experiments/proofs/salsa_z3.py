import sys, time
from z3 import BitVec, BitVecVal, ULT, ULE, UGE, If, Or, And, Not, Solver, Extract, ZeroExt, LShR, sat, unsat

def config(W):
    b = next(b for b in range(1, W) if W - b <= (1 << b))
    return b, W - b, 1 << b

def prove(W, walk, rank, timeout_s=600):
    b, K, B = config(W)
    N = W + 2
    k = BitVec("k", N)
    lim = BitVecVal(1 << W, N)
    lomask = BitVecVal((1 << K) - 1, N)
    def ctz(v):
        e = BitVecVal(W, N)
        for i in reversed(range(W)):
            e = If(Extract(i, i, v) == 1, BitVecVal(i, N), e)
        return e
    def popc(v):
        s = BitVecVal(0, N)
        for i in range(K):
            s = s + ZeroExt(N - 1, Extract(i, i, v))
        return s
    def bank(v):
        r = ctz(v) if rank == "nu2" else popc(v)
        return Extract(b - 1, 0, r + LShR(v, K))
    v = k
    nodes = []
    for _ in range(W + 1):
        nodes.append(v)
        v = (v + (v & -v)) if walk == "update" else (v & (v - 1))
    banked = [And(v != 0, ULT(v, lim), (v & lomask) != 0) for v in nodes]
    banks = [bank(v) for v in nodes]
    s = Solver()
    s.set("timeout", timeout_s * 1000)
    s.add(UGE(k, 1), ULT(k, lim))
    s.add(Or([And(banked[i], banked[j], banks[i] == banks[j], nodes[i] != nodes[j])
              for i in range(len(nodes)) for j in range(i + 1, len(nodes))]))
    t = time.time(); r = s.check(); dt = time.time() - t
    cex = None
    if r == sat:
        kv = s.model()[k].as_long()
        cex = kv
    return dict(W=W, B=B, K=K, walk=walk, rank=rank, result=str(r), seconds=round(dt, 2), counterexample_key=cex)

if __name__ == "__main__":
    W = int(sys.argv[1])
    for rank in sys.argv[2].split(","):
        for walk in ("update", "query"):
            print(prove(W, walk, rank), flush=True)
