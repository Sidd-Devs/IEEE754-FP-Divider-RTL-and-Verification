| Design | LUTs | FFs | DSP | BRAM | WNS @ 100 MHz (ns) | Fmax (MHz) | Latency (cycles) | Throughput | Dynamic power @ 100 MHz (mW) |
|---|---|---|---|---|---|---|---|---|---|
| v1 iterative (legacy) | 160 | 174 | 0 | 0 | +3.744 | 181 (built at 6.25 ns) | 29 | 1 / 30 cycles* | 3 |
| v1 pipelined (legacy) | 1651 | 1585 | 0 | 0 | +2.696 | 162 (built at 7.25 ns) | 26 | 1 / cycle | 24 |
| **v2 iterative** | 563 | 176 | 0 | 0 | +0.763 | 117 (built at 9.0 ns) | 29 | 1 / 30 cycles | 5 |
| **v2 pipelined** | 1737 | 1431 | 0 | 0 | +0.808 | 115 (built at 9.0 ns) | 29 | 1 / cycle | 38 |
| Xilinx Floating-Point IP 7.1 (divide) | 816 | 1482 | 0 | 0 | +5.693 | 272 (built at 4.3 ns) | 29 (configured) | 1 / cycle | 28 |
