# fp_div v2 — Specification

| | |
|---|---|
| Status | **Draft for review (M4).** Decisions in §1–§6 were approved at M0. §7–§8 are the proposed design. |
| Applies to | `fp_div_iter` (iterative, area-optimized) and `fp_div_pipe` (pipelined, 1 result/cycle) |
| Golden model | `tb/dpi/fdiv_ref.c` (x86-64 SSE), cross-checked by `scripts/fp_ref.py`; see docs/golden_model.md |

Both designs have **the same ports, the same numeric behaviour and the same latency**. They differ only
in throughput and area. The testbench treats them as interchangeable.

---

## 1. Function

`result = a / b`, IEEE-754-2008 binary32, round-to-nearest-ties-to-even (RNE), with the five IEEE
exception flags. For every input pair, `result` and `flags` must equal the golden model bit for bit.

## 2. Number format and operand classes

`x[31]` = sign, `x[30:23]` = biased exponent E (bias 127), `x[22:0]` = fraction F.

| Class | E | F | Value |
|---|---|---|---|
| Zero | 0 | 0 | ±0 |
| Subnormal | 0 | ≠ 0 | ±0.F × 2^-126 |
| Normal | 1–254 | any | ±1.F × 2^(E−127) |
| Infinity | 255 | 0 | ±∞ |
| Quiet NaN (qNaN) | 255 | F[22] = 1 | — |
| Signaling NaN (sNaN) | 255 | F[22] = 0, F ≠ 0 | — |

## 3. Special cases (checked in this priority order)

| # | Operands | Result | Flags |
|---|---|---|---|
| 1 | a or b is NaN | `0x7FC00000` (canonical qNaN) | NV if a or b is **sNaN**, else none |
| 2 | ∞ / ∞ | `0x7FC00000` | NV |
| 3 | 0 / 0 | `0x7FC00000` | NV |
| 4 | ∞ / finite (including 0) | ±∞ | none |
| 5 | finite / ∞ | ±0 | none |
| 6 | 0 / finite non-zero | ±0 | none |
| 7 | finite non-zero / 0 | ±∞ | DZ |
| 8 | anything else | computed (§4) | as computed |

The sign of every non-NaN result is `sign(a) XOR sign(b)`. NaN results are always the positive canonical
`0x7FC00000`; the payload is not propagated.

## 4. Rounding, underflow and overflow

1. **Exact quotient.** Both operands are normalized to `1.xxx` form (subnormals via a leading-zero
   count), so the quotient is q = (ma / mb) × 2^(ea − eb).
2. **Rounding.** RNE: keep 24 significant bits.
   - G = the first dropped bit, S = OR of all later bits (sticky).
   - Round up when `G && (S || lsb)`. At an exact tie (G=1, S=0) the result rounds to the even value.
3. **Subnormal results (gradual underflow).** If the result exponent is below the normal range, the
   significand is shifted right into the subnormal range **before** rounding. Shifted-out bits go into
   G/S. A subnormal that rounds up may become the smallest normal number (`0x00800000`).
4. **Overflow.** If the rounded result is ≥ 2^128, the result is ±∞ with OF + NX.
5. **Tininess** is detected after rounding (x86 behaviour). For division this gives the same answer as
   "before rounding" (proof in docs/golden_model.md). It is stated here for completeness.

## 5. Flags

`flags[4:0] = {NV, DZ, OF, UF, NX}`, valid in the same cycle as `result` (whenever `out_valid = 1`).

| Flag | Bit | Set when |
|---|---|---|
| NV (invalid) | 4 | rows 1 (sNaN only), 2, 3 of §3 |
| DZ (divide by zero) | 3 | row 7 of §3 |
| OF (overflow) | 2 | §4.4 |
| UF (underflow) | 1 | result is tiny **and** inexact |
| NX (inexact) | 0 | rounded result ≠ exact quotient; always set together with OF |

Invariants (checked by assertions): `UF → NX`, `OF → NX`, `DZ → result is ±∞`, `NV → result is NaN`.

## 6. Interface

### 6.1 Ports

| Port | Dir | Width | Description |
|---|---|---|---|
| `clk` | in | 1 | clock, all logic on the rising edge |
| `rst_n` | in | 1 | **synchronous**, active-low reset |
| `in_valid` | in | 1 | `a`, `b` are valid |
| `in_ready` | out | 1 | DUT can accept an input this cycle |
| `a`, `b` | in | 32 | dividend, divisor |
| `out_valid` | out | 1 | `result`, `flags` are valid |
| `out_ready` | in | 1 | consumer takes the output this cycle |
| `result` | out | 32 | quotient |
| `flags` | out | 5 | `{NV, DZ, OF, UF, NX}` |

### 6.2 Handshake rules (valid/ready, both sides)

- **R1.** A transfer happens on a rising edge where `valid && ready` are both 1.
- **R2.** The source holds `valid` and its data stable until the transfer. The testbench guarantees this
  on the input side; the DUT guarantees it on the output side.
