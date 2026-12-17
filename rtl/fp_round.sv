// Rounding, part 2 of 2 (combinational): round to nearest even, pack, flags. Spec §4, §5.
// One rounding rule for both paths: round up when G && (S || lsb).
//   Normal path: a carry out of the significand (1.11..1 + 1) bumps the exponent; an exponent
//                >= 255 after rounding overflows to infinity (OF + NX).
//   Subnormal path: if rounding carries into bit 23, the packed word is naturally 0x00800000
//                   (the smallest normal number). UF = tiny && inexact, tiny = subnormal path:
//                   "tininess before rounding", equal to "after rounding" for division
//                   (docs/golden_model.md).
module fp_round (
  input  logic               sign,
  input  logic signed [10:0] be,
  input  logic               sub,
  input  logic        [23:0] m,
  input  logic               g,
  input  logic               s,
  output logic        [31:0] result,
  output logic        [4:0]  flags      // {NV, DZ, OF, UF, NX} (NV, DZ always 0 here)
);
  logic               up, nx;
  logic        [24:0] sum;
  logic        [23:0] fr;
  logic signed [10:0] be_n;

  assign up   = g && (s || m[0]);
  assign nx   = g || s;
  assign sum  = {1'b0, m} + 25'(up);
  assign fr   = sum[23:0];
  assign be_n = sum[24] ? be + 11'sd1 : be;

  always_comb begin
    if (sub) begin
      result = {sign, 7'd0, fr[23], fr[22:0]};
      flags  = {3'b000, nx, nx};
    end else if (be_n >= 11'sd255) begin
      result = {sign, 8'hFF, 23'd0};                 // overflow -> infinity (RNE)
      flags  = 5'b00101;                             // OF + NX
    end else begin
      result = {sign, be_n[7:0], sum[24] ? sum[23:1] : sum[22:0]};
      flags  = {4'b0000, nx};
    end
  end
endmodule
