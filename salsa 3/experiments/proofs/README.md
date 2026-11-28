# Machine-checked conflict freedom (Z3)

    pip install z3-solver
    python3 salsa_z3_ind.py 16 32     # per-step lemmas, every key width 16..32 (B, K from C1+C2)
    python3 controls.py               # negative controls: must report counterexamples
    python3 salsa_z3.py 16 nu2,popcount   # fully unrolled check at W = 16
    gcc -O2 -o brute brute.c && ./brute   # brute force over all 2^16 keys, cross-check

Configuration rule: b = smallest with W - b <= 2^b; B = 2^b, K = W - b (W = 32: B = 32, K = 27).
Lemmas (each proved for every W-bit value): along update (v += v & -v) and query (v &= v - 1) walks,
consecutive banked nodes share the anchor and nu2 strictly increases; once lo = 0 a walk never re-enters
the body; ranks below K <= B with one anchor map to distinct banks. Together: Theorem 1 for every key.
