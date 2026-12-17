// ---------------------------------------------------------------------------------------------
// Functional coverage (docs/vplan.md §4).
//   fp_coverage : what was divided and what came out   (sampled by the scoreboard per result)
//   hs_monitor  : how the handshakes behaved           (watches the pins every cycle)
// White-box rounding coverage (CG-ROUND) lives in tb/wb_cov.sv because it looks inside the DUT.
// ---------------------------------------------------------------------------------------------

class fp_coverage;
  op_class_e ca, cb, cr;
  bit        sa, sb;
  bit [4:0]  fl;
  int        ediff;
  bit        both_norm;

  // CG-OPS: every pair of operand classes (6 x 6 = 36)
  covergroup cg_ops;
    cp_a : coverpoint ca;
    cp_b : coverpoint cb;
    x_ab : cross cp_a, cp_b;
  endgroup

  // CG-SIGN: sign combinations
  covergroup cg_sign;
    cp_sa : coverpoint sa;
    cp_sb : coverpoint sb;
    x_s   : cross cp_sa, cp_sb;
  endgroup

  // CG-RES: class of the result the DUT produced
  covergroup cg_res;
    cp_r : coverpoint cr {
      bins zero = {OP_ZERO};
      bins sub  = {OP_SUB};
      bins norm = {OP_NORM};
      bins inf  = {OP_INF};
      bins nan  = {OP_QNAN};
      illegal_bins snan_out = {OP_SNAN};     // the DUT must never output a signaling NaN
    }
  endgroup

  // CG-FLAGS: each flag, and the legal combinations. Any other combination is illegal (spec §5).
  covergroup cg_flags;
    cp_nv : coverpoint fl[4];
    cp_dz : coverpoint fl[3];
    cp_of : coverpoint fl[2];
    cp_uf : coverpoint fl[1];
    cp_nx : coverpoint fl[0];
    cp_combo : coverpoint fl {
      bins none  = {5'b00000};
      bins nx    = {5'b00001};
      bins uf_nx = {5'b00011};
      bins of_nx = {5'b00101};
      bins dz    = {5'b01000};
      bins nv    = {5'b10000};
      illegal_bins bad = {2, 4, 6, 7, [9:15], [17:31]};
    }
  endgroup

  // CG-EXPD: exponent difference Ea - Eb (both operands normal)
  covergroup cg_expd;
    cp_d : coverpoint ediff iff (both_norm) {
      bins below_m150   = {[-300:-151]};
      bins m150_to_m127 = {[-150:-127]};
      bins m126_to_m100 = {[-126:-100]};
      bins middle       = {[-99:99]};
      bins p100_to_p126 = {[100:126]};
      bins p127_to_p128 = {[127:128]};
      bins above_p128   = {[129:300]};
    }
  endgroup

  function new();
    cg_ops   = new();
    cg_sign  = new();
    cg_res   = new();
    cg_flags = new();
    cg_expd  = new();
  endfunction

  // e = transaction with operands (and expected answer), act = what the DUT produced
  function void sample(fp_txn e, fp_txn act);
    ca        = e.cls_a;
    cb        = e.cls_b;
    sa        = e.sign_a;
    sb        = e.sign_b;
    cr        = classify(act.result);
    fl        = act.flags;
    both_norm = (ca == OP_NORM) && (cb == OP_NORM);
    ediff     = int'(e.exp_a) - int'(e.exp_b);
    cg_ops.sample();
    cg_sign.sample();
    cg_res.sample();
    cg_flags.sample();
    cg_expd.sample();
  endfunction

  function void report();
    $display("COV: ops %6.2f%%  sign %6.2f%%  result %6.2f%%  flags %6.2f%%  expdiff %6.2f%%",
             cg_ops.get_coverage(), cg_sign.get_coverage(), cg_res.get_coverage(),
             cg_flags.get_coverage(), cg_expd.get_coverage());
  endfunction
endclass


// CG-HS: handshake behaviour. Watches the pins (passive).
//   in_idle : cycles the DUT was ready but the TB had no input, before an input transfer
//             (0 = the input was there as soon as the DUT was ready = back-to-back)
//   stall   : cycles an output waited (out_valid && !out_ready) before its transfer
//   reset   : was a reset applied while transactions were in flight (sampled by the env)
class hs_monitor;
  virtual fp_div_if.MON vif;
  int unsigned idle_v, stall_v;
  bit          busy_v;

  covergroup cg_in_idle;
    cp : coverpoint idle_v { bins zero = {0}; bins one = {1}; bins few = {[2:5]}; bins many = {[6:$]}; }
  endgroup
  covergroup cg_stall;
    cp : coverpoint stall_v { bins zero = {0}; bins one = {1}; bins few = {[2:5]}; bins many = {[6:$]}; }
  endgroup
  covergroup cg_reset;
    cp : coverpoint busy_v { bins idle = {0}; bins busy = {1}; }
  endgroup

  function new(virtual fp_div_if.MON vif);
    this.vif   = vif;
    cg_in_idle = new();
    cg_stall   = new();
    cg_reset   = new();
  endfunction

  task run();
    int unsigned idle = 0, stall = 0;
    forever begin
      @(vif.mon_cb);
      if (!vif.mon_cb.rst_n) begin idle = 0; stall = 0; continue; end
      // input side
      if (vif.mon_cb.in_ready) begin
        if (vif.mon_cb.in_valid) begin idle_v = idle; cg_in_idle.sample(); idle = 0; end
        else idle++;
      end
      // output side
      if (vif.mon_cb.out_valid) begin
        if (vif.mon_cb.out_ready) begin stall_v = stall; cg_stall.sample(); stall = 0; end
        else stall++;
      end
    end
  endtask

  function void sample_reset(bit busy);
    busy_v = busy;
    cg_reset.sample();
  endfunction

  function void report();
    $display("COV: handshake  in_idle %6.2f%%  stall %6.2f%%  reset %6.2f%%",
             cg_in_idle.get_coverage(), cg_stall.get_coverage(), cg_reset.get_coverage());
  endfunction
endclass
