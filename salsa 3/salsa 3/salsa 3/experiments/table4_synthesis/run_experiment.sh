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

BASELINE=0
PULP_SIM=0
VERIFY=0
STRATEGY=default

while [ $# -gt 0 ]; do
    case "$1" in
        --baseline) BASELINE=1; shift ;;
        --pulp-sim) PULP_SIM=1; shift ;;
        --verify) VERIFY=1; shift ;;
        --strategy) STRATEGY="$2"; shift 2 ;;
        *) echo "usage: $0 [--pulp-sim] [--verify] [--strategy default|ExtraTimingOpt|Explore] [--baseline]"; exit 1 ;;
    esac
done

cd "$OUT"

if [ "$PULP_SIM" = 1 ]; then
    need git
    need verilator
    TRACE="$R/experiments/itch_trace/out/trace.csv"
    [ -s "$TRACE" ] || { echo "run experiments/itch_trace first"; exit 1; }
    step "XOR + PULP baseline RTL on the ITCH trace (Verilator)"
    [ -d cluster_interconnect ] || git clone -q https://github.com/pulp-platform/cluster_interconnect.git
    (cd cluster_interconnect && git checkout -q ede027adec40db58531bc95ef39a76480c3fcc51)
    [ -d common_cells ] || git clone -q https://github.com/pulp-platform/common_cells.git
    (cd common_cells && git checkout -q 1281545696eb3fcba50ec5b4275993476a3c710e)
    verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN -Wno-BLKANDNBLK -DXOR \
        --top-module tb_salsa -Mdir obj_pulp -o tb_pulp +incdir+common_cells/include \
        common_cells/src/cf_math_pkg.sv common_cells/src/lzc.sv common_cells/src/rr_arb_tree.sv \
        cluster_interconnect/rtl/tcdm_interconnect/addr_dec_resp_mux.sv cluster_interconnect/rtl/tcdm_interconnect/xbar.sv \
        "$R/rtl/salsa_fenwick.sv" "$R/rtl/salsa_fenwick_pull.sv" "$H/xor_pulp/xor_fen_top.sv" \
        "$R/experiments/itch_trace/tb_salsa.sv" > pulp_sim.verilator.log
    ./obj_pulp/tb_pulp +TRACE_CSV="$TRACE" | grep -v finish | tee xor_pulp_sim.txt
    [ "$BASELINE" = 0 ] && ! command -v vivado > /dev/null && { step "done: results in out/"; exit 0; }
fi

need vivado

step "SALSA front end, out of context (Table 4)"
vivado -mode batch -nojournal -nolog -source "$H/build.tcl" -tclargs salsa_fen_pull_top 3.0 16 12 "$VERIFY" "$STRATEGY"
cat reports/summary.csv

if [ "$BASELINE" = 1 ]; then
    need bender
    [ -s "$R/experiments/itch_trace/out/events.csv" ] || { echo "run experiments/itch_trace first"; exit 1; }
    step "XOR + PULP baseline (Table 4)"
    (cd "$H/xor_pulp" && vivado -mode batch -nojournal -nolog -source build_xor_impl.tcl)
fi

step "done: results in out/"
