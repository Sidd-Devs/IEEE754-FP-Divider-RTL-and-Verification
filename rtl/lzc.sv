// Leading-zero counter (combinational).
// cnt = number of zero bits above the highest 1 in x; cnt = W when x == 0.
module lzc #(
  parameter int W  = 23,
  parameter int CW = 5                  // width of cnt, must hold W
) (
  input  logic [W-1:0]  x,
  output logic [CW-1:0] cnt
);
  always_comb begin
    cnt = CW'(W);
    for (int i = 0; i < W; i++)         // scan upwards: the highest set bit wins
      if (x[i]) cnt = CW'(W - 1 - i);
  end
endmodule
