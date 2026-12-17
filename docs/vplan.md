# fp_div v2 — Verification Plan

| | |
|---|---|
| Status | **Draft for review (M4)** |
| DUTs | `fp_div_iter`, `fp_div_pipe` (same testbench, selected at compile time); legacy v1 via adapters; `ref_dut` (testbench self-check) |
| Simulator | Vivado 2022.2 xsim (limitations: docs/xsim_capability.md) |
| Spec | docs/spec.md (section numbers below refer to it) |

## 1. Strategy

1. **Checking: scoreboard + golden model.** Every accepted output is compared bit for bit (result and
   flags) with the DPI-C golden model (docs/golden_model.md), in order.
2. **Checking: assertions (SVA).** Protocol and invariant rules are checked every cycle by SVA bound to the
   DUT (`tb/sva/`), so a violation is reported at the cycle it happens, not later.
3. **Stimulus: constrained random + directed.** Constrained random, with derived transaction classes
   aimed at each corner region, plus a directed smoke test.
4. **Measuring completeness: functional coverage.** Covergroups say when the stimulus has really reached
   every case in §4. Goal: 100% of defined bins, or a written reason for each excluded bin.
5. **Checking the checkers:**
   - `ref_dut` must pass every test (no false failures).
   - Mutation testing (M9) must make the testbench fail for every injected bug (no missed bugs).

## 2. Feature → test → checker → coverage

| ID | Feature (spec §) | Tests | Checker | Coverage |
|---|---|---|---|---|
| F1 | Normal ÷ normal, normal result (§4) | random_normal, random_all | scoreboard | CG-OPS (norm×norm), CG-RES (normal) |
| F2 | RNE rounding incl. ties-to-even (§4.2) | rounding_corners, random_normal | scoreboard | CG-ROUND (G, S, lsb, round-up) |
| F3 | Subnormal inputs (§2, §4.1) | underflow_subnormal, random_all | scoreboard | CG-OPS (sub × all) |
| F4 | Subnormal outputs, gradual underflow, round-up to min normal (§4.3) | underflow_subnormal | scoreboard, A-UF-NX | CG-RES (sub), CG-EXPD (near −126), CG-FLAGS (UF) |
| F5 | Overflow to ±∞ (§4.4) | overflow_boundary | scoreboard, A-OF-NX | CG-EXPD (near +127), CG-FLAGS (OF) |
| F6 | Special-case table, all 8 rows (§3) | special_cases, smoke | scoreboard | CG-OPS (6×6 cross) |
| F7 | NaN canonical, sNaN → NV (§3 row 1) | special_cases | scoreboard, A-NAN-CANON | CG-OPS (QNAN/SNAN rows) |
| F8 | Flags and their invariants (§5) | all | scoreboard, A-UF-NX, A-OF-NX, A-DZ-INF, A-NV-NAN | CG-FLAGS |
| F9 | Result sign (§3) | all | scoreboard | CG-SIGN (sign a × sign b) |
| F10 | Input transfer, operands captured at handshake (§6.2 R1, R3) | all (junk after handshake) | scoreboard | CG-HS (gaps) |
| F11 | Output held while stalled (R4) | backpressure | A-OUT-STABLE | CG-HS (stall lengths) |
| F12 | No loss, no extra outputs, order (R6, R7) | all | scoreboard (missing = 0, unexpected = 0), A-INFLIGHT | — |
| F13 | Max throughput / back-to-back (§8) | back_to_back | scoreboard, A-LAT-PIPE | CG-HS (back-to-back) |
| F14 | Fixed latency L = 29 (§8) | all | A-LAT-ITER / A-LAT-PIPE | — |
| F15 | `in_ready` behaviour (§7.3, §7.4) | all | A-ITER-BUSY, A-PIPE-READY | — |
| F16 | Reset, including reset during operation (§6.3) | reset_mid_operation | A-RESET, scoreboard (flushed on reset) | CG-HS (reset while busy) |
| F17 | No X/Z on outputs after reset | all | A-NO-X | — |

## 3. Tests

