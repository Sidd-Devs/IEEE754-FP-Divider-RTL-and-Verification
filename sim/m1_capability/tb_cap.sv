// M1: xsim capability test. Checks that every SV feature the project relies on works in
// Vivado 2022.2 xsim: DPI-C, constrained random, covergroups, clocking blocks, interfaces,
// concurrent SVA with bind. Each section prints "CAP <name> PASS|FAIL".

// ---------------------------------------------------------------- tiny DUT
// 1-deep register stage with valid/ready (stands in for the real divider).
module cap_dut (
  input  logic        clk, rst_n,
  input  logic        in_valid,
  output logic        in_ready,
  input  logic [31:0] in_data,
  output logic        out_valid,
  input  logic        out_ready,
  output logic [31:0] out_data
);
  assign in_ready = !out_valid || out_ready;
  always_ff @(posedge clk) begin
    if (!rst_n)           out_valid <= 1'b0;
    else if (in_ready) begin
      out_valid <= in_valid;
      out_data  <= in_data;
    end
  end
endmodule

// ---------------------------------------------------------------- interface + clocking blocks
interface cap_if (input logic clk);
  logic rst_n, in_valid, in_ready, out_valid, out_ready;
  logic [31:0] in_data, out_data;

  clocking drv_cb @(posedge clk);
    default input #1step output #1;
    output in_valid, in_data, out_ready;
    input  in_ready;
  endclocking

  clocking mon_cb @(posedge clk);
    default input #1step;
    input in_valid, in_ready, in_data, out_valid, out_ready, out_data;
  endclocking

  modport DRV (clocking drv_cb, output rst_n);
  modport MON (clocking mon_cb);
endinterface

