#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REBUILD=0
[ "${1:-}" = "--rebuild" ] && REBUILD=1

step() { printf '\n== %s\n' "$*"; }
need() { command -v "$1" > /dev/null || { echo "missing tool: $1"; exit 1; }; }
sha256() { if command -v sha256sum > /dev/null; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
verify() {
    local ok=0
    while read -r h f; do
        [ -z "$f" ] && continue
        if [ "$(sha256 < "$f")" = "$h" ]; then echo "$f: OK"; else echo "$f: checksum mismatch"; ok=1; fi
    done < <(tr -d '\r' < checksums.txt)
    return $ok
}

for v in popcount nu2; do
    step "$v: committed bitstream (the one run on the board)"
    (cd "$HERE/$v/out/bitstream" && verify)
    step "$v: post-route timing at 300 MHz"
    grep -A3 "WNS(ns)" "$HERE/$v/out/reports/timing_summary.rpt" | head -4
    step "$v: board run"
    grep -E '"(pass|errors|query_errors|per_req|per_op|latency|throughput_mqps|balanced)"' "$HERE/$v/out/board/results.json"
done

if command -v verilator > /dev/null; then
    step "popcount: system front end equals the submitted RTL, cycle by cycle"
    mkdir -p "$HERE/popcount/out"
    cd "$HERE/popcount/out"
    sed -E 's/\bprefix_popcount\b/prefix_popcount_zcu/g; s/\bchain_gen\b/chain_gen_zcu/g; s/\bsalsa_fen_pull_top\b/salsa_fen_pull_top_zcu/g' ../salsa_fenwick_pull_popcount.sv > front_zcu.sv
    verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style --top-module tb_frozen_equivalence -Mdir obj_eq -o eq ../../../../rtl/salsa_fenwick.sv ../../../../rtl/salsa_fenwick_pull.sv front_zcu.sv ../tb_frozen_equivalence.sv > equivalence.verilator.log
    ./obj_eq/eq | tee equivalence.txt
    rm -rf obj_eq front_zcu.sv equivalence.verilator.log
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