| Test | Stimulus | Knobs |
|---|---|---|
| smoke | 16 directed pairs (v1 TB values + spec corners) | gaps 0–2 |
| random_normal | `fp_txn_normal`: normal operands, mid-range exponents | gaps 0–3 |
| random_all | `fp_txn`: all 6 classes, weights ZERO 1 : SUB 3 : NORM 10 : INF 1 : QNAN 1 : SNAN 1 | gaps 0–3 |
| special_cases *(M6)* | `fp_txn_special`: zero/inf/NaN-heavy weights, every class pair | gaps 0–3 |
| rounding_corners *(M6)* | `fp_txn_rounding`: divisors that are powers of two or near 1, results near ties | gaps 0–3 |
| underflow_subnormal *(M6)* | `fp_txn_underflow`: exponent difference puts the result near or below 2^-126 | gaps 0–3 |
| overflow_boundary *(M6)* | `fp_txn_overflow`: exponent difference puts the result near 2^128 | gaps 0–3 |
| backpressure | random_all mix | `out_ready` low 50% of cycles |
| back_to_back | random_all mix | gap 0, no backpressure |
| reset_mid_operation *(M6)* | random_all mix, random resets while transactions are in flight | scoreboard flushes on reset |

Every test: every `randomize()` checked; ends with `TEST PASSED` / `TEST FAILED`; seeds set by the run
script. Regression (M8): every test × both DUTs × 10 seeds.

## 4. Functional coverage (covergroups, sampled on accepted transactions)

| ID | Covergroup / coverpoint | Bins |
|---|---|---|
| CG-OPS | class of a × class of b | 6 × 6 = 36 cross bins |
| CG-SIGN | sign a × sign b | 4 |
| CG-RES | result class | zero, subnormal, normal, inf, NaN (5) |
| CG-FLAGS | each flag 0/1; legal combinations (none, NX, OF+NX, UF+NX, DZ, NV) | 10 + 6 |
| CG-EXPD | unbiased exponent difference ea − eb (normal operands) | < −150, [−150, −127], [−126, −100], (−100, 100), [100, 126], [127, 128], > 128 (7) |
| CG-ROUND | G × S × lsb, and "rounded up" yes/no (normal operands; recomputed from the exact quotient in the scoreboard) | 8 + 2 |
| CG-HS | input gap 0 / 1 / 2–5 / > 5; stall length 0 / 1 / 2–5 / > 5; back-to-back accepts; reset while busy | 4 + 4 + 1 + 1 |

Illegal bins (an error if ever hit): flag combinations UF without NX, OF without NX, and DZ together with
anything else.

**xsim note:** `cover property` is not supported, so handshake sequences (CG-HS) are counted by a small
monitor in the testbench and sampled into a covergroup instead.

## 5. Assertions (SVA, `tb/sva/fp_div_sva.sv`, attached with `bind`)

| ID | Property |
|---|---|
| A-NO-X | after reset: no X/Z on `in_ready`, `out_valid`; none on `result`/`flags` while `out_valid` |
| A-OUT-STABLE | `out_valid && !out_ready` ⇒ next cycle `out_valid` still 1 and `result`, `flags` unchanged (`$stable`) |
| A-RESET | `!rst_n` ⇒ next cycle `!out_valid && !in_ready` |
| A-ITER-BUSY | iterative: after an input transfer, `in_ready` stays 0 until the output transfer |
| A-PIPE-READY | pipelined: `in_ready == !(out_valid && !out_ready)` |
| A-LAT-ITER / A-LAT-PIPE | with no stall in between, `out_valid` is first seen exactly L = 29 edges after the input transfer |
| A-INFLIGHT | number of transactions in flight never negative; ≤ 1 (iter) or ≤ L = 29 (pipe: one per stage register) |
| A-NAN-CANON | `out_valid` and result exponent all-ones with non-zero fraction ⇒ `result == 32'h7FC00000` |
| A-UF-NX, A-OF-NX | `out_valid && flags.UF ⇒ flags.NX`; same for OF |
| A-DZ-INF | `out_valid && flags.DZ ⇒ result is ±∞` |
| A-NV-NAN | `out_valid && flags.NV ⇒ result == 32'h7FC00000` |
| A-IN-STABLE (assume-style check on the TB) | `in_valid && !in_ready` ⇒ next cycle `in_valid` still 1 and `a`, `b` unchanged |

Each assertion is proven to fire by a mutant in M9 (or by a deliberately broken run).

## 6. Done criteria

- **Regression:** all tests pass on both v2 DUTs for every seed.
  - Target: ≥ 100,000 checked transactions per DUT.
  - 0 mismatches, 0 missing, 0 unexpected, 0 assertion failures, 0 randomize failures.
- **Coverage:** 100% of the bins in §4, merged over the regression (`xcrg`), or each excluded bin justified.
- **Self-check:** `ref_dut` passes every test.
- **Mutation testing:** every mutant in `scripts/mutate.py` is killed, or each survivor is explained.
- **Legacy:** the v1 bug table (docs/v1_bugs.md) is reproducible with `scripts/legacy_matrix.sh`.
