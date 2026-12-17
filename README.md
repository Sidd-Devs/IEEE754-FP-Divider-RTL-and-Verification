# IEEE-754 Floating-Point Divider: RTL + SystemVerilog Verification

An IEEE-754 binary32 divider in two micro-architectures (iterative and fully pipelined), verified with a
layered, constrained-random SystemVerilog testbench (no UVM). The testbench uses a bit-exact C golden
model (DPI-C), functional coverage, SVA assertions, regression and mutation testing. The design is then
implemented on a Xilinx Artix-7 FPGA and compared with the original v1 design and the Xilinx
Floating-Point IP.

This is version 2 of an earlier FPGA course project
([v1](https://github.com/Sidd-Devs/FPGA-IEEE-754-Floating-Point-Divider), kept unchanged in `legacy/`).
The new testbench was first run on v1, and it found 11 bugs there.

**Tools:** SystemVerilog, Vivado 2022.2 (xsim simulator + synthesis/implementation), DPI-C, Python.

## Highlights

| | |
|---|---|
| Design | binary32 `a / b`, round-to-nearest-even, full subnormal support (in and out), 5 IEEE flags, valid/ready with backpressure |
| Micro-architectures | iterative (563 LUT, 1 result / 30 cycles) and pipelined (1,737 LUT, 1 result / cycle), both 29-cycle latency |
| Regression | **202 / 202 runs passed**, **1,015,826 transactions** checked bit-exact (result + flags) |
| Functional coverage | **100%**: 112 / 112 bins, 9 covergroups, on both designs |
| Assertions | 16 SVA properties (14 active per design), **0 failures** |
| Mutation testing | **18 / 18** injected RTL bugs caught |
| Bugs found in v1 | **11**: no rounding, lost quotient bit, wrong subnormals, no flags, operands read late, dropped inputs, no backpressure, … |
| FPGA (xc7a35t) | both v2 designs meet 100 MHz after retiming (Fmax ~117 / ~115 MHz) |

---

## 1. Specification (summary; full: [docs/spec.md](docs/spec.md))

| Item | Behaviour |
|---|---|
| Format / rounding | IEEE-754 binary32, round-to-nearest, ties-to-even |
| Subnormals | supported as inputs (normalized with a leading-zero count) and outputs (gradual underflow) |
| Special cases | NaN in → canonical qNaN `0x7FC00000` (NV only for sNaN); 0/0, ∞/∞ → qNaN + NV; x/0 → ±∞ + DZ; ∞/x → ±∞; x/∞ → ±0 |
| Flags | `flags[4:0] = {NV, DZ, OF, UF, NX}`; UF = tiny **and** inexact; OF always with NX |
| Interface | `in_valid/in_ready` + `a, b` → `out_valid/out_ready` + `result, flags`; synchronous active-low reset |
| Protocol rules | operands captured at the handshake; output held while `out_ready = 0`; in-order; no lost or extra results |

## 2. RTL architecture (`rtl/`)

Both designs are built from the same blocks: `fp_unpack` (+ `lzc`) → `fp_special` → pre-normalize →
`fp_div_step` (restoring division, 1 bit per step, 25 steps) → `fp_denorm` → `fp_round`.

- **Pre-normalize:** if `ma < mb`, double the dividend so the quotient is always in [1, 2). Then
  25 quotient bits = 24 significant bits + guard, and sticky = (remainder ≠ 0).
- **Gradual underflow:** for subnormal results, `fp_denorm` shifts right before rounding and ORs the
  shifted-out bits into sticky.

```mermaid
flowchart LR
  subgraph PIPE["fp_div_pipe — 1 result/cycle, latency 29"]
    A["A: unpack, LZC,<br/>special cases,<br/>ea - eb"] --> B["B: pre-normalize"] --> D["D1 … D25:<br/>1 quotient bit<br/>per stage"] --> R1["R1: denormalize<br/>(subnormal shift,<br/>sticky)"] --> R2["R2: round + pack,<br/>flags, output reg"]
  end
```

```mermaid
stateDiagram-v2
  direction LR
  [*] --> IDLE
  IDLE --> PRE: in_valid && in_ready (capture operands)
  PRE --> DIV
  DIV --> DIV: 25 cycles
  DIV --> RND1
  RND1 --> RND2
  RND2 --> OUT
  OUT --> IDLE: out_ready
```

- `fp_div_iter`: the FSM above, reusing one division step (area-optimized). `in_ready` is high only in
  IDLE, and OUT holds the result until it is taken.
- `fp_div_pipe`: when the output is stalled (`out_valid && !out_ready`), every stage holds its value and
  `in_ready` drops.
  - Only control bits are reset.
  - Special-case results travel down the pipe as 6 bits instead of 37.

## 3. Verification environment (`tb/`)

```mermaid
flowchart LR
  T["test<br/>(configure)"] -.-> G
  G["generator<br/>(constrained random,<br/>derived txn classes)"] -->|mailbox| DR["driver<br/>(gaps, junk after handshake,<br/>backpressure, reset)"]
  DR -->|"interface + clocking blocks"| DUT["DUT<br/>iter / pipe / v1 via adapter"]
  DUT --> MI["monitor_in"] -->|mailbox| SB
  DUT --> MO["monitor_out"] -->|mailbox| SB["scoreboard<br/>(in-order, bug categories)"]
  SB <-->|DPI-C| GM["golden model<br/>(C, host FPU)"]
  SB --> COV["functional coverage"]
  SVA["SVA (bind)"] -.-> DUT
  WB["white-box rounding<br/>coverage"] -.-> DUT
```

- **Transactions:** each operand is built from `sign`, `exp` and `frac` fields constrained per operand
  class (zero, subnormal, normal, ∞, qNaN, sNaN). Class weights are chosen with `dist` in a separate
  "picker" step (a Vivado xsim workaround, see §6).
- **Derived classes** (`fp_txn_special`, `_underflow`, `_overflow`, `_rounding`) steer the stimulus into
  each corner region. Tests swap them in through polymorphism.
- **Golden model:** `tb/dpi/fdiv_ref.c`, which divides on the host FPU and reads its exception flags. It is
  trusted because it matches an independent exact-arithmetic Python model (`scripts/fp_ref.py`) on
  3 × 200,324 vectors ([docs/golden_model.md](docs/golden_model.md)).
- **Testbench self-check:** `tb/ref_dut.sv` is an ideal behavioural DUT with random latency. Every test
  must pass on it, which rules out false failures.

### Verification plan (full: [docs/vplan.md](docs/vplan.md))

| Test | Targets |
|---|---|
| smoke | directed values: spec corners and the v1 testbench values |
| random_normal / random_all | normal datapath / all 6 operand classes |
| special_cases | all 36 operand-class pairs |
| rounding_corners | exact quotients, short divisors, quotients near 1 |
| underflow_subnormal | subnormal results, exact ties, round-up to the smallest normal |
| overflow_boundary | results near 2^128 |
| backpressure / back_to_back | `out_ready` low 50% / maximum input rate |
| reset_mid_operation | random resets with transactions in flight (scoreboard flushes) |

- **Coverage:**
  - operand class a × b (36-bin cross), signs, result class, flags (with illegal bins), exponent difference;
  - handshake idle gaps, stall lengths, reset while busy or idle;
  - white-box rounding: path × G/S/lsb, round-up into the smallest normal, overflow.
- **Assertions:** no X, output stable while stalled, reset behaviour, no lost or extra transactions
  (in-flight counter), canonical NaN, `UF→NX`, `OF→NX`, `DZ→∞`, `NV→NaN`, exact latency,
  `in_ready` rules per design, and an input-stability check on the testbench itself.

## 4. Results

### Regression ([results/m8_regression.md](results/m8_regression.md))

| | fp_div_iter | fp_div_pipe |
|---|---|---|
| Runs (10 tests × 10 seeds + 200k targeted vectors) | 101 / 101 passed | 101 / 101 passed |
| Checked transactions | 507,978 | 507,848 |
| Mismatches / lost / extra / SVA failures | 0 / 0 / 0 / 0 | 0 / 0 / 0 / 0 |
| Merged functional coverage (xcrg) | 100% (112 / 112 bins) | 100% (112 / 112 bins) |

### Mutation testing ([results/m9_mutation.md](results/m9_mutation.md)): 18 / 18 killed

- **What was injected:** rounding, exponent, subnormal, overflow, flag and special-case bugs, v1-style
  protocol bugs, and pipeline stall bugs.
- **Targeted tests matter:**
  - Three mutants survive every purely random test. They are caught only by the corner tests: ties
    rounding away from zero (`underflow_subnormal`), overflow off by one (`overflow_boundary`), and a
    wrong pre-normalize compare (`rounding_corners`).
  - All stall bugs are caught only by backpressure tests.
- **Assertions:** they independently catch 9 of the 18, and point at the exact rule and cycle.

### Bugs found in v1 ([docs/v1_bugs.md](docs/v1_bugs.md))

The new testbench ran unchanged on v1 through thin port adapters. Running in modes that separate
numeric bugs from protocol bugs, it showed:
- truncation instead of rounding (62% of normal results off by 1–2 ulp, including a lost quotient bit);
- wrong subnormal inputs, and subnormal outputs flushed to zero;
- no exception flags;
- operands read one cycle after the handshake (**0 / 5,000** correct when inputs change after the transfer);
- inputs silently dropped (~50% in back-to-back traffic);
- no output backpressure;
- `ready` high during reset;
- non-standard HDL (a signal used before its declaration).

### FPGA implementation ([results/fpga_results.md](results/fpga_results.md))

Vivado 2022.2, xc7a35tcpg236-1, out-of-context, divider core only:

| Design | LUTs | FFs | DSP / BRAM | Fmax | Latency | Throughput | Dyn. power @ 100 MHz* |
|---|---|---|---|---|---|---|---|
| v1 iterative | 160 | 174 | 0 / 0 | ~181 MHz | 29 | 1 / 30 | 3 mW |
| v1 pipelined | 1,651 | 1,585 | 0 / 0 | ~162 MHz | 26 | 1 / cycle | 24 mW |
| **v2 iterative** | **563** | **176** | 0 / 0 | **~117 MHz** | 29 | 1 / 30 | 5 mW |
| **v2 pipelined** | **1,737** | **1,431** | 0 / 0 | **~115 MHz** | 29 | 1 / cycle | 38 mW |
| Xilinx FP IP 7.1 | 816 | 1,482 | 0 / 0 | ~272 MHz | 29 | 1 / cycle | 28 mW |

\*Vivado vectorless estimate. The Xilinx IP (as configured) has no exception flags and no subnormal support.

**Timing closure.** The first v2 build missed 100 MHz (WNS −0.45 / −0.61 ns).
- **Cause:** two paths were too long: input LZC → mantissa compare → exponent, and the round stage
  (subnormal shift → round add → overflow).
- **Fix:** both were split into two cycles (latency 27 → 29). Both designs now meet 100 MHz.
- **Re-verification:** the full regression and mutation suite were rerun on the retimed RTL.

## 5. Repository layout

```
rtl/        v2 RTL: fp_div_iter, fp_div_pipe and shared blocks
tb/         layered testbench: interface, transactions, generator, driver, monitors, scoreboard,
            coverage, environment, tests, tb_top, ref_dut; sva/ (assertions), dpi/ (golden model)
legacy/     v1 RTL, unchanged, plus adapters/ to the v2 interface
scripts/    run_sim.py, regression.py, mutate.py, fp_ref.py (exact model), legacy_matrix.sh,
            fpga/ (Vivado batch flow, register harness, results collector)
sim/        tool-capability test (m1), golden-model cross-check (m2), latency measurement
docs/       spec, verification plan, golden model, v1 bugs, xsim limitations
results/    regression, coverage, mutation and FPGA results (all from real runs)
```

## 6. How to run

Requirements: Vivado 2022.2 (xsim) and Python 3. Scripts expect Vivado at `D:\Vivado\2022.2\bin`;
set the `VIVADO_BIN` environment variable otherwise. Run from the repository root:

```
python scripts/run_sim.py --dut iter --test random_all --seed 1     # one test (DUTs: iter, pipe, ref, legacy_iter, legacy_pipe)
python scripts/regression.py --seeds 10 --vectors                  # full regression + merged coverage (~12 min)
python scripts/mutate.py                                           # mutation testing (~10 min)
bash   scripts/legacy_matrix.sh 1                                  # v1 bug-finding runs
bash   scripts/fpga/run_all.sh 10.0 v2_iter v2_pipe && python scripts/fpga/collect.py   # FPGA results
```

(`--vectors` needs the M2 vector file; create it first with `python sim/m2_model_check/run.py 100000 3`.)

**Vivado xsim limitations found and worked around** ([docs/xsim_capability.md](docs/xsim_capability.md)):
- `dist` is ignored when combined with implication constraints;
- some constraint forms make `randomize()` fail intermittently;
- `cover property` and `default disable iff` are not supported.

Every workaround is documented, and every `randomize()` call is checked.
