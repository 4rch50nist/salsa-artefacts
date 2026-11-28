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
sha256() { if command -v sha256sum > /dev/null; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

ITCH_URL="https://emi.nasdaq.com/ITCH/Nasdaq%20ITCH/01302019.NASDAQ_ITCH50.gz"
ITCH="${ITCH:-$OUT/01302019.NASDAQ_ITCH50.gz}"
EVENTS_SHA256="96f90c65ecfe2b855076f1b0fafddf039fbdd883a0980e4c44993959e0c65a0b"
REQUESTS=300000
SIM="iverilog"
EVENTS=""

while [ $# -gt 0 ]; do
    case "$1" in
        --sim) SIM="$2"; shift 2 ;;
        --requests) REQUESTS="$2"; shift 2 ;;
        --events) EVENTS="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"; shift 2 ;;
        *) echo "usage: $0 [--sim iverilog|verilator|xsim] [--requests N] [--events events.csv]"; exit 1 ;;
    esac
done

need python3
need g++
[ "$SIM" = "iverilog" ] && { need iverilog; need vvp; }
[ "$SIM" = "xsim" ] && { need xvlog; need xelab; need xsim; }
[ "$SIM" = "verilator" ] && need verilator
cd "$OUT"

if [ -n "$EVENTS" ]; then
    step "events.csv (given)"
    [ "$EVENTS" -ef events.csv ] || cp "$EVENTS" events.csv
else
    step "ITCH input"
    need curl
    if [ ! -s "$ITCH" ]; then
        curl -L --fail -C - -o "$ITCH.part" "$ITCH_URL"
        mv "$ITCH.part" "$ITCH"
    fi
    gzip -t "$ITCH"
    step "events.csv (3,000,000 events, legacy accounting)"
    g++ -O2 -std=c++17 -o legacy_itch_events "$H/legacy_itch_events.cpp" -lz
    ./legacy_itch_events "$ITCH" events.csv --limit 3000000
fi
[ "$(tr -d '\r' < events.csv | sha256)" = "$EVENTS_SHA256" ] && echo "events.csv: OK (identical to the submission)" || { echo "events.csv: checksum mismatch"; exit 1; }

step "trace.csv ($REQUESTS requests)"
python3 "$H/events_to_trace.py" events.csv --limit "$REQUESTS" --out trace.csv --meta meta.txt

RTL=("$R/rtl/salsa_fenwick.sv" "$R/rtl/salsa_fenwick_pull.sv")

simulate() {
    local name="$1" trace="$2" out="$3" define="$4"
    shift 4
    if [ "$SIM" = "iverilog" ]; then
        iverilog -g2012 $define -o "$name.vvp" -s tb_salsa "$@" "$H/tb_salsa.sv"
        vvp -n "$name.vvp" +TRACE_CSV="$trace" +OUTPUT_CSV="$out"
    elif [ "$SIM" = "verilator" ]; then
        verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style $define --top-module tb_salsa -Mdir "obj_$name" -o "$name" "$@" "$H/tb_salsa.sv" > "$name.verilator.log"
        "./obj_$name/$name" +TRACE_CSV="$trace" +OUTPUT_CSV="$out"
    else
        local d=""
        [ -n "$define" ] && d="-d ${define#-D}"
        xvlog -sv $d "$@" "$H/tb_salsa.sv" > "$name.xvlog.log"
        xelab tb_salsa -s "$name" > "$name.xelab.log"
        xsim "$name" -testplusarg TRACE_CSV="$trace" -testplusarg OUTPUT_CSV="$out" -runall
    fi
}

step "SALSA on the ITCH trace"
simulate salsa trace.csv output.csv "" "${RTL[@]}"

step "XOR baseline (behavioural model) on the ITCH trace"
simulate xor trace.csv xor_output.csv "-DXOR" "${RTL[@]}" "$H/xor_model/xor_fen_top.sv" | tee xor_report.txt

step "correctness on random queries"
simulate check "$H/random_queries.csv" check_output.csv "" "${RTL[@]}"
python3 "$H/models.py" check check_output.csv "$H/random_queries.csv" | tee check_report.txt

step "DDR model"
python3 "$H/models.py" ddr output.csv trace.csv | tee ddr_rtl.txt
python3 "$H/models.py" ddr output.csv trace.csv --g mod8 | tee ddr_mod8.txt

step "cache model"
for g in rtl mod8; do
    python3 "$H/models.py" cache output.csv trace.csv --g "$g" --ways 2 --lines 16 --window 2500 --tag "fig5a_$g"
    python3 "$H/models.py" cache output.csv trace.csv --g "$g" --ways 1 --lines 16 --tag "fig5b_$g"
done
python3 "$H/models.py" cache output.csv trace.csv --sweep

step "done: results in out/"
