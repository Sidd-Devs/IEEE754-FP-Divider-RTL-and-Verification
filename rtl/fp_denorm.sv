// Rounding, part 1 of 2 (combinational): exponent bias and denormalization. Spec §4.
// Input: value = sig / 2^23 * 2^e (sig[23] = 1) with guard g and sticky s below sig[0].
// Output: the significand to round (m), with its own guard/sticky, and the biased exponent.
//   Normal result    (be >= 1): m = sig, guard/sticky unchanged.
//   Subnormal result (be <= 0): {sig, g} is shifted right by (1 - be); the bits that fall off are
//                               ORed into sticky. m < 2^23 then.
// Split from the final rounding (fp_round) so that each fits in one clock cycle (M10 retiming).
module fp_denorm (
  input  logic signed [9:0]  e,         // unbiased exponent of sig
  input  logic        [23:0] sig,       // 1.xxx significand
  input  logic               g,
  input  logic               s,
  output logic signed [10:0] be,        // biased exponent, -150 .. +403
  output logic               sub,       // 1 = subnormal result path
  output logic        [23:0] m,         // significand to round
  output logic               g_o,
  output logic               s_o
);
  logic [10:0] shift_full;
  logic [4:0]  sh;                      // shift amount, capped at 26 (everything shifted out)
  logic [24:0] wide, shifted, mask;

  assign be  = 11'(e) + 11'sd127;
  assign sub = (be < 11'sd1);

  always_comb begin
    shift_full = 11'(11'sd1 - be);                  // >= 1 on the subnormal path
    sh         = (shift_full > 11'd26) ? 5'd26 : shift_full[4:0];
    wide       = {sig, g};
    shifted    = wide >> sh;
    mask       = (25'd1 << sh) - 25'd1;             // bits of `wide` that fall below the new guard
    if (sub) begin
      m   = {1'b0, shifted[23:1]};
      g_o = shifted[0];
      s_o = s || ((wide & mask) != 25'd0);
    end else begin
      m   = sig;
      g_o = g;
      s_o = s;
    end
  end
endmodule
