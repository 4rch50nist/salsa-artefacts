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

need verilator
cd "$OUT"

step "nu2 front end: equivalence with the timing-closed version, and five placements against a reference model"
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style --top-module tb_pp -Mdir obj_placements -o tb_pp "$H/salsa_fenwick_pull_nu2.sv" "$H/salsa_pull.sv" "$H/tb_placements.sv" > placements.verilator.log
./obj_placements/tb_pp | tee placements.txt
grep -q "errs [1-9]" placements.txt && { echo "FAIL"; exit 1; } || echo "PASS"

step "done: results in out/"
