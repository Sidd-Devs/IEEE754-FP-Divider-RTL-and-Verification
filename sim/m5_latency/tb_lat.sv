`timescale 1ns/1ps
// M5: measure latency and back-to-back throughput of fp_div_iter or (with -d DUT_PIPE) fp_div_pipe.
// Latency = edges from the input-transfer edge to the first edge where out_valid is sampled 1.
module tb_lat;
  logic clk = 0, rst_n = 0, in_valid = 0, out_ready = 1, in_ready, out_valid;
  logic [31:0] a = 32'h3F800000, b = 32'h40400000, result;   // 1/3
  logic [4:0]  flags;
  always #5 clk = ~clk;

`ifdef DUT_PIPE
  fp_div_pipe dut (.*);
`elsif DUT_LEGACY_ITER
  legacy_iter_adapter dut (.*);        // v1 through its adapter (out_ready ignored)
`elsif DUT_LEGACY_PIPE
  legacy_pipe_adapter dut (.*);
`else
  fp_div_iter dut (.*);
`endif

  int cyc = 0, t_in[$], n_out = 0, first_out = -1, last_out = -1;
  always @(posedge clk) begin
    cyc++;
    if (rst_n && in_valid && in_ready) t_in.push_back(cyc);
    if (rst_n && out_valid && out_ready) begin
      $display("output %0d at edge %0d: latency %0d, result %h flags %05b",
               n_out, cyc, cyc - t_in[n_out], result, flags);
      if (first_out < 0) first_out = cyc;
      last_out = cyc;
      n_out++;
    end
  end

  initial begin
    repeat (3) @(posedge clk);
    rst_n <= 1;
    @(posedge clk);
    #1 in_valid = 1;                       // keep valid high: back-to-back inputs
    wait (n_out == 4);
    // Latency from the FIRST transfer (later transfers may be dropped by v1 iterative);
    // throughput from the spacing of outputs.
    $display("LATENCY %0d cycles; THROUGHPUT 1 result / %0d cycles",
             first_out - t_in[0], (last_out - first_out) / 3);
    $finish;
  end
endmodule
