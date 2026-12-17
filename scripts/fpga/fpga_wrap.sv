// Synthesis/timing harness for the FPGA comparison (M10). NOT a functional design.
// Every DUT port is registered at the wrapper boundary, so every timing path that touches the DUT is
// register-to-register (fair Fmax, including the DUT's input-side logic). Utilization and power are
// reported for the DUT instance `u_dut` only, so these extra registers are not counted.
// Select the DUT with a Verilog define: WRAP_V2_ITER, WRAP_V2_PIPE, WRAP_V1_ITER, WRAP_V1_PIPE, WRAP_IP
module fpga_wrap (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        in_valid,
  input  logic [31:0] a,
  input  logic [31:0] b,
  input  logic        out_ready,
  output logic        in_ready,
  output logic        out_valid,
  output logic [31:0] result,
  output logic [4:0]  flags
);
  logic        rst_q, iv_q, or_q, ir_d, ov_d;
  logic [31:0] a_q, b_q, res_d;
  logic [4:0]  fl_d;

  always_ff @(posedge clk) begin
    rst_q <= rst_n;  iv_q <= in_valid;  or_q <= out_ready;  a_q <= a;  b_q <= b;
    in_ready <= ir_d;  out_valid <= ov_d;  result <= res_d;  flags <= fl_d;
  end

`ifdef WRAP_V2_ITER
  fp_div_iter u_dut (.clk, .rst_n(rst_q), .in_valid(iv_q), .in_ready(ir_d), .a(a_q), .b(b_q),
                     .out_valid(ov_d), .out_ready(or_q), .result(res_d), .flags(fl_d));
`elsif WRAP_V2_PIPE
  fp_div_pipe u_dut (.clk, .rst_n(rst_q), .in_valid(iv_q), .in_ready(ir_d), .a(a_q), .b(b_q),
                     .out_valid(ov_d), .out_ready(or_q), .result(res_d), .flags(fl_d));
`elsif WRAP_V1_ITER
  fp_div_iterative u_dut (.clk, .rst_n(rst_q), .valid_in(iv_q), .a(a_q), .b(b_q),
                          .ready(ir_d), .valid_out(ov_d), .result(res_d));
  assign fl_d = '0;                    // v1 has no flags and no out_ready
`elsif WRAP_V1_PIPE
  fp_div_iterative_pipe u_dut (.clk, .rst_n(rst_q), .valid_in(iv_q), .a(a_q), .b(b_q),
                               .ready(ir_d), .valid_out(ov_d), .result(res_d));
  assign fl_d = '0;
`elsif WRAP_IP
  logic a_rdy, b_rdy;
  floating_point_0 u_dut (
    .aclk                 (clk),
    .s_axis_a_tvalid      (iv_q),  .s_axis_a_tready(a_rdy), .s_axis_a_tdata(a_q),
    .s_axis_b_tvalid      (iv_q),  .s_axis_b_tready(b_rdy), .s_axis_b_tdata(b_q),
    .m_axis_result_tvalid (ov_d),  .m_axis_result_tready(or_q), .m_axis_result_tdata(res_d));
  assign ir_d = a_rdy && b_rdy;
  assign fl_d = '0;                    // IP configured without exception outputs
`endif
endmodule
