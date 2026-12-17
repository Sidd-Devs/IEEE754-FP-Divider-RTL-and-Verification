# M5 — fp_div_iter results (Vivado 2022.2 xsim)

> **Note (M10):** this milestone was measured on the pre-retiming RTL (latency 27). Both v2 designs were
> later retimed to meet 100 MHz (latency 29) and fully re-verified; see results/fpga_results.md and
> results/m8_regression.md for the final numbers.

## Correctness

| Run | Transactions | Mismatches | Notes |
|---|---|---|---|
| 5 tests × 5 seeds (smoke, random_normal, random_all, backpressure, back_to_back) | 85,080 | 0 | 25/25 PASSED, flags checked |
| vector_file: 200,324 targeted vectors from the M2 cross-check | 200,324 | 0 | 26,489 subnormal, 24,427 inf, 22,993 NaN, 21,909 zero results |

Reproduce:
- `python scripts/run_sim.py --dut iter --test <test> --seed <n>`
- `python scripts/run_sim.py --dut iter --test vector_file --plusarg VEC=../../m2_model_check/build/vectors.txt --plusarg WATCHDOG_MS=200`
  - Generate the vector file first with `python sim/m2_model_check/run.py 100000 3`.

## Latency and throughput (`sim/m5_latency/tb_lat.sv`)

| | Spec §8 | Measured |
|---|---|---|
| Latency (input-transfer edge → first edge with `out_valid` = 1) | 27 | **27** |
| Throughput, back-to-back, no backpressure | 1 / 28 cycles | **1 / 28 cycles** |

## Sensitivity check: deliberately broken RTL (temporary edits, reverted)

| Mutant | random_normal | random_all | 200k targeted vectors |
|---|---|---|---|
| Ties rounded away from zero (`up = g`) | PASSED (**missed**) | PASSED (**missed**) | FAILED, 393 mismatches |
| Sticky bit ignored (`up = g && lsb`) | FAILED, 1,205 | FAILED, 477 | – |

**Finding.** The random tests cannot detect a wrong tie-breaking rule.
- In division, exact ties only occur when the result is subnormal (docs/golden_model.md).
- Random stimulus almost never produces those results.
- This is a stimulus/coverage hole. It is closed in M6 by the `rounding_corners` and
  `underflow_subnormal` tests, with a CG-ROUND coverpoint that requires G=1, S=0 (exact tie) to be hit.
- Mutation testing (M9) will rerun this check automatically.
