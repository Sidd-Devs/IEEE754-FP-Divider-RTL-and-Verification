# M10 — FPGA implementation results (Vivado 2022.2, xc7a35tcpg236-1, Artix-7)

Generated from the Vivado reports by `scripts/fpga/collect.py`; reproduce with
`bash scripts/fpga/run_all.sh <period_ns> <designs...>` then `python scripts/fpga/collect.py`.

| Design | LUTs | FFs | DSP | BRAM | WNS @ 100 MHz (ns) | Fmax (MHz) | Latency (cycles) | Throughput | Dynamic power @ 100 MHz (mW) |
|---|---|---|---|---|---|---|---|---|---|
| v1 iterative (legacy) | 160 | 174 | 0 | 0 | +3.744 | 181 (built at 6.25 ns) | 29 | 1 / 30 cycles* | 3 |
| v1 pipelined (legacy) | 1651 | 1585 | 0 | 0 | +2.696 | 162 (built at 7.25 ns) | 26 | 1 / cycle | 24 |
| **v2 iterative** | 563 | 176 | 0 | 0 | +0.763 | 117 (built at 9.0 ns) | 29 | 1 / 30 cycles | 5 |
| **v2 pipelined** | 1737 | 1431 | 0 | 0 | +0.808 | 115 (built at 9.0 ns) | 29 | 1 / cycle | 38 |
| Xilinx Floating-Point IP 7.1 (divide) | 816 | 1482 | 0 | 0 | +5.693 | 272 (built at 4.3 ns) | 29 (configured) | 1 / cycle | 28 |

\* v1 iterative also silently drops every second back-to-back input (v1 bug 8).

## How the numbers were measured

- **Flow:** synthesis → opt → place → phys_opt → route, out-of-context (the 107-pin interface exceeds the
  106 I/O of the cpg236 package).
- **Fair timing:** every DUT port is registered in a harness (`scripts/fpga/fpga_wrap.sv`), so every timing
  path is register-to-register, including the DUT's input-side logic.
- **Area and power** are for the DUT instance only (`report_utilization -cells u_dut`).
- **Fmax** = 1 / (period − WNS) from a run built at a tight clock near each design's limit. Area and power
  come from the 100 MHz runs, so all designs are compared at the same clock.
- **Power** is Vivado's vectorless estimate (default switching activity), so treat it as a relative
  comparison, not a measurement.
- **The Xilinx IP** is configured without exception flags and does not support subnormals (it flushes them
  to zero). It is a performance reference, not a functional equivalent of v2.

## Timing closure (the M10 retiming)

| v2 design | Before retiming: L, WNS @ 100 MHz | Critical path before | After retiming: L, WNS @ 100 MHz | Fmax |
|---|---|---|---|---|
| iterative | 27, **−0.447 ns** (546 LUT, 138 FF) | input: LZC → mantissa compare → exponent subtract (11 levels) | 29, **+0.763 ns** (563 LUT, 176 FF) | ~117 MHz |
| pipelined | 27, **−0.612 ns** (1,768 LUT, 1,349 FF) | round stage: subnormal shift → round add → overflow check | 29, **+0.808 ns** (1,737 LUT, 1,431 FF) | ~115 MHz |

The fix:
- **Input side:** register the unpacked operands (the iterative design reuses its remainder/divisor
  registers), then pre-normalize in a separate cycle.
- **Output side:** split rounding into `fp_denorm` (subnormal shift + sticky) and `fp_round`
  (round + pack + flags).
- **Cost:** +2 cycles of latency, about +17 LUTs / +38 FFs (iterative) and +82 FFs (pipelined).
- **Re-verification:** the retimed RTL passed the full regression again (202/202 runs, 1,015,826 checked
  transactions, 0 mismatches, 0 SVA failures, 100% coverage) and mutation testing (18/18 killed).

The new critical path (14 levels) is inside `fp_denorm`: exponent → shift amount → mask → sticky OR. The next
step, if more speed were needed, would be computing sticky with a trailing-zero count instead of a mask.

## Takeaways

- **v2 vs v1:** v2 is correct (RNE, subnormals, 5 flags, backpressure). v1 is not (docs/v1_bugs.md).
  - That correctness costs logic: v2 iterative uses about 3.5× v1's LUTs, at ~117 vs ~181 MHz.
  - The v2 pipeline uses about the same LUTs as the v1 pipeline (1,737 vs 1,651) with **fewer flip-flops**
    (1,431 vs 1,585). Reasons: the compact special-case encoding, the 25-bit remainder (v1 used 49 bits),
    and no 37-bit special result carried through the pipe.
- **Iterative vs pipelined (v2):** about 3.1× fewer LUTs and 8× fewer FFs, for 30× lower throughput.
  This is the area/throughput trade-off the two micro-architectures exist to show.
- **vs Xilinx IP:**
  - The hand-written v2 pipeline reaches about 42% of the IP's Fmax with 2.1× its LUTs but 3% fewer FFs.
  - The IP does less: no subnormals, no flags.
  - It is also heavily optimized; its critical path is register-to-register between its own sub-pipelines.
