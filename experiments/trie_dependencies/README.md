# Trie lookups with address dependencies, in the Section 5.2 setup

    g++ -O2 -std=c++17 -o salsa_trie_deps salsa_trie_deps.cpp
    git clone --depth 1 https://github.com/alexztc/C2.git
    ./salsa_trie_deps C2/example_dataset/words-470k.txt 3 > runs_52_words.txt

Matches Section 5.2: the 466,549-key dictionary, 16 banks, the three shallowest levels in registers,
level pipeline = level mod 16, SALSA = (level + g(p)) mod 16 with p the two-character prefix and g chosen
greedily (heaviest anchor first) to balance capacity (salsa_cap) or read traffic (salsa_trf); every key
queried once in random order. Differences from Section 5.2: one read per trie level at node granularity
(not 88-byte blocks), no caches (every read served on chip), 300 MHz assumed for ns. "addr" (a hash of the
node's prefix) is not Section 5.2's XOR banking and is not quoted in the rebuttal.
Columns: throughput, conflict rate, mean admission wait, latency mean/p50/p99/max in cycles, the same in ns at 300 MHz,
and admission wait p50/p99/max in cycles (the last three only differ from 0 under the reserved policy).
