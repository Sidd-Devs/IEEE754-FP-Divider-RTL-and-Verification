// fp_div_iter: IEEE-754 binary32 divider, iterative (area-optimized). Spec docs/spec.md.
//
// FSM:  IDLE --accept--> PRE --> DIV (25 cycles, 1 quotient bit each) --> RND1 --> RND2 --> OUT
//                                                                           --out_ready--> IDLE
//   IDLE (accept): unpack + classify from the input pins; register the significands (in the rem and
//                  dvsr registers, reused), the exponent difference and the special-case result.
//                  Operands are captured at the transfer (spec R3).
//   PRE  : pre-normalize: if ma < mb, double the dividend and subtract 1 from the exponent, so the
//          quotient is in [1, 2).
//   DIV  : one restoring-division step per cycle, 25 quotient bits (1 integer + 23 fraction + guard).
//   RND1 : denormalize (subnormal results), register;   RND2: round + pack, register the output.
//   OUT  : hold result/flags until out_ready (spec R4). in_ready = 1 only in IDLE.
// Latency L = 29 (accept edge -> first edge with out_valid = 1). Throughput 1 result / 30 cycles.
// (PRE and the RND1/RND2 split were added in M10 so every path fits a 100 MHz clock.)
module fp_div_iter (
  input  logic        clk,
  input  logic        rst_n,          // synchronous, active-low
  input  logic        in_valid,
  output logic        in_ready,
  input  logic [31:0] a,
  input  logic [31:0] b,
  output logic        out_valid,
  input  logic        out_ready,
  output logic [31:0] result,
  output logic [4:0]  flags           // {NV, DZ, OF, UF, NX}
);
  // ------------------------------------------------------------------ unpack + special (comb)
  logic              sa, za, suba, ia, na, sna;
  logic              sb, zb, subb, ib, nb, snb;
  logic [23:0]       ma, mb;
  logic signed [9:0] ea, eb;
  logic              spec;
  logic [31:0]       spec_res;
  logic [4:0]        spec_flg;

  fp_unpack u_ua (.x(a), .sign(sa), .is_zero(za), .is_sub(suba), .is_inf(ia), .is_nan(na),
                  .is_snan(sna), .mant(ma), .exp(ea));
  fp_unpack u_ub (.x(b), .sign(sb), .is_zero(zb), .is_sub(subb), .is_inf(ib), .is_nan(nb),
                  .is_snan(snb), .mant(mb), .exp(eb));
  fp_special u_sp (.sign_a(sa), .zero_a(za), .inf_a(ia), .nan_a(na), .snan_a(sna),
                   .sign_b(sb), .zero_b(zb), .inf_b(ib), .nan_b(nb), .snan_b(snb),
                   .is_special(spec), .result(spec_res), .flags(spec_flg));

  // ------------------------------------------------------------------ registers
  typedef enum logic [2:0] {S_IDLE, S_PRE, S_DIV, S_RND1, S_RND2, S_OUT} state_t;
  state_t             state;
  logic               rst_done;       // 0 during reset and in the reset cycle
  logic [4:0]         cnt;            // division step counter 0..24
  logic [24:0]        rem;            // partial remainder (holds {0, ma} in PRE)
  logic [23:0]        dvsr;           // divisor significand mb
  logic [24:0]        quot;           // 25 quotient bits
  logic signed [9:0]  exp_r;          // exponent difference, then quotient exponent
  logic               sign_r, spec_r;
  logic [31:0]        spec_res_r;
  logic [4:0]         spec_flg_r;
  logic signed [10:0] be_r;           // RND1 -> RND2
  logic               sub_r, g_r, s_r;
  logic [23:0]        m_r;

  // ------------------------------------------------------------------ datapath (comb)
  logic               a_lt_b;
  logic               qbit;
  logic [24:0]        rem_nx;
  logic signed [10:0] dn_be;
  logic               dn_sub, dn_g, dn_s;
  logic [23:0]        dn_m;
  logic [31:0]        rnd_res;
  logic [4:0]         rnd_flg;

  assign a_lt_b = (rem[23:0] < dvsr);

  fp_div_step u_step (.r_in(rem), .d(dvsr), .q(qbit), .r_out(rem_nx));

  fp_denorm u_dn (.e(exp_r), .sig(quot[24:1]), .g(quot[0]), .s(rem != 25'd0),
                  .be(dn_be), .sub(dn_sub), .m(dn_m), .g_o(dn_g), .s_o(dn_s));

  fp_round u_rnd (.sign(sign_r), .be(be_r), .sub(sub_r), .m(m_r), .g(g_r), .s(s_r),
                  .result(rnd_res), .flags(rnd_flg));

  assign in_ready = (state == S_IDLE) && rst_done;

  // ------------------------------------------------------------------ FSM
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state      <= S_IDLE;
      rst_done   <= 1'b0;
      out_valid  <= 1'b0;
      result     <= '0;
      flags      <= '0;
      cnt        <= '0;
      rem        <= '0;
      dvsr       <= '0;
      quot       <= '0;
      exp_r      <= '0;
      sign_r     <= 1'b0;
      spec_r     <= 1'b0;
      spec_res_r <= '0;
      spec_flg_r <= '0;
      be_r       <= '0;
      sub_r      <= 1'b0;
      g_r        <= 1'b0;
      s_r        <= 1'b0;
      m_r        <= '0;
    end else begin
      rst_done <= 1'b1;
      case (state)
        S_IDLE: if (in_valid && in_ready) begin      // input transfer: capture everything
          rem        <= {1'b0, ma};
          dvsr       <= mb;
          exp_r      <= ea - eb;
          sign_r     <= sa ^ sb;
          spec_r     <= spec;
          spec_res_r <= spec_res;
          spec_flg_r <= spec_flg;
          state      <= S_PRE;
        end
        S_PRE: begin                                  // pre-normalize: quotient in [1, 2)
          if (a_lt_b) begin
            rem   <= {rem[23:0], 1'b0};
            exp_r <= exp_r - 10'sd1;
          end
          quot  <= '0;
          cnt   <= '0;
          state <= S_DIV;
        end
        S_DIV: begin                                  // one quotient bit per cycle
          rem  <= rem_nx;
          quot <= {quot[23:0], qbit};
          cnt  <= cnt + 5'd1;
          if (cnt == 5'd24) state <= S_RND1;
        end
        S_RND1: begin                                 // denormalize
          be_r  <= dn_be;
          sub_r <= dn_sub;
          m_r   <= dn_m;
          g_r   <= dn_g;
          s_r   <= dn_s;
          state <= S_RND2;
        end
        S_RND2: begin                                 // round + pack
          result    <= spec_r ? spec_res_r : rnd_res;
          flags     <= spec_r ? spec_flg_r : rnd_flg;
          out_valid <= 1'b1;
          state     <= S_OUT;
        end
        S_OUT: if (out_ready) begin                   // output transfer
          out_valid <= 1'b0;
          state     <= S_IDLE;
        end
        default: state <= S_IDLE;
      endcase
    end
  end
endmodule
