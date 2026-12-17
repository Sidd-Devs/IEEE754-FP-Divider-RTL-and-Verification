# M9 — Mutation testing

Command: `python scripts/mutate.py` (all 10 tests, seed 1, 1,000 random transactions per test).
Each mutant is one deliberate RTL bug, applied to a **copy** of `rtl/`; the real RTL is never touched.
Raw output: `results/mutation_summary.txt`, `results/mutation_summary.csv`.

## Result: **18 / 18 mutants killed** (30 / 30 mutant × design combinations)

| ID | Injected bug | Design | Tests that catch it | Caught by |
|---|---|---|---|---|
| M01 | ties rounded away from zero | both | smoke, **underflow_subnormal** only | scoreboard |
| M02 | sticky bit ignored | both | all 10 | scoreboard |
| M03 | exponent bias 126 instead of 127 | both | all 10 | scoreboard |
| M04 | subnormal input not normalized | both | 8 tests | scoreboard |
| M05 | leading-zero count off by one | both | 8 tests | scoreboard |
| M06 | subnormal output flushed to zero | both | 7 tests | scoreboard |
| M07 | overflow threshold off by one | both | **overflow_boundary** only (+ reset test on pipe) | scoreboard |
| M08 | UF raised for exact subnormal results | both | smoke, underflow_subnormal | scoreboard + **A-UF-NX** |
| M09 | wrong sign for finite / inf | both | 6 tests | scoreboard |
| M10 | NaN not canonical | both | 6 tests | scoreboard + **A-NAN-CANON**, **A-NV-NAN** |
| M11 | DZ also raised for 0/0 | both | 5 tests | scoreboard + **A-DZ-INF** |
| M12 | pre-normalize `<=` instead of `<` | both | smoke, **rounding_corners** only | scoreboard |
| M13 | `in_ready` high in OUT state (v1 bug 8) | iter | all 10 | scoreboard + **A-INFLIGHT, A-ITER-BUSY, A-LAT-ITER** |
| M14 | divisor read after the handshake (v1 bug 7) | iter | all 10 | scoreboard (junk driven after handshake) |
| M15 | output not held for `out_ready` (v1 bug 9) | iter | **backpressure**, reset test | scoreboard + **A-OUT-STABLE, A-INFLIGHT** |
| M16 | one pipeline stage ignores the stall | pipe | **backpressure**, reset test | scoreboard + A-INFLIGHT |
| M17 | `in_ready` ignores the stall | pipe | **backpressure**, reset test | scoreboard + **A-PIPE-READY**, A-INFLIGHT, A-LAT-PIPE |
| M18 | output register ignores the stall | pipe | **backpressure**, reset test | scoreboard + **A-OUT-STABLE**, A-INFLIGHT |

## What this shows

- **Targeted tests matter.**
  - M01, M07 and M12 pass every purely random test. Only the corner tests (`underflow_subnormal`,
    `overflow_boundary`, `rounding_corners`) and the directed smoke values catch them.
  - M15–M18 (stall bugs) are invisible without backpressure.
- **Assertions and the scoreboard complement each other.**
  - The scoreboard catches every mutant at the transaction level.
  - Assertions independently catch 9 of 18. They point at the exact cycle and rule (e.g. A-UF-NX for
    M08, A-PIPE-READY for M17), which makes debugging much faster.
- **An equivalent mutant was found and fixed.**
  - The first version of M10 only edited `fp_special`'s NaN constant. It *survived* on the pipelined
    design, because the pipe rebuilds special results in stage R from its own constant.
  - That was not a testbench gap: the mutant did not change the pipe's hardware at all.
  - M10 now edits both places, and is killed on both designs.
