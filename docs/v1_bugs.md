# M3 — Bugs found in the v1 (legacy) dividers

The new layered testbench was run, unchanged, on both v1 designs through thin port adapters
(`legacy/adapters/`). The v1 RTL itself was not modified. Raw output: `results/m3_legacy_seed1.txt`
(seed 1; reproduce with `bash scripts/legacy_matrix.sh 1`).

## Step 1: the testbench was proven first

Every test **PASSES** on `ref_dut` (`tb/ref_dut.sv`), an ideal behavioural DUT. It has random latency
(1–8 cycles), a 4-entry buffer and exact valid/ready behaviour, including backpressure.

| Test | Transactions | Mismatches |
|---|---|---|
| smoke | 16 | 0 |
| random_normal | 5,000 | 0 |
| random_all | 5,000 | 0 |
| backpressure | 2,000 | 0 |
| back_to_back | 5,000 | 0 |

So every failure below is a DUT bug, not a testbench bug.

## Step 2: separating the bug types

| Mode | What the driver does | Bugs it can show |
|---|---|---|
| normal | random gaps, random junk on `a`/`b` right after each handshake, optional backpressure | all |
| SERIAL | one transaction at a time, `a`/`b` held | numeric only |
| SERIAL+JUNK | one transaction at a time, junk on `a`/`b` after the handshake | numeric + late operand read |

Flags are not compared for v1 (it has none), so all numbers below are about `result` only.

## Results (seed 1)

### Numeric bugs (SERIAL mode, identical for both v1 designs — they share the datapath)

| Test | Wrong / total | Round 1 ulp | 2 ulp | Subnormal input | Underflow output |
|---|---|---|---|---|---|
| random_normal (normal operands, mid-range exponents) | 3,116 / 5,000 (62%) | 2,552 | 564 | – | – |
| random_all (all operand classes) | 1,584 / 5,000 (32%) | 674 | 155 | 681 | 74 |
| smoke (16 directed values) | 5 / 16 | 1 | – | 1 | 3 |

NaN, infinity, zero and divide-by-zero **results** were all correct in SERIAL mode.

### Protocol bugs

| DUT | Test / mode | Accepted in | Results out | Lost | Correct |
|---|---|---|---|---|---|
| v1 iterative | random_normal, SERIAL+JUNK | 5,000 | 5,000 | 0 | **0** |
| v1 pipelined | random_normal, SERIAL+JUNK | 5,000 | 5,000 | 0 | 1,884 (= SERIAL, unaffected) |
| v1 iterative | random_normal, normal | 5,000 | 2,503 | **2,497** | 0 |
| v1 iterative | back_to_back, normal | 5,000 | 2,500 | **2,500** | – |
| v1 iterative | backpressure (50%), normal | 2,000 | 522 | **1,478** | – |
| v1 pipelined | back_to_back, normal | 5,000 | 5,000 | 0 | same as SERIAL |
| v1 pipelined | backpressure (50%), normal | 2,000 | 971 | **1,029** | – |

## Bug list

| # | Bug | Design | Evidence | Root cause in v1 RTL |
|---|---|---|---|---|
| 1 | No rounding (truncation) | both | 2,552 results 1 ulp too low (random_normal) | `result <= {sign, exp, mant_tmp[22:0]}`: guard/round/sticky never computed |
| 2 | Lost quotient bit | both | 564 results 2 ulp too low, last bit always 0 | `mant_tmp = quot << 1` shifts in a 0 when quotient MSB is 0; a 25th quotient bit is never computed |
| 3 | Subnormal inputs wrong | both | 681 mismatches (random_all) | mantissa `{0, frac}` but exponent left at field 0 (should be 1−127), no normalization shift |
| 4 | Subnormal outputs flushed to zero | both | 74 mismatches; e.g. `0x00800000 / 2` gives 0, should be `0x00400000` | `exp_tmp <= 0` gives 0 (no gradual underflow) |
| 5 | No exception flags | both | flags not available at all (checking disabled) | no NV/DZ/OF/UF/NX outputs |
| 6 | sNaN not distinguished | both | sNaN in gives qNaN out, but no invalid flag possible | same NaN path for qNaN and sNaN |
| 7 | Operands read one cycle after the handshake | iterative | SERIAL+JUNK: **0 / 5,000** correct | `a`, `b` used in `S_PREP`, not captured when `valid_in && ready` |
| 8 | Inputs silently dropped | iterative | about 50% lost in back-to-back traffic (2,500 / 5,000) | `ready = 1` during `S_DONE`, but the FSM ignores `valid_in` there |
| 9 | No output backpressure | both | 50% backpressure: 1,478 (iter) and 1,029 (pipe) results lost | no `out_ready`; `valid_out` is a 1-cycle pulse; pipe `ready` tied to 1 |
| 10 | Not standard-compliant HDL | pipelined | xsim `xvlog` error VRFC 10-3380 | `result_next` used before its declaration (Vivado synthesis tolerated it; needs `xvlog --relax`) |

| 11 | `ready` high during reset | both | assertion A-RESET (4 failures per run) | v1 iterative sets `ready <= 1` in reset; v1 pipe ties `ready = 1` |

Bugs 1–9 were predicted by reading the v1 RTL before any simulation and are now confirmed by simulation.
Bugs 10 and 11 are new. All of them are fixed in v2 (M5/M7).

## Lessons learned while building the checker

- The first scoreboard tried to "resynchronize" after a lost transaction, by matching the output
  against the next few expected values. On v1 this gave **false "dropped" reports**: v1 wrongly
  outputs 0 for flushed subnormals, and 0 was also the correct answer for a later transaction.
  The scoreboard now compares strictly in order, and lost transactions are counted as
  `accepted inputs − outputs`. Failure categories are only read from runs where nothing was lost.
- `matches` is a reserved SystemVerilog keyword and can't be used as a function name.

## Assertions on v1 (M6)

The same SVA module (docs/vplan.md §5) was bound to the v1 adapters in generic mode (seed 1):

| v1 design / test | Assertion failures | Bug |
|---|---|---|
| iterative / random_all | A-INFLIGHT 72,612 · A-RESET 4 | 8 (inputs accepted, never answered), 11 |
| iterative / backpressure | A-INFLIGHT 28,831 · A-OUT-STABLE 487 · A-RESET 4 | 8, 9, 11 |
| pipelined / random_all | A-RESET 4 | 11 |
| pipelined / backpressure | A-INFLIGHT 5,586 · A-OUT-STABLE 968 · A-RESET 4 | 9, 11 |

The assertions find the protocol bugs at the exact cycle they happen, without any reference model.
The numeric bugs (1–4) are only visible to the scoreboard.
