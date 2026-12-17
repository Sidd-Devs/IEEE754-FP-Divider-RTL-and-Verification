`timescale 1ns/1ps
// All testbench classes live in this package. Compile fp_div_if.sv BEFORE this file,
// with the include path pointing at tb/ (xvlog -i tb).
package tb_pkg;

  // Golden reference model, implemented in C (tb/dpi/fdiv_ref.c).
  import "DPI-C" function void fdiv_ref(input  int unsigned a, input  int unsigned b,
                                        output int unsigned res, output int unsigned flags);

  typedef enum bit [2:0] {OP_ZERO, OP_SUB, OP_NORM, OP_INF, OP_QNAN, OP_SNAN} op_class_e;

  function automatic op_class_e classify(bit [31:0] x);
    if (x[30:23] == 8'hFF) begin
      if (x[22:0] == 0) return OP_INF;
      return x[22] ? OP_QNAN : OP_SNAN;
    end
    if (x[30:23] == 8'h00) return (x[22:0] == 0) ? OP_ZERO : OP_SUB;
    return OP_NORM;
  endfunction

  `include "fp_txn.sv"
  `include "coverage.sv"
  `include "generator.sv"
  `include "driver.sv"
  `include "monitor.sv"
  `include "scoreboard.sv"
  `include "environment.sv"
  `include "tests.sv"

endpackage
