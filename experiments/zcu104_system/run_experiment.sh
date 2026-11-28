#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REBUILD=0
[ "${1:-}" = "--rebuild" ] && REBUILD=1

step() { printf '\n== %s\n' "$*"; }
need() { command -v "$1" > /dev/null || { echo "missing tool: $1"; exit 1; }; }

for v in popcount nu2; do
    step "$v: committed bitstream (the one run on the board)"
    (cd "$HERE/$v/out/bitstream" && sha256sum -c checksums.txt)
    step "$v: post-route timing at 300 MHz"
    grep -A3 "WNS(ns)" "$HERE/$v/out/reports/timing_summary.rpt" | head -4
    step "$v: board run"
    grep -E '"(pass|errors|query_errors|per_req|per_op|latency|throughput_mqps|balanced)"' "$HERE/$v/out/board/results.json"
done

if command -v iverilog > /dev/null; then
    step "popcount: system front end equals the submitted RTL, cycle by cycle"
    mkdir -p "$HERE/popcount/out"
    cd "$HERE/popcount/out"
    sed -E 's/\bprefix_popcount\b/prefix_popcount_zcu/g; s/\bchain_gen\b/chain_gen_zcu/g; s/\bsalsa_fen_pull_top\b/salsa_fen_pull_top_zcu/g' ../salsa_fenwick_pull_popcount.sv > front_zcu.sv
    iverilog -g2012 -o eq.vvp -s tb_frozen_equivalence ../../../../rtl/salsa_fenwick.sv ../../../../rtl/salsa_fenwick_pull.sv front_zcu.sv ../tb_frozen_equivalence.sv
    vvp -n eq.vvp | tee equivalence.txt
    rm -f eq.vvp front_zcu.sv
    grep -q "mismatches 0" equivalence.txt && echo PASS || { echo FAIL; exit 1; }
fi

if [ "$REBUILD" = 1 ]; then
    need vivado
    for v in popcount nu2; do
        step "$v: rebuilding the ZCU104 system"
        (cd "$HERE" && vivado -mode batch -nojournal -nolog -source build_system.tcl -tclargs "$v")
        for f in "$HERE/$v/out/rebuild/"*.rpt; do sed -i.bak -E '/^\| *(Host|Date|Command) /d' "$f" && rm -f "$f.bak"; done
        grep -A3 "WNS(ns)" "$HERE/$v/out/rebuild/timing_summary.rpt" | head -4
    done
fi

step "done"
