`timescale 1ns/1ps
// Thin wrapper: presents the v1 iterative divider (fp_div_iterative) with the v2 port list,
// so the same testbench can run on it. No logic is added; differences are left visible:
//  * v1 has no exception flags          -> flags tied to 0 (run with +NO_FLAG_CHECK)
//  * v1 has no output backpressure      -> out_ready is ignored; valid_out is a 1-cycle pulse
//  * v1 reset is asynchronous           -> works with the TB's multi-cycle reset
module legacy_iter_adapter (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        in_valid,
  output logic        in_ready,
  input  logic [31:0] a,
  input  logic [31:0] b,
  output logic        out_valid,
  input  logic        out_ready,
  output logic [31:0] result,
  output logic [4:0]  flags
);
  fp_div_iterative u_v1 (
    .clk       (clk),
    .rst_n     (rst_n),
    .valid_in  (in_valid),
    .a         (a),
    .b         (b),
    .ready     (in_ready),
    .valid_out (out_valid),
    .result    (result)
  );
  assign flags = 5'b0;
endmodule
