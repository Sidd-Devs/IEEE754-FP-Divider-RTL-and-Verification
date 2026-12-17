# M6 — Coverage, assertions and corner tests on fp_div_iter (seed 1)

> **Note (M10):** this milestone was measured on the pre-retiming RTL (latency 27). Both v2 designs were
> later retimed to meet 100 MHz (latency 29) and fully re-verified; see results/fpga_results.md and
> results/m8_regression.md for the final numbers.

## Tests (10) — all PASSED on `fp_div_iter` and on `ref_dut`, 0 assertion failures

| Test | Transactions | Mismatches | What it targets |
|---|---|---|---|
| smoke | 16 | 0 | directed values |
| random_normal | 5,000 | 0 | normal datapath |
| random_all | 5,000 | 0 | all operand classes |
| backpressure | 2,000 | 0 | `out_ready` low 50% |
| back_to_back | 5,000 | 0 | no idle gaps |
| special_cases | 3,000 | 0 | all 36 operand-class pairs |
| rounding_corners | 3,000 | 0 | exact quotients, short divisors, quotients near 1 |
| underflow_subnormal | 3,000 | 0 | subnormal results, exact ties, round-up to min normal |
| overflow_boundary | 3,000 | 0 | results near 2^128 |
| reset_mid_operation | 2,000 (1,771 answered, 229 flushed by reset) | 0 | random resets with traffic in flight |

## Functional coverage (merged with `xcrg` over the 10 tests): **100%**

All 9 covergroups at 100%: `cg_ops` (36-bin cross), `cg_sign`, `cg_res`, `cg_flags` (legal combos +
illegal bins), `cg_expd`, `cg_in_idle`, `cg_stall`, `cg_reset`, `cg_round` (white-box).
Summary: `results/m6_coverage_iter_merged.txt`.

Coverage closure:
- **First merge: 98.1%.** Only `cg_round` was below 100% (83.3%). Its missing bin was "subnormal result
  rounds up into the smallest normal number".
- **Why that bin is hard to hit:** it only happens through an exact tie (a = 1.111…1, b = a power of two,
  quotient exactly halfway below 2^-126). Random fractions are almost never all ones.
- **Fix:** an `ones_a` knob in `fp_txn_underflow`.
- **Result:** 13 hits, close to the ~13 estimated. Merged coverage reached 100%.

Ignored bin (with reason): a tie (G=1, S=0) on the **normal** rounding path. It is mathematically
impossible for division (docs/golden_model.md). It was never hit in any run, which confirms this.

## Assertions: 12 generic + 2 iterative-only (14 active on fp_div_iter), 0 failures

## Mutants (temporary RTL edits, reverted)

| Mutant | Caught by |
|---|---|
| Ties rounded away from zero | underflow_subnormal: scoreboard, 19 mismatches (**missed in M5**: hole now closed) |
| `in_ready` also high in the OUT state | every test: assertions (A-INFLIGHT, A-ITER-BUSY…) + scoreboard |
| Output not held when `out_ready` = 0 | backpressure test only: A-OUT-STABLE + scoreboard |

## xsim limitations found in this milestone

`default disable iff` is not supported; an `inside` constraint on a signed difference failed; and
`get_coverage()` in a `final` block was inaccurate. Details and workarounds: docs/xsim_capability.md.