- **R3.** `a` and `b` are captured **at the input transfer**. Their values after that edge do not matter
  (fixes v1 bug 7).
- **R4.** While `out_valid && !out_ready`, the DUT keeps `out_valid`, `result` and `flags` unchanged
  (fixes v1 bug 9).
- **R5.** `out_valid` never depends on `out_ready` combinationally. `in_ready` never depends on `in_valid`.
- **R6.** Results come out in the same order as the inputs were accepted.
- **R7.** Every accepted input produces exactly one output (fixes v1 bug 8).

### 6.3 Reset

No transfer (input or output) happens on an edge where `rst_n = 0`.
While `rst_n = 0` at a rising edge: all in-flight work is discarded and the DUT drives `in_ready = 0` and
`out_valid = 0` from the next cycle. `in_ready` returns to 1 on the cycle after reset is released.

### 6.4 Timing (L = latency, §8)

```
clk        _|‾|_|‾|_|‾|_ ... _|‾|_|‾|_|‾|_|‾|_
in_valid   __/‾‾‾\_________________________
in_ready   ‾‾‾‾‾‾‾‾ (iter: low until output taken)
a, b       ==<A,B>=  (may change freely after the transfer)
                 ^ transfer at edge 0
out_valid  ______________________/‾‾‾‾‾‾‾\__   first sampled high at edge L
out_ready  __________________________/‾‾\__   output transfer when both high
result     ======================<  Q  >===   held stable while out_ready = 0
```

## 7. Micro-architecture (proposed)

### 7.1 Shared building blocks (`rtl/`)

| Module | Function |
|---|---|
| `fp_unpack` | split fields, classify operand (§2); normalize subnormals with `lzc` → `1.xxx` significand + signed exponent |
| `lzc` | leading-zero count of the 23-bit fraction |
| `fp_special` | §3 priority table → special result, flags, `is_special` |
| `fp_div_step` | one restoring-division step: compare, subtract, shift, 1 quotient bit |
| `fp_denorm` | §4: biased exponent; for subnormal results shift right into range, ORing shifted-out bits into sticky |
| `fp_round` | §4–§5: RNE `G && (S \|\| lsb)`, carry/exponent fix-up, overflow, pack, flags |

### 7.2 Mantissa division

1. **Pre-normalize:** if `ma < mb`, use `2·ma` and exponent − 1, so the quotient is always in [1, 2).
   This removes v1's post-shift (the source of bug 2) and means no quotient bit is ever wasted.
2. **25 restoring steps**, 1 bit each: 1 integer bit + 23 fraction bits + G.
3. **Sticky** S = (final remainder ≠ 0). Exact, because restoring division keeps the true remainder.

### 7.3 `fp_div_iter` (area-optimized)

FSM: `IDLE → PRE → DIV (25 cycles) → RND1 → RND2 → OUT`.
- Unpack + special-case logic run in the accept cycle; significands, the exponent difference and the
  special result are registered at the transfer (significands reuse the `rem`/`dvsr` registers).
- `PRE` does the pre-normalize compare; `RND1` = `fp_denorm`, `RND2` = `fp_round`.
- One shared `fp_div_step` is reused 25 times.
- `in_ready = (state == IDLE)`.
- `OUT` holds the result until `out_ready`, then goes back to `IDLE`.
- Special cases still pass through all states, so latency is fixed.

### 7.4 `fp_div_pipe` (1 result per cycle)

```
stage:  A (unpack)  ->  B (pre-normalize)  ->  D1 ... D25 (one div step each)  ->  R1 (denormalize)  ->  R2 (round + output register)
```
- A `valid` bit travels with each stage.
- **Stall:** `stall = out_valid && !out_ready`. When stalled, every stage register holds its value and
  `in_ready = !stall`. Simple and safe; the cost is a combinational path `out_ready → in_ready`.
- Bubbles are not squashed during a stall. A skid buffer is an optional later improvement.

## 8. Performance (measured: simulation for latency/throughput, Vivado 2022.2 for timing)

| | `fp_div_iter` | `fp_div_pipe` |
|---|---|---|
| Latency L (accept edge → first edge with `out_valid` sampled 1) | 29 cycles | 29 cycles |
| Throughput (no backpressure) | 1 result / 30 cycles | 1 result / cycle |
| Clock target | 100 MHz on xc7a35tcpg236-1: met (results/fpga_results.md) | met |

The exact latency is checked by assertions (docs/vplan.md, A-LAT-*).

**Change history:** M4–M9 used L = 27 (throughput 1/28 for the iterative design). In M10, synthesis
missed 100 MHz (WNS −0.45 / −0.61 ns): the critical paths were the input side (LZC → mantissa compare →
exponent) and the round stage (subnormal shift → round add → overflow check). Both were split into two
cycles (pre-normalize stage; denormalize/round stages), giving L = 29. Everything was then re-verified
(full regression + mutation testing).

## 9. Out of scope

Other formats (binary16/64), rounding modes other than RNE, NaN payload propagation, early termination
for special cases, and a skid buffer (stretch goals only).
