# SALSA: artefact for FPGA '27 submission #164

The repository is organised roughly by experiment. Each folder under `experiments/` is self-contained and has its own `run_experiment.sh`, which writes its results to that folder's `out/`. The `out/` folders already contain the results of our runs (ex., `itch_trace` at the full 300,000 requests; `table4_synthesis` from Vivado 2026.1). The design evaluated in the submission is in `rtl/`

| Folder | Paper | Response | Tools |
|---|---|---|---|
| `itch_trace` | Section 5.1, Fig. 5, Table 4 (cycles per request) | C2, C3 | Python 3 (matplotlib), g++ with zlib, Verilator 5 (or xsim) |
| `table4_synthesis` | Table 4 (area, Fmax, power; baseline cycles per request) | A4, D5, C3 | Vivado; Verilator and git for the baseline simulation |
| `proofs` | Theorem 1, configurations | A1, A2 | Python 3 with z3-solver, gcc |
| `trie_dependencies` | Section 5.2 | A3 | g++, git |
| `nu2_frontend` | Eq. 1 with the corrected rank | A1, D6 | Verilator 5 |
| `zcu104_system` | complete system on a ZCU104, submitted and corrected rank | A1, A4, D5 | Verilator 5 for the equivalence check; Vivado to rebuild |

`figures/` holds the figures linked from the response: the $\nu_2$ placement of a 4-bit Fenwick tree beside XOR banking over a crossbar (one colour per bank in both), the complete-system architecture of `zcu104_system`, and its Vivado block design.

## Layout

```
rtl/                        the design evaluated in the submission (popcount rank)
experiments/
  itch_trace/               ITCH pipeline, simulation, DDR and cache models
    xor_model/              behavioural model of the XOR baseline
  table4_synthesis/         out-of-context builds (build.tcl)
    xor_pulp/               XOR + PULP crossbar baseline
  proofs/                   Z3 proofs, controls, exhaustive check
  trie_dependencies/        Section 5.2 trie model
  nu2_frontend/             corrected-rank front end and placement checks
  zcu104_system/            block design and build script shared by both variants
    popcount/               the submitted design on the board
    nu2/                    the corrected rank on the board
figures/                    figures linked from the response
```

Every experiment folder holds its sources, its `run_experiment.sh` and an `out/` folder with the results of our runs.

## `itch_trace`: ITCH trace (Section 5.1)

```bash
experiments/itch_trace/run_experiment.sh [--sim verilator|xsim] [--requests N] [--events events.csv]
```

Downloads Nasdaq's public TotalView-ITCH 5.0 sample of 30 January 2019, regenerates the submission's `events.csv` (checked by SHA-256), builds the 300,000-request trace of the eight busiest symbols, simulates SALSA and the XOR baseline on it, checks every issued node on `random_queries.csv`, and runs the DDR and cache models.

`legacy_itch_events.cpp` reproduces the submission's accounting exactly: partial executions and cancels are recorded without reducing an order's stored size. This changes only share deltas, never which price levels are touched.

## `table4_synthesis`: Table 4 builds

```bash
experiments/table4_synthesis/run_experiment.sh [--pulp-sim] [--verify] [--strategy default|ExtraTimingOpt|Explore] [--baseline]
```

Out-of-context implementation on the xc7z020-3 with input and output delays of 10% of the clock period; $F_{max} = 1/(T - \mathrm{WNS})$ over the worst register-to-register path; vectorless power.

1. The default run reproduces Table 4's area and power for SALSA.
2. `--verify` re-implements at the extrapolated period. With `--strategy ExtraTimingOpt`, the same RTL closes timing at 2.824 ns (354 MHz). Both runs are in `out/` (`summary.csv`, and the reports under `default/` and `extratimingopt/`).
3. `--pulp-sim` simulates the XOR + PULP baseline RTL itself with Verilator on the `itch_trace` trace (PULP `cluster_interconnect` at `ede027a`, `common_cells` at the `Bender.lock` revision): 1.2406 cycles per request, identical to the behavioural model and to Table 4 (`out/xor_pulp_sim.txt`).
4. `--baseline` builds the XOR + PULP baseline in Vivado. It needs PULP's `cluster_interconnect` in `xor_pulp/cluster_interconnect` (or `PULP_ROOT`), resolved with the included `Bender.yml` and `Bender.lock`, and the `events.csv` from `itch_trace`.