// ---------------------------------------------------------------- SVA, attached with bind
module cap_sva (
  input logic clk, rst_n, in_valid, in_ready, out_valid, out_ready,
  input logic [31:0] out_data
);
  // Output must hold while stalled.
  a_hold: assert property (@(posedge clk) disable iff (!rst_n)
                           out_valid && !out_ready |=> out_valid && $stable(out_data))
          else $error("SVA a_hold failed");

  // Deliberately false property, enabled by +SVA_NEG: proves failures are really reported.
  bit neg_en;
  initial neg_en = $test$plusargs("SVA_NEG");
  a_neg: assert property (@(posedge clk) disable iff (!rst_n || !neg_en) !out_valid)
         else $error("SVA a_neg failed (expected with +SVA_NEG)");

  c_stall: cover property (@(posedge clk) disable iff (!rst_n)
                           out_valid && !out_ready ##1 out_valid && out_ready);
endmodule

bind cap_dut cap_sva u_sva (.*);

// ---------------------------------------------------------------- classes
class cap_txn;
  typedef enum {ZERO, NORM, INF} kind_e;
  rand kind_e        kind;
  rand bit [31:0]    data;

  constraint c_kind { kind dist {ZERO := 1, NORM := 8, INF := 1}; }
  constraint c_data { kind == ZERO -> data[30:0] == 0;
                      kind == INF  -> data[30:0] == 31'h7F800000;
                      kind == NORM -> data[30:23] inside {[1:254]}; }
endclass

// Same transaction, but tells the solver to pick `kind` first (honours dist weights).
class cap_txn_sb extends cap_txn;
  constraint c_order { solve kind before data; }
endclass

// Workaround candidate: a tiny class holding ONLY the dist (no other constraints).
class kind_picker;
  rand cap_txn::kind_e kind;
  constraint c_kind { kind dist {cap_txn::ZERO := 1, cap_txn::NORM := 8, cap_txn::INF := 1}; }
endclass

// Two-step randomization (xsim workaround):
//   step 1: kind_picker (dist only) chooses the kind  -> stored in plain member `sel`
//   step 2: main randomize(); constraint c_sel forces kind == sel, implications pick data.
// Tried and rejected in xsim 2022.2: setting kind in pre_randomize(), and kind.rand_mode(0)
// (both made ~8% of randomize() calls fail for ZERO/INF).
// Also: data is built from separate rand fields (sign/exp/frac) in post_randomize(),
// because exact-value part-select constraints (data[30:0] == 0) also failed intermittently.
class cap_txn_2s extends cap_txn;
  kind_picker     kp = new();
  kind_e          sel;                      // not rand: a state variable for the solver
  rand bit        sign;
  rand bit [7:0]  exp;
  rand bit [22:0] frac;
  constraint c_sel    { kind == sel; }
  constraint c_fields { kind == ZERO -> (exp == 0   && frac == 0);
                        kind == INF  -> (exp == 255 && frac == 0);
                        kind == NORM -> exp inside {[1:254]}; }
  function int rand2();
    if (!kp.randomize()) return 0;
    sel   = kp.kind;
    rand2 = this.randomize();
    if (!rand2) $display("  rand2 fail: kind=%s", sel.name());
  endfunction
  function void post_randomize();
    data = {sign, exp, frac};
  endfunction
  function new();
    c_kind.constraint_mode(0);              // base-class dist not used here
    c_data.constraint_mode(0);              // data now comes from the fields
  endfunction
endclass

class cap_cov;
  cap_txn t;
  covergroup cg;
    cp_kind : coverpoint t.kind;
    cp_sign : coverpoint t.data[31];
    x_ks    : cross cp_kind, cp_sign;
  endgroup
  function new(); cg = new(); endfunction
  function void sample(cap_txn tr); t = tr; cg.sample(); endfunction
endclass

// ---------------------------------------------------------------- top
module tb_cap;
  import "DPI-C" function void fdiv_ref(input  int unsigned a, input  int unsigned b,
                                        output int unsigned res, output int unsigned flags);

  logic clk = 0;
  always #5 clk = ~clk;

  cap_if vif (clk);
  cap_dut dut (.clk, .rst_n(vif.rst_n), .in_valid(vif.in_valid), .in_ready(vif.in_ready),
               .in_data(vif.in_data), .out_valid(vif.out_valid), .out_ready(vif.out_ready),
               .out_data(vif.out_data));

  // ---- DPI-C golden-model sanity vectors: a, b, expected result, expected flags {NV,DZ,OF,UF,NX}
  typedef struct { bit [31:0] a, b, r; bit [4:0] f; string what; } vec_t;
  vec_t vecs[$] = '{
    '{32'h40C00000, 32'h40000000, 32'h40400000, 5'b00000, "6/2 = 3, exact"},
    '{32'h3F800000, 32'h40400000, 32'h3EAAAAAB, 5'b00001, "1/3, rounds up, NX"},
    '{32'h3F800000, 32'h00000000, 32'h7F800000, 5'b01000, "1/0 = +inf, DZ"},
    '{32'h00000000, 32'h00000000, 32'h7FC00000, 5'b10000, "0/0 = qNaN, NV"},
    '{32'h7F800000, 32'h7F800000, 32'h7FC00000, 5'b10000, "inf/inf = qNaN, NV"},
    '{32'h7F800001, 32'h3F800000, 32'h7FC00000, 5'b10000, "sNaN/1 = qNaN, NV"},
    '{32'h7FC00000, 32'h3F800000, 32'h7FC00000, 5'b00000, "qNaN/1 = qNaN, no flag"},
    '{32'h7F7FFFFF, 32'h3F000000, 32'h7F800000, 5'b00101, "max/0.5 overflow, OF+NX"},
    '{32'h00800000, 32'h40000000, 32'h00400000, 5'b00000, "minnorm/2 exact subnormal, no UF"},
    '{32'h00800001, 32'h40000000, 32'h00400000, 5'b00011, "tie to even into subnormal, UF+NX"},
    '{32'h00800003, 32'h40000000, 32'h00400002, 5'b00011, "tie rounds up to even, UF+NX"},
    '{32'h00000001, 32'h3F000000, 32'h00000002, 5'b00000, "denorm input (DAZ off) /0.5, exact"},
    '{32'h00000001, 32'h40000000, 32'h00000000, 5'b00011, "min denorm/2 -> 0 (tie to even), UF+NX"},
    '{32'h00FFFFFF, 32'h3F800001, 32'h00FFFFFD, 5'b00001, "just above min normal, NX only"}
  };

  task automatic check_dpi();
    int unsigned r, f; int bad = 0;
    bit [31:0] er; bit [4:0] ef, gf;
    foreach (vecs[i]) begin
      fdiv_ref(vecs[i].a, vecs[i].b, r, f);
      er = vecs[i].r; ef = vecs[i].f; gf = f[4:0];
      if (r != er || gf != ef) begin
        bad++;
        $display("  DPI MISMATCH %-45s a=%h b=%h got r=%h f=%05b exp r=%h f=%05b",
                 vecs[i].what, vecs[i].a, vecs[i].b, r, f[4:0], vecs[i].r, vecs[i].f);
      end else
        $display("  DPI ok       %-45s r=%h f=%05b", vecs[i].what, r, f[4:0]);
    end
    $display("CAP DPI %s (%0d/%0d vectors)", bad ? "FAIL" : "PASS", vecs.size()-bad, vecs.size());
  endtask

  // Randomizes n transactions of the given object (base or derived: polymorphism),
  // checks constraints hold, returns the count of each kind.
  task automatic gen_n(cap_txn t, int n, cap_cov c, ref int cnt[3], ref int bad);
    cap_txn_2s t2;
    int ok;
    cnt = '{0, 0, 0};
    repeat (n) begin
      if ($cast(t2, t)) ok = t2.rand2();   // two-step object
      else              ok = t.randomize();
      if (!ok) begin $display("  randomize() failed"); bad++; end
      cnt[t.kind]++;
      if (t.kind == cap_txn::ZERO && t.data[30:0] != 0) bad++;
      if (t.kind == cap_txn::INF  && t.data[30:0] != 31'h7F800000) bad++;
      if (t.kind == cap_txn::NORM && !(t.data[30:23] inside {[1:254]})) bad++;
      if (c != null) c.sample(t);
    end
  endtask

  task automatic check_random();
    cap_txn    t  = new();
    cap_txn_sb sb = new();
    cap_txn_2s ts = new();
    cap_cov    c  = new();
    int cnt[3]; int bad = 0;
    gen_n(t, 2000, null, cnt, bad);
    $display("  dist, plain          ZERO/NORM/INF = %0d/%0d/%0d (expect ~200/1600/200)", cnt[0], cnt[1], cnt[2]);
    gen_n(sb, 2000, null, cnt, bad);
    $display("  dist, solve-before   ZERO/NORM/INF = %0d/%0d/%0d (expect ~200/1600/200)", cnt[0], cnt[1], cnt[2]);
    gen_n(ts, 2000, c, cnt, bad);
    $display("  dist, two-step       ZERO/NORM/INF = %0d/%0d/%0d (expect ~200/1600/200)", cnt[0], cnt[1], cnt[2]);
    // constraint_mode: turn c_sel off, then force INF with an inline constraint
    ts.c_sel.constraint_mode(0);
    repeat (50)
      if (!ts.randomize() with { kind == cap_txn::INF; } || ts.data[30:0] != 31'h7F800000) bad++;
    ts.c_sel.constraint_mode(1);
    $display("  covergroup coverage = %0.2f%%", c.cg.get_coverage());
    $display("CAP RANDOM %s", bad ? "FAIL" : "PASS");
    $display("CAP COVERGROUP %s", (c.cg.get_coverage() == 100.0) ? "PASS" : "FAIL");
  endtask

  // Drives random valid/ready traffic through the clocking block; SVA watches it.
  task automatic run_traffic();
    int sent = 0, got = 0;
    vif.rst_n = 0;
    vif.drv_cb.in_valid  <= 0;
    vif.drv_cb.out_ready <= 0;
    repeat (3) @(vif.drv_cb);
    vif.rst_n = 1;
    fork
      begin : producer
        repeat (200) begin
          vif.drv_cb.in_valid <= 1;
          vif.drv_cb.in_data  <= $urandom;
          @(vif.drv_cb);
          while (!vif.drv_cb.in_ready) @(vif.drv_cb);
          sent++;
          vif.drv_cb.in_valid <= 0;
          repeat ($urandom_range(0, 2)) @(vif.drv_cb);
        end
      end
      begin : consumer
        forever begin
          vif.drv_cb.out_ready <= ($urandom_range(0, 3) != 0);
          @(vif.mon_cb);
          if (vif.mon_cb.out_valid && vif.mon_cb.out_ready) got++;
        end
      end
    join_any
    repeat (10) begin vif.drv_cb.out_ready <= 1; @(vif.drv_cb); end
    disable fork;
    $display("CAP TRAFFIC sent=%0d accepted_out=%0d (SVA results reported by the simulator)", sent, got);
  endtask

  initial begin
    check_dpi();
    check_random();
    run_traffic();
    $display("CAP DONE");
    $finish;
  end
endmodule
