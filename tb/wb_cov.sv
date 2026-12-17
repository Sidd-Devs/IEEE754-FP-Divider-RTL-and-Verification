`timescale 1ns/1ps
// CG-ROUND: white-box coverage of the rounding step inside the DUT (docs/vplan.md §4).
// Sampled on every clock where `en` is 1 (the DUT is rounding a non-special result).
// tb_top connects it to the right internal signals of each v2 design.
module wb_round_cov (
  input logic clk,
  input logic en,
  input logic path_sub,          // 1 = subnormal result path, 0 = normal path
  input logic g, s, lsb,         // guard, sticky, lsb at the rounding point
  input logic up,                // rounded up
  input logic min_norm,          // subnormal rounded up into the smallest normal number
  input logic ovf                // overflow to infinity
);
  covergroup cg_round @(posedge clk iff en);
    cp_path : coverpoint path_sub { bins normal = {0}; bins subnormal = {1}; }
    cp_gsl  : coverpoint {g, s, lsb} { bins gsl[] = {[0:7]}; }
    // An exact tie (G=1, S=0) is impossible for a NORMAL division result: a quotient of two
    // 24-bit significands is either exact or never ends in exactly ...1000 (docs/golden_model.md).
    x_round : cross cp_path, cp_gsl {
      ignore_bins normal_tie = binsof(cp_path.normal) && binsof(cp_gsl) intersect {3'b100, 3'b101};
    }
    cp_up   : coverpoint up;
    cp_minn : coverpoint min_norm { bins hit = {1}; }
    cp_ovf  : coverpoint ovf      { bins hit = {1}; }
  endgroup

  cg_round cg = new();

  // Per-run numbers: use the xcrg report (a get_coverage() call in a final block was
  // inaccurate in xsim 2022.2).
endmodule
