// M2: runs the DPI-C golden model over a vector file and writes its answers to a file,
// so scripts can compare them with the independent Python model (scripts/fp_ref.py).
// Input  (+IN=<file>):  one "aaaaaaaa bbbbbbbb" hex pair per line
// Output (+OUT=<file>): "aaaaaaaa bbbbbbbb rrrrrrrr ff" per line
module tb_model_check;
  import "DPI-C" function void fdiv_ref(input  int unsigned a, input  int unsigned b,
                                        output int unsigned res, output int unsigned flags);
  initial begin
    string in_f, out_f;
    int fi, fo, n = 0;
    bit [31:0] a, b;
    int unsigned r, f;
    if (!$value$plusargs("IN=%s", in_f))  in_f  = "vectors.txt";
    if (!$value$plusargs("OUT=%s", out_f)) out_f = "dpi_out.txt";
    fi = $fopen(in_f, "r");
    fo = $fopen(out_f, "w");
    if (fi == 0 || fo == 0) $fatal(1, "cannot open %s or %s", in_f, out_f);
    while ($fscanf(fi, "%h %h\n", a, b) == 2) begin
      fdiv_ref(a, b, r, f);
      $fdisplay(fo, "%h %h %h %h", a, b, r, f[7:0]);
      n++;
    end
    $fclose(fi);
    $fclose(fo);
    $display("M2 DPI processed %0d vectors", n);
    $finish;
  end
endmodule
