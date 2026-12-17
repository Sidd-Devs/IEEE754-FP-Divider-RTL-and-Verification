# M8 — Regression (Vivado 2022.2 xsim)

Command: `python scripts/regression.py --seeds 10 --vectors`
Scope: 10 tests × 2 v2 DUTs × seeds 1–10, plus the 200,324-vector file once per DUT. That is 202 runs;
first run (latency-27 RTL) took 11.7 min wall time, with the two DUTs running in parallel.
Raw data: `results/regression_summary.txt`, `results/regression_summary.csv` (one row per run),
`results/coverage_iter.txt`, `results/coverage_pipe.txt` (xcrg merged reports).

| | fp_div_iter | fp_div_pipe |
|---|---|---|
| Runs passed | **101 / 101** | **101 / 101** |
| Checked transactions (result + flags, bit-exact vs golden model) | **507,978** | **507,848** |
| Mismatches | 0 | 0 |
| Missing / unexpected outputs | 0 / 0 | 0 / 0 |
| Transactions flushed by mid-run reset | 2,506 | 2,636 |
| randomize() failures | 0 | 0 |
| SVA failures (14 active assertions per design) | 0 | 0 |
| Merged functional coverage (9 covergroups, 20 coverpoints/crosses) | **100% (112 / 112 bins)** | **100% (112 / 112 bins)** |

Plus 1 justified ignore bin (a normal-path tie, impossible in division) and illegal bins for illegal
flag combinations and sNaN outputs. None of them were hit.

A run PASSES only if all of these hold: `TEST PASSED`, 0 mismatches, 0 missing, 0 unexpected,
0 randomize failures, 0 SVA failures, and at least 1 checked transaction.

Numbers above are from the **final** (retimed, latency-29) RTL, rerun after M10. The first run on the
latency-27 RTL also passed 202/202 (508,141 + 508,010 checked transactions, 100% coverage).
