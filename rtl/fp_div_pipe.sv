// fp_div_pipe: IEEE-754 binary32 divider, fully pipelined (1 result per cycle). Spec docs/spec.md.
//
//   stage A  (accept edge): unpack, classify, special-case decode, exponent difference
//   stage B               : pre-normalize (if ma < mb: double the dividend, exponent - 1)
//   stage D1..D25         : one restoring-division step each
//   stage R1              : denormalize (subnormal results)
//   stage R2              : round + pack, output register
//   Latency L = 29: accept at edge 0, output first sampled valid at edge 29. 1 result per cycle.
//   (Stages B and R1 were added in M10 so every path fits a 100 MHz clock.)
//
// Stall (spec §7.4): when the output is waiting (out_valid && !out_ready) EVERY stage holds its
// value and in_ready = 0. When the output is free, everything moves one stage per cycle.
// Only control bits (valid, out_valid) are reset; datapath registers are not (saves area; their
// contents are ignored while valid = 0).
module fp_div_pipe (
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
  localparam int N = 25;              // division steps = quotient bits

  // ------------------------------------------------------------------ stage A logic (comb)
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

  // Special results are carried down the pipe in compact form (6 bits instead of 37):
  // kind = NaN / inf / zero, its sign, and the two possible flags NV, DZ.
  typedef enum logic [1:0] {K_ZERO, K_INF, K_NAN} kind_t;
  kind_t spec_kind;
  always_comb begin
    if (spec_res[30:23] != 8'hFF)  spec_kind = K_ZERO;
    else if (spec_res[22:0] == 0)  spec_kind = K_INF;
    else                           spec_kind = K_NAN;
  end

  // ------------------------------------------------------------------ stall control
  logic stall, adv, rst_done;
  assign stall    = out_valid && !out_ready;
  assign adv      = !stall;                       // pipeline moves this cycle
  assign in_ready = adv && rst_done;

  always_ff @(posedge clk) begin
    if (!rst_n) rst_done <= 1'b0;
    else        rst_done <= 1'b1;
  end

  // ------------------------------------------------------------------ stage A registers
  logic              vA, sgnA, spA, spsA, spnvA, spdzA;
  kind_t             spkA;
  logic [24:0]       remA;            // {0, ma}
  logic [23:0]       dvsrA;           // mb
  logic signed [9:0] expA;            // ea - eb

  always_ff @(posedge clk) begin
    if (!rst_n)   vA <= 1'b0;
    else if (adv) vA <= in_valid && in_ready;
    if (adv) begin
      remA  <= {1'b0, ma};
      dvsrA <= mb;
      expA  <= ea - eb;
      sgnA  <= sa ^ sb;
      spA   <= spec;
      spkA  <= spec_kind;
      spsA  <= spec_res[31];
      spnvA <= spec_flg[4];
      spdzA <= spec_flg[3];
    end
  end

  // ------------------------------------------------------------------ stage B + division stages
  // index 0 = stage B output, index i = after division step i
  logic              v    [0:N];
  logic [24:0]       rem  [0:N];
  logic [23:0]       dvsr [0:N];
  logic [24:0]       quot [0:N];
  logic signed [9:0] expo [0:N];
  logic              sgn  [0:N];
  logic              sp   [0:N];      // special case
  kind_t             spk  [0:N];
  logic              sps  [0:N];      // special result sign
  logic              spnv [0:N];
  logic              spdz [0:N];

  logic a_lt_b;
  assign a_lt_b = (remA[23:0] < dvsrA);

  always_ff @(posedge clk) begin                  // stage B: pre-normalize
    if (!rst_n)   v[0] <= 1'b0;
    else if (adv) v[0] <= vA;
    if (adv) begin
      rem[0]  <= a_lt_b ? {remA[23:0], 1'b0} : remA;
      expo[0] <= expA - (a_lt_b ? 10'sd1 : 10'sd0);
      dvsr[0] <= dvsrA;
      quot[0] <= '0;
      sgn[0]  <= sgnA;
      sp[0]   <= spA;
      spk[0]  <= spkA;
      sps[0]  <= spsA;
      spnv[0] <= spnvA;
      spdz[0] <= spdzA;
    end
  end

  genvar i;
  generate
    for (i = 0; i < N; i++) begin : g_div        // stages D1..D25: one quotient bit each
      logic        q;
      logic [24:0] r_nx;
      fp_div_step u_step (.r_in(rem[i]), .d(dvsr[i]), .q(q), .r_out(r_nx));

      always_ff @(posedge clk) begin
        if (!rst_n)   v[i+1] <= 1'b0;
        else if (adv) v[i+1] <= v[i];
        if (adv) begin
          rem[i+1]  <= r_nx;
          quot[i+1] <= {quot[i][23:0], q};
          dvsr[i+1] <= dvsr[i];
          expo[i+1] <= expo[i];
          sgn[i+1]  <= sgn[i];
          sp[i+1]   <= sp[i];
          spk[i+1]  <= spk[i];
          sps[i+1]  <= sps[i];
          spnv[i+1] <= spnv[i];
          spdz[i+1] <= spdz[i];
        end
      end
    end
  endgenerate

  // ------------------------------------------------------------------ stage R1: denormalize
  logic signed [10:0] dn_be, beR;
  logic               dn_sub, dn_g, dn_s;
  logic [23:0]        dn_m, mR;
  logic               vR, subR, gR, sR, sgnR, spR, spsR, spnvR, spdzR;
  kind_t              spkR;

  fp_denorm u_dn (.e(expo[N]), .sig(quot[N][24:1]), .g(quot[N][0]), .s(rem[N] != 25'd0),
                  .be(dn_be), .sub(dn_sub), .m(dn_m), .g_o(dn_g), .s_o(dn_s));

  always_ff @(posedge clk) begin
    if (!rst_n)   vR <= 1'b0;
    else if (adv) vR <= v[N];
    if (adv) begin
      beR   <= dn_be;
      subR  <= dn_sub;
      mR    <= dn_m;
      gR    <= dn_g;
      sR    <= dn_s;
      sgnR  <= sgn[N];
      spR   <= sp[N];
      spkR  <= spk[N];
      spsR  <= sps[N];
      spnvR <= spnv[N];
      spdzR <= spdz[N];
    end
  end

  // ------------------------------------------------------------------ stage R2: round, output
  logic [31:0] rnd_res, sp_res;
  logic [4:0]  rnd_flg;

  fp_round u_rnd (.sign(sgnR), .be(beR), .sub(subR), .m(mR), .g(gR), .s(sR),
                  .result(rnd_res), .flags(rnd_flg));

  always_comb begin
    case (spkR)
      K_NAN:   sp_res = 32'h7FC0_0000;
      K_INF:   sp_res = {spsR, 8'hFF, 23'd0};
      default: sp_res = {spsR, 31'd0};
    endcase
  end

  always_ff @(posedge clk) begin
    if (!rst_n)   out_valid <= 1'b0;
    else if (adv) out_valid <= vR;
    if (adv) begin
      result <= spR ? sp_res : rnd_res;
      flags  <= spR ? {spnvR, spdzR, 3'b000} : rnd_flg;
    end
  end
endmodule
