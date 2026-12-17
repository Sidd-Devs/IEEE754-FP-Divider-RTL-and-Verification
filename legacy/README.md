# Legacy (v1) sources — do not modify

Copied unchanged from https://github.com/Sidd-Devs/FPGA-IEEE-754-Floating-Point-Divider
at commit 6cf980a22fa044a3fde265ef9d7f976b4772afa8.

- `iterative/`  — `fp_div_iterative` (non-pipelined subtractive divider) + original TB + XDC
- `pipelined/`  — `fp_div_iterative_pipe` (pipelined subtractive divider) + original TB + XDC
- `fp_ip/`      — Xilinx Floating-Point IP wrapper, AXI-Stream driver, IP config, TB + XDC
- `adapters/`   — thin wrappers (written for v2) that map v1 ports onto the v2 valid/ready interface
