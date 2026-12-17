// One restoring-division step (combinational): produces one quotient bit.
//   if (r >= d) { q = 1; r = r - d } else { q = 0 }
//   r_out = r << 1                        (ready for the next, less significant bit)
// Invariant (spec §7.2): r_in < 2*d, so after the step r < d < 2^24 and r_out fits in 25 bits.
module fp_div_step (
  input  logic [24:0] r_in,
  input  logic [23:0] d,
  output logic        q,
  output logic [24:0] r_out
);
  logic [24:0] diff;
  assign diff  = r_in - {1'b0, d};
  assign q     = (r_in >= {1'b0, d});
  assign r_out = q ? {diff[23:0], 1'b0} : {r_in[23:0], 1'b0};
endmodule
