`timescale 1ns/1ps
// Ideal, NON-synthesizable DUT used only to test the TESTBENCH itself:
// it computes results with the golden model, has random latency (1..8 cycles), holds up to
// 4 transactions, and obeys valid/ready exactly (backpressure included).
// Every test must PASS on this DUT; otherwise the bug is in the testbench, not the design.
module ref_dut (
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
  import tb_pkg::fdiv_ref;

  logic [31:0] q_res[$];
  logic [4:0]  q_flg[$];
  int          q_due[$];     // cycle number when each entry may come out
  int          cyc;

  // All outputs are updated right after each clock edge (behave like registered outputs).
  always @(posedge clk) begin
    int unsigned r, f;
    int          due;
    bit          take_in, take_out;
    take_in  = in_valid  && in_ready;        // handshakes use the values before this edge
    take_out = out_valid && out_ready;
    if (!rst_n) begin
      q_res.delete(); q_flg.delete(); q_due.delete();
      cyc = 0;
    end else begin
      cyc++;
      if (take_out) begin
        void'(q_res.pop_front()); void'(q_flg.pop_front()); void'(q_due.pop_front());
      end
      if (take_in) begin
        fdiv_ref(a, b, r, f);
        due = cyc + $urandom_range(1, 8);
        if (q_due.size() > 0 && due < q_due[$]) due = q_due[$];   // keep results in order
        q_res.push_back(r); q_flg.push_back(f[4:0]); q_due.push_back(due);
      end
    end
    in_ready  <= rst_n && (q_res.size() < 4);
    out_valid <= rst_n && (q_res.size() > 0) && (cyc >= q_due[0]);
    result    <= (q_res.size() > 0) ? q_res[0] : '0;
    flags     <= (q_flg.size() > 0) ? q_flg[0] : '0;
  end
  initial begin in_ready = 0; out_valid = 0; result = 0; flags = 0; end
endmodule
