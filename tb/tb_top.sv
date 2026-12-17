`timescale 1ns/1ps
// Top-level testbench module: clock, DUT, test selection.
// DUT is chosen at compile time with a define:  DUT_LEGACY_ITER | DUT_LEGACY_PIPE | DUT_ITER | DUT_PIPE
// Test is chosen at run time with a plusarg:    +TEST=smoke | random_normal | random_all |
//                                               backpressure | back_to_back
module tb_top;
  import tb_pkg::*;

  logic clk = 0;
  always #5 clk = ~clk;              // 100 MHz

  fp_div_if vif (clk);

`ifdef DUT_LEGACY_ITER
  localparam string DUT_NAME = "legacy_iter";
  legacy_iter_adapter dut (
`elsif DUT_LEGACY_PIPE
  localparam string DUT_NAME = "legacy_pipe";
  legacy_pipe_adapter dut (
`elsif DUT_REF
  localparam string DUT_NAME = "ref_dut";
  ref_dut dut (
`elsif DUT_ITER
  localparam string DUT_NAME = "fp_div_iter";
  fp_div_iter dut (
`elsif DUT_PIPE
  localparam string DUT_NAME = "fp_div_pipe";
  fp_div_pipe dut (
`endif
    .clk       (clk),
    .rst_n     (vif.rst_n),
    .in_valid  (vif.in_valid),
    .in_ready  (vif.in_ready),
    .a         (vif.a),
    .b         (vif.b),
    .out_valid (vif.out_valid),
    .out_ready (vif.out_ready),
    .result    (vif.result),
    .flags     (vif.flags)
  );

  // ---------------- assertions, attached to the DUT with bind ----------------
`ifdef DUT_ITER
  bind fp_div_iter fp_div_sva #(.MODE(1), .LAT(29), .MAX_INFLIGHT(1)) u_sva (.*);
`elsif DUT_PIPE
  bind fp_div_pipe fp_div_sva #(.MODE(2), .LAT(29), .MAX_INFLIGHT(29)) u_sva (.*);
`elsif DUT_REF
  bind ref_dut fp_div_sva #(.MODE(0), .MAX_INFLIGHT(4)) u_sva (.*);
`elsif DUT_LEGACY_ITER
  bind legacy_iter_adapter fp_div_sva #(.MODE(0), .MAX_INFLIGHT(1)) u_sva (.*);
`elsif DUT_LEGACY_PIPE
  bind legacy_pipe_adapter fp_div_sva #(.MODE(0), .MAX_INFLIGHT(27)) u_sva (.*);
`endif

  // ---------------- white-box rounding coverage (v2 designs only) ----------------
  // Sampled when the round stage (fp_round, instance u_rnd) works on a non-special result.
  logic rst_n_ok;
  assign rst_n_ok = (vif.rst_n === 1'b1);
`ifdef DUT_ITER
  `define WB_EN (rst_n_ok && dut.state == dut.S_RND2 && !dut.spec_r)
`elsif DUT_PIPE
  `define WB_EN (rst_n_ok && dut.adv && dut.vR && !dut.spR)
`endif
`ifdef WB_EN
  wb_round_cov u_wb (
    .clk      (clk),
    .en       (`WB_EN),
    .path_sub (dut.u_rnd.sub),
    .g        (dut.u_rnd.g),
    .s        (dut.u_rnd.s),
    .lsb      (dut.u_rnd.m[0]),
    .up       (dut.u_rnd.up),
    .min_norm (dut.u_rnd.sub && dut.u_rnd.fr[23]),
    .ovf      (dut.u_rnd.flags[2])
  );
  `undef WB_EN
`endif

  initial begin
    test_base          t;
    test_smoke         t_smoke;
    test_random_normal t_rn;
    test_random_all    t_ra;
    test_backpressure  t_bp;
    test_back_to_back  t_b2b;
    test_vector_file   t_vec;
    test_special_cases       t_sc;
    test_rounding_corners    t_rc;
    test_underflow_subnormal t_us;
    test_overflow_boundary   t_ob;
    test_reset_mid_operation t_rm;
    string             tname;

    if (!$value$plusargs("TEST=%s", tname)) tname = "smoke";
    case (tname)
      "smoke":         begin t_smoke = new(vif); t = t_smoke; end
      "random_normal": begin t_rn    = new(vif); t = t_rn;    end
      "random_all":    begin t_ra    = new(vif); t = t_ra;    end
      "backpressure":  begin t_bp    = new(vif); t = t_bp;    end
      "back_to_back":  begin t_b2b   = new(vif); t = t_b2b;   end
      "vector_file":   begin t_vec   = new(vif); t = t_vec;   end
      "special_cases":       begin t_sc = new(vif); t = t_sc; end
      "rounding_corners":    begin t_rc = new(vif); t = t_rc; end
      "underflow_subnormal": begin t_us = new(vif); t = t_us; end
      "overflow_boundary":   begin t_ob = new(vif); t = t_ob; end
      "reset_mid_operation": begin t_rm = new(vif); t = t_rm; end
      default: $fatal(1, "Unknown test '%s'", tname);
    endcase
    $display("TB: DUT = %s, TEST = %s", DUT_NAME, tname);
    t.run();
    $finish;
  end

  // Watchdog: a hung DUT or testbench must end the run, never hang the regression.
  // Default 50 ms of simulated time; long tests pass +WATCHDOG_MS=<n>.
  initial begin : watchdog
    longint wd_ms;
    wd_ms = 50;
    if ($value$plusargs("WATCHDOG_MS=%d", wd_ms)) $display("TB: watchdog %0d ms", wd_ms);
    #(wd_ms * 1ms);
    $display("TEST FAILED: watchdog timeout");
    $fatal(1, "watchdog timeout");
  end
endmodule
