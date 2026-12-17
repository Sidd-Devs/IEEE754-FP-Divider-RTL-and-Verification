`timescale 1ns/1ps
// Interface between the testbench and any divider DUT (v2 or legacy-through-adapter).
// Handshake rule: a transfer happens on a rising edge where valid && ready are both 1.
interface fp_div_if (input logic clk);
  logic        rst_n;        // synchronous, active-low
  logic        in_valid;
  logic        in_ready;
  logic [31:0] a, b;         // a / b
  logic        out_valid;
  logic        out_ready;
  logic [31:0] result;
  logic [4:0]  flags;        // {NV, DZ, OF, UF, NX}

  // Driver's view. Outputs change 1 ns after the edge (avoids races with the DUT);
  // inputs are sampled just before the edge (#1step) = the value the DUT also saw.
  clocking drv_cb @(posedge clk);
    default input #1step output #1;
    output in_valid, a, b, out_ready;
    input  in_ready, out_valid;
    inout  rst_n;      // driven by the TB, and also read back: no transfer while in reset
  endclocking

  // Monitors' view: sample only, never drive.
  clocking mon_cb @(posedge clk);
    default input #1step;
    input rst_n, in_valid, in_ready, a, b, out_valid, out_ready, result, flags;
  endclocking

  modport DRV (clocking drv_cb);
  modport MON (clocking mon_cb);
  modport DUT (input  clk, rst_n, in_valid, a, b, out_ready,
               output in_ready, out_valid, result, flags);
endinterface
