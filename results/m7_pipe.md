# M7 — fp_div_pipe results (Vivado 2022.2 xsim, seed 1)

> **Note (M10):** this milestone was measured on the pre-retiming RTL (latency 27). Both v2 designs were
> later retimed to meet 100 MHz (latency 29) and fully re-verified; see results/fpga_results.md and
> results/m8_regression.md for the final numbers.

## Correctness: same testbench, same tests as fp_div_iter

| Test | Transactions | Mismatches | SVA failures |
|---|---|---|---|
| smoke | 16 | 0 | 0 |
| random_normal | 5,000 | 0 | 0 |
| random_all | 5,000 | 0 | 0 |
| backpressure | 2,000 | 0 | 0 |
| back_to_back | 5,000 | 0 | 0 |
| special_cases | 3,000 | 0 | 0 |
| rounding_corners | 3,000 | 0 | 0 |
| underflow_subnormal | 3,000 | 0 | 0 |
| overflow_boundary | 3,000 | 0 | 0 |
| reset_mid_operation | 2,000 (1,758 answered, 242 flushed by reset) | 0 | 0 |
| vector_file (M2 targeted vectors) | 200,324 | 0 | 0 |

`fp_div_iter` also re-passed `vector_file` (200,324) with all assertions active.

## Latency and throughput (`sim/m5_latency/tb_lat.sv -d DUT_PIPE`)

| | Spec §8 | Measured |
|---|---|---|
| Latency | 27 | **27** |
| Throughput (back-to-back, no backpressure) | 1 / cycle | **1 / cycle** |

## Functional coverage (xcrg merge of the 10 tests): **100%** (both designs)

- The first merge for the pipe was 94.4%: `cg_reset` had 0 hits in the "reset while idle" bin.
  - All 23 resets happened with transactions in flight, because a pipeline under continuous traffic is
    never empty.
- **Fix:** `reset_mid_operation` now uses input gaps of 0–60 cycles (longer than the 27-cycle latency),
  so the DUT is sometimes empty when a reset arrives.
- After rerunning, both `fp_div_pipe` and `fp_div_iter` are at 100%.

## Assertions: 12 generic + 2 pipelined-only (A-PIPE-READY, A-LAT-PIPE) = 14 active on fp_div_pipe

## Stall mutants (temporary RTL edits, reverted)

| Mutant | random_all | back_to_back | backpressure |
|---|---|---|---|
| Stage 12 ignores the stall | PASSED | PASSED | **FAILED**: 1,725 mismatches; A-INFLIGHT ×4 |
| `in_ready` ignores the stall | PASSED | PASSED | **FAILED**: 1,357 mismatches; A-PIPE-READY ×1,478, A-INFLIGHT, A-LAT-PIPE |
| Output register ignores the stall | PASSED | PASSED | **FAILED**: 1,305 mismatches; A-OUT-STABLE ×995, A-INFLIGHT |

Stall bugs are invisible without backpressure. Each mutant is caught by a different check:
- a middle stage ignoring the stall corrupts data, so it is caught mainly by the scoreboard;
- the protocol mutants are pinpointed by their own assertions.

## Design notes

- Only control bits (`v[]`, `out_valid`, `rst_done`) are reset; datapath registers are not. This saves
  area, and the contents are ignored while `valid = 0`. A-NO-X-DATA checks `result`/`flags` only when
  `out_valid = 1`.
- Special-case results travel down the pipe as 6 bits (kind, sign, NV, DZ) instead of 37
  (result + flags), and are rebuilt in stage R.
