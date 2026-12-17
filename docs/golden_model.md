# M2 — Golden reference model

## What it is

`tb/dpi/fdiv_ref.c` is called from SystemVerilog through DPI-C:

```systemverilog
import "DPI-C" function void fdiv_ref(input int unsigned a, input int unsigned b,
                                      output int unsigned res, output int unsigned flags);
```

How it works:
1. It bit-casts `a` and `b` to C `float`.
2. It clears the FPU exception flags and divides on the host FPU (x86-64 SSE).
3. It reads the exception flags back and maps them to `{NV, DZ, OF, UF, NX}`.
4. It replaces any NaN result with the canonical `0x7FC00000`.

## Why we trust it

1. **Hand-computed vectors:** 14 cases from docs/spec.md (exact, NX, DZ, NV, sNaN, qNaN, overflow,
   subnormal results, ties into the subnormal range, subnormal inputs). All 14 match, checked in M1.
2. **Independent second model:** `scripts/fp_ref.py` uses exact rational arithmetic (`fractions.Fraction`).
   It implements round-to-nearest-even, gradual underflow, tininess after rounding and all 5 flags by hand.
   It shares no method with the C model.
3. **Cross-check** (`sim/m2_model_check/run.py`):

   | Seed | Vectors | Mismatches |
   |---|---|---|
   | 1 | 200,324 | 0 |
   | 2 | 200,324 | 0 |
   | 3 | 200,324 | 0 |

   The vector mix per seed:

   | Category | Vectors | What it covers |
   |---|---|---|
   | random_all | 100,000 | all 6 operand classes, weighted |
   | underflow | 25,000 | results near the underflow boundary |
   | overflow | 25,000 | results near the overflow boundary |
   | pow2_ties | 25,000 | exact ties in the subnormal range |
   | subnormal_in | 25,000 | subnormal operands |
   | edge_pairs | 324 | all pairs of 18 edge values |

   Seed 1 reached every result class (norm 104k, sub 27k, zero 22k, inf 24k, NaN 23k) and set every flag
   (NV 12k, DZ 4.5k, OF 15k, UF 39k, NX 146k).
4. **Sensitivity (negative) tests:** the same comparison was run with the Python model deliberately broken.

   | Deliberate bug | Mismatches |
   |---|---|
   | Ties rounded away from zero | 393 |
   | Truncation instead of rounding (v1 behaviour) | 59,662 |

   So the comparison really does detect rounding errors.

## Things worth knowing (interview points)

- **In division, ties only happen when the result is subnormal.**
  - The quotient of two 24-bit significands is either exact or has an infinite binary expansion.
  - It can't be exactly halfway between two 24-bit values.
  - Once the result is shifted into the subnormal range, low bits fall off, so exact halfway cases appear
    (e.g. dividing by a power of two).
  - That's why the `pow2_ties` category exists. It is the only one that exposes a ties-away bug (393 cases).
- **For binary32 division, "tininess before rounding" and "after rounding" never disagree.**
  - The two rules differ only if the exact quotient lies in [2^-126·(1−2^-25), 2^-126).
  - With 24-bit integer significands A and B, |A/B − 1| ≥ 1/B ≥ 2^-24, so the quotient can never fall in
    that window.
  - So the spec's choice of after-rounding matters for multiply/add/FMA, but not for this divider.
  - Confirmed: a before-rounding variant of the model gave 0 differences on 200k vectors.
