// Unpack and classify one binary32 operand (combinational). Spec §2.
// For finite non-zero operands the significand is normalized to 1.xxx form:
//   value = mant / 2^23 * 2^exp      with mant[23] = 1
// Subnormals are normalized with a leading-zero count, so later logic never sees them.
module fp_unpack (
  input  logic              [31:0] x,
  output logic                     sign,
  output logic                     is_zero,
  output logic                     is_sub,
  output logic                     is_inf,
  output logic                     is_nan,
  output logic                     is_snan,
  output logic              [23:0] mant,   // 1.xxx (23 fraction bits)
  output logic signed       [9:0]  exp     // unbiased exponent, -149 .. +127
);
  logic [7:0]  e;
  logic [22:0] f;
  logic [4:0]  lz;

  assign sign = x[31];
  assign e    = x[30:23];
  assign f    = x[22:0];

  assign is_zero = (e == 8'd0)   && (f == 23'd0);
  assign is_sub  = (e == 8'd0)   && (f != 23'd0);
  assign is_inf  = (e == 8'hFF)  && (f == 23'd0);
  assign is_nan  = (e == 8'hFF)  && (f != 23'd0);
  assign is_snan = is_nan && !f[22];

  lzc #(.W(23), .CW(5)) u_lzc (.x(f), .cnt(lz));

  always_comb begin
    if (is_sub) begin
      // value = f * 2^-149. Shift the leading 1 up to bit 23:
      mant = {1'b0, f} << (lz + 5'd1);
      exp  = -10'sd127 - $signed({5'd0, lz});
    end else begin
      mant = {1'b1, f};                       // normal (don't care for zero/inf/NaN)
      exp  = $signed({2'b00, e}) - 10'sd127;
    end
  end
endmodule