Out of context, overall WHS can be slightly negative on input paths because of the assumed minimum input delay; register-to-register hold slack is positive.

## `proofs`: Z3 proofs and exhaustive check

```bash
pip install z3-solver
experiments/proofs/run_experiment.sh
```

The configuration rule is $b$ smallest with $W - b \le 2^b$, $B = 2^b$, $K = W - b$ ($W = 32$ gives $B = 32$, $K = 27$). For every key width from 16 to 32, Z3 proves, for every $W$-bit value:

- along update walks ($v \mathrel{+}= v \,\&\, {-v}$) and query walks ($v \mathrel{\&}= v - 1$), consecutive banked nodes share the anchor and $\nu_2$ strictly increases;
- once $lo = 0$, a walk never re-enters the body;
- ranks below $K \le B$ with one anchor map to distinct banks.

## `trie_dependencies`: trie dependencies (Section 5.2)

```bash
experiments/trie_dependencies/run_experiment.sh
```

A cycle-level model of the Section 5.2 setup: the 466,549-key dictionary (cloned from the C² repository), 16 banks, the three shallowest levels in registers, and every key looked up once in random order, with dynamic arbitration or reserved admission.

- The level pipeline places level $\ell$ in bank $\ell \bmod 16$.
- SALSA places it in bank $(\ell + g(p)) \bmod 16$, with $p$ the two-character prefix and $g$ chosen greedily (heaviest anchor first) to balance capacity (`salsa_cap`) or read traffic (`salsa_trf`).
- The `addr` placement (a hash of the node's prefix) is an extra point of comparison, not Section 5.2's XOR banking.

Nanosecond columns assume 300 MHz.

Output columns: throughput, conflict rate, mean admission wait, latency mean / p50 / p99 / max in cycles, the same in ns, and admission wait p50 / p99 / max in cycles (non-zero only under reserved admission). The script checks its output against the reported run (`runs_52_words.txt`).

## `nu2_frontend`: the $\nu_2$ front end

```bash
experiments/nu2_frontend/run_experiment.sh
```

`salsa_pull.sv` selects the placement by parameters (group $\mathbb{Z}_B$ or $\mathbb{F}_2$; rotation by identity, an odd multiplier, an XOR mask or a table) and rejects non-bijective rotations. Its default is checked cycle by cycle against `salsa_fenwick_pull_nu2.sv`, the front end inside the $\nu_2$ system of `zcu104_system`, configured as that system instantiates it ($\nu_2$ rank, no input or issue registers). Four other placements are checked against a reference model, over 200,000 random queries and updates.

## `zcu104_system`: the complete ZCU104 system

```bash
experiments/zcu104_system/run_experiment.sh [--rebuild]
```

The system is the Zynq UltraScale+ processor, an AXI DMA, and the SALSA core (front end, banked memories, reduction, forwarding), connected as in `block_design.tcl` (shown in `figures/zcu104_block_design.png`). It was built and run on the board twice, with the same block design:

- `popcount/`: the submitted design. Its front end equals `rtl/salsa_fenwick_pull.sv` cycle by cycle (checked over 1,000,000 random cycles by `tb_frozen_equivalence.sv`; the system build only removes the input and issue registers). It serves queries.
- `nu2/`: the corrected rank (`nu2_frontend`'s front end), which also serves updates and mixed workloads.

Each variant's `out/` holds the post-route reports, the bitstream and hardware handoff used on the board, and the board run (`out/board/results.json`, which records the same checksums).

| | popcount | $\nu_2$ |
|---|---|---|
| post-route at 300 MHz (setup / hold slack) | +0.009 / +0.010 ns, 0 of 35,955 endpoints failing | +0.031 / +0.010 ns, 0 of 37,839 endpoints failing |
| 100 million random queries | 0 errors, 1.000004 cycles per query | 0 errors, 1.000004 cycles per query |
| latency, throughput | 4 cycles (13.3 ns), 300 million queries per second | 4 cycles (13.3 ns), 300 million queries per second |
| 10 million mixed operations (half updates) | not supported (A1) | 0 errors, 1.000012 cycles per operation |
| ITCH, 3,613,241 events (7,226,482 operations) | n/a | 0 errors |
| nodes per bank | 4,095 in every bank | 4,095 in every bank |

Without arguments, the script verifies both committed bitstreams, prints the timing and board results, and runs the equivalence check. `--rebuild` rebuilds both systems with Vivado into each variant's `out/rebuild/`.
