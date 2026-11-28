#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
OUT="$HERE/out"
mkdir -p "$OUT"
H=".."
R="../../.."

step() { printf '\n== %s\n' "$*"; }
need() { command -v "$1" > /dev/null || { echo "missing tool: $1"; exit 1; }; }

need python3
need gcc
python3 -c "import z3" 2> /dev/null || { echo "missing Python package: z3-solver (pip install z3-solver)"; exit 1; }
cd "$OUT"

step "per-step lemmas for every key width from 16 to 32"
python3 "$H/salsa_z3_ind.py" 16 32 | tee lemmas.txt

step "negative controls (must find counterexamples)"
python3 "$H/controls.py" | tee controls.txt

step "fully unrolled check at 16 bits"
python3 "$H/salsa_z3.py" 16 nu2,popcount | tee unrolled16.txt

step "exhaustive check over all 2^16 keys"
gcc -O2 -o brute "$H/brute.c"
./brute | tee brute.txt

step "done: results in out/"
