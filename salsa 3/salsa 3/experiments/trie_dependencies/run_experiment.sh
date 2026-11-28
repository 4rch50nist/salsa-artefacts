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

need g++
need git
cd "$OUT"

step "dataset"
[ -d C2 ] || git clone --depth 1 https://github.com/alexztc/C2.git

step "model"
g++ -O2 -std=c++17 -o salsa_trie_deps "$H/salsa_trie_deps.cpp"
./salsa_trie_deps C2/example_dataset/words-470k.txt 3 > runs_52_words.txt

step "comparison with the reported run"
if cmp -s <(tr -d '\r' < runs_52_words.txt) <(tr -d '\r' < "$H/runs_52_words.txt"); then
    echo "identical to the reported run"
else
    diff <(tr -d '\r' < runs_52_words.txt) <(tr -d '\r' < "$H/runs_52_words.txt") || true
fi

step "done: results in out/"
