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

need iverilog
need vvp
cd "$OUT"

step "nu2 front end: equivalence with the timing-closed version, and five placements against a reference model"
iverilog -g2012 -o placements.vvp -s tb_pp "$H/salsa_fenwick_pull_nu2.sv" "$H/salsa_pull.sv" "$H/tb_placements.sv"
vvp -n placements.vvp | tee placements.txt
grep -q "errs [1-9]" placements.txt && { echo "FAIL"; exit 1; } || echo "PASS"

step "done: results in out/"
