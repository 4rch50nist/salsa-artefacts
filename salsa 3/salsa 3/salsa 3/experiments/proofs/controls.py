from z3 import BitVec, BitVecVal, ULT, UGT, If, And, Implies, Not, Solver, Extract, LShR, URem, ZeroExt, sat
W, K = 32, 27; N = W + 2
v = BitVec("v", N); lim = BitVecVal(1 << W, N); lomask = BitVecVal((1 << K) - 1, N)
alive = lambda x: And(x != 0, ULT(x, lim)); banked = lambda x: And(alive(x), (x & lomask) != 0)
def popc(x):
    s = BitVecVal(0, N)
    for i in range(K): s = s + ZeroExt(N - 1, Extract(i, i, x))
    return s
nxt = v + (v & -v)
s = Solver(); s.add(Not(Implies(And(banked(v), banked(nxt)), UGT(popc(nxt), popc(v)) | UGT(popc(v), popc(nxt)))))
r = s.check(); print("control 1, popcount on update steps:", r, "-> counterexample v =", s.model()[v].as_long() if r == sat else None)
B2, K2 = 16, 28
c1, c2, h = BitVec("c1", N), BitVec("c2", N), BitVec("h", N)
s = Solver(); s.add(Not(Implies(And(ULT(c1, c2), ULT(c2, BitVecVal(K2, N)), ULT(h, BitVecVal(B2, N))),
                                URem(c1 + h, BitVecVal(B2, N)) != URem(c2 + h, BitVecVal(B2, N)))))
r = s.check(); m = s.model() if r == sat else None
print("control 2, B=16 K=28 rotation:", r, "-> ranks", (m[c1].as_long(), m[c2].as_long()) if m else None, "collide")
