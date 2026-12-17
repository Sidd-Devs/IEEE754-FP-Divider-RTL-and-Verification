// Special-case unit (combinational). Spec §3, rows 1-7, in priority order.
// is_special = 1 means `result`/`flags` here are final and the division result is ignored.
module fp_special (
  input  logic        sign_a, zero_a, inf_a, nan_a, snan_a,
  input  logic        sign_b, zero_b, inf_b, nan_b, snan_b,
  output logic        is_special,
  output logic [31:0] result,
  output logic [4:0]  flags                    // {NV, DZ, OF, UF, NX}
);
  localparam logic [31:0] QNAN = 32'h7FC0_0000;
  localparam logic [4:0]  NV = 5'b10000, DZ = 5'b01000;

  logic s;
  assign s = sign_a ^ sign_b;

  always_comb begin
    is_special = 1'b1;
    flags      = 5'b0;
    result     = QNAN;
    if (nan_a || nan_b) begin                          // 1: NaN in -> qNaN, NV only for sNaN
      result = QNAN;
      flags  = (snan_a || snan_b) ? NV : 5'b0;
    end else if (inf_a && inf_b) begin                 // 2: inf / inf
      result = QNAN;  flags = NV;
    end else if (zero_a && zero_b) begin               // 3: 0 / 0
      result = QNAN;  flags = NV;
    end else if (inf_a) begin                          // 4: inf / finite
      result = {s, 8'hFF, 23'd0};
    end else if (inf_b) begin                          // 5: finite / inf
      result = {s, 31'd0};
    end else if (zero_a) begin                         // 6: 0 / finite non-zero
      result = {s, 31'd0};
    end else if (zero_b) begin                         // 7: finite non-zero / 0
      result = {s, 8'hFF, 23'd0};  flags = DZ;
    end else begin                                     // 8: normal division
      is_special = 1'b0;
    end
  end
endmodule
