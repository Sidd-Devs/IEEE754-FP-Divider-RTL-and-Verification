`timescale 1ns/1ps
// Assertions for the divider interface and output invariants (docs/vplan.md §5).
// Attached to a DUT with `bind` (see tb_top.sv), so the DUT code stays untouched.
//   MODE 0 = generic (protocol + invariants only), 1 = iterative, 2 = pipelined
// Every failure prints "SVA FAIL <id>"; the run script treats any such line as a failed test.
module fp_div_sva #(
  parameter int MODE         = 0,
  parameter int LAT          = 27,    // latency for the latency check (MODE 1)
  parameter int MAX_INFLIGHT = 1      // transactions that may be inside the DUT at once
) (
  input logic        clk,
  input logic        rst_n,
  input logic        in_valid,
  input logic        in_ready,
  input logic [31:0] a,
  input logic [31:0] b,
  input logic        out_valid,
  input logic        out_ready,
  input logic [31:0] result,
  input logic [4:0]  flags
);
  localparam logic [31:0] QNAN = 32'h7FC0_0000;

  logic acc_in, acc_out;
  assign acc_in  = in_valid  && in_ready;
  assign acc_out = out_valid && out_ready;

  // Number of transactions accepted but not yet answered.
  int inflight;
  always_ff @(posedge clk)
    if (!rst_n) inflight <= 0;
    else        inflight <= inflight + int'(acc_in) - int'(acc_out);

  // Clock + reset for every property. (xsim 2022.2 does not support `default disable iff`.)
  `define FP_SVA_CK @(posedge clk) disable iff (rst_n !== 1'b1)   // X before reset = in reset

  // ---------------------------------------------------------------- A-NO-X
  A_NO_X_CTRL: assert property (`FP_SVA_CK !$isunknown({in_ready, out_valid}))
    else $error("SVA FAIL A-NO-X-CTRL: in_ready/out_valid unknown");
  A_NO_X_DATA: assert property (`FP_SVA_CK out_valid |-> !$isunknown({result, flags}))
    else $error("SVA FAIL A-NO-X-DATA: result/flags unknown while out_valid");

  // ---------------------------------------------------------------- A-OUT-STABLE (spec R4)
  A_OUT_STABLE: assert property (`FP_SVA_CK out_valid && !out_ready |=> out_valid && $stable(result) && $stable(flags))
    else $error("SVA FAIL A-OUT-STABLE: output changed or dropped while stalled");

  // ---------------------------------------------------------------- A-RESET (spec §6.3)
  A_RESET: assert property (@(posedge clk) !rst_n |=> !out_valid && !in_ready)
    else $error("SVA FAIL A-RESET: out_valid/in_ready not low after reset");

  // ---------------------------------------------------------------- A-INFLIGHT (spec R6, R7)
  A_NO_SPURIOUS_OUT: assert property (`FP_SVA_CK acc_out |-> inflight > 0)
    else $error("SVA FAIL A-INFLIGHT: output with no input pending");
  A_INFLIGHT_MAX: assert property (`FP_SVA_CK inflight <= MAX_INFLIGHT)
    else $error("SVA FAIL A-INFLIGHT: %0d transactions in flight (max %0d)", inflight, MAX_INFLIGHT);

  // ---------------------------------------------------------------- output invariants (spec §3, §5)
  A_NAN_CANON: assert property (`FP_SVA_CK out_valid && result[30:23] == 8'hFF && result[22:0] != 0 |-> result == QNAN)
    else $error("SVA FAIL A-NAN-CANON: NaN result %h is not canonical", result);
  A_UF_NX: assert property (`FP_SVA_CK out_valid && flags[1] |-> flags[0])
    else $error("SVA FAIL A-UF-NX: UF without NX");
  A_OF_NX: assert property (`FP_SVA_CK out_valid && flags[2] |-> flags[0])
    else $error("SVA FAIL A-OF-NX: OF without NX");
  A_DZ_INF: assert property (`FP_SVA_CK out_valid && flags[3] |-> result[30:0] == 31'h7F80_0000)
    else $error("SVA FAIL A-DZ-INF: DZ but result %h is not infinity", result);
  A_NV_NAN: assert property (`FP_SVA_CK out_valid && flags[4] |-> result == QNAN)
    else $error("SVA FAIL A-NV-NAN: NV but result %h is not qNaN", result);

  // ---------------------------------------------------------------- A-IN-STABLE (checks the TB)
  A_IN_STABLE: assert property (`FP_SVA_CK in_valid && !in_ready |=> in_valid && $stable(a) && $stable(b))
    else $error("SVA FAIL A-IN-STABLE: testbench changed/dropped an input before it was accepted");

  // ---------------------------------------------------------------- design-specific
  generate
    if (MODE == 1) begin : g_iter
      A_ITER_BUSY: assert property (`FP_SVA_CK inflight != 0 |-> !in_ready)
        else $error("SVA FAIL A-ITER-BUSY: in_ready high while a division is in flight");
      A_LAT_ITER: assert property (`FP_SVA_CK acc_in |=> (!out_valid) [*LAT-1] ##1 out_valid)
        else $error("SVA FAIL A-LAT-ITER: out_valid not exactly %0d cycles after accept", LAT);
    end
    if (MODE == 2) begin : g_pipe
      logic stall;
      assign stall = out_valid && !out_ready;
      // Skipped on the first cycle after reset: in_ready comes back one cycle later (spec §6.3).
      A_PIPE_READY: assert property (`FP_SVA_CK $past(rst_n) |-> in_ready == !stall)
        else $error("SVA FAIL A-PIPE-READY: in_ready != !stall");
      // Without a stall, the pipeline is a pure delay of LAT cycles.
      A_LAT_PIPE: assert property (`FP_SVA_CK acc_in ##1 (!stall) [*LAT-1] |=> out_valid)
        else $error("SVA FAIL A-LAT-PIPE: no output %0d cycles after an unstalled accept", LAT);
    end
  endgenerate
  `undef FP_SVA_CK
endmodule
