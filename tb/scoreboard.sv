// Scoreboard.
//  * For every ACCEPTED input: ask the golden model (DPI-C fdiv_ref) for the right answer and
//    append it to the expected queue. Results come out in order, so a FIFO queue is enough.
//  * For every ACCEPTED output: pop the oldest expected entry and compare result (+ flags).
//  * Comparison is strictly in order. Lost transactions (accepted but never answered) show up
//    as "missing at end" = accepted inputs - accepted outputs. No guessing/resync: a DUT that
//    loses one transaction mis-aligns every later result, so mismatch CATEGORIES are only
//    meaningful when nothing was lost (e.g. legacy RTL in +SERIAL mode).
//  * Every mismatch is put into a category so the final report says WHAT kind of bug it is.

typedef enum int {
  MM_FLAGS_ONLY,      // result correct, flags wrong
  MM_NAN,             // expected NaN
  MM_SPECIAL_OP,      // an operand is zero / inf / NaN
  MM_SUBNORMAL_IN,    // an operand is subnormal (and none is special)
  MM_UNDERFLOW_OUT,   // normal operands, expected result subnormal or zero
  MM_OVERFLOW,        // normal operands, expected result infinity
  MM_ROUND_1ULP,      // normal operands and result, off by exactly 1 ulp (rounding)
  MM_PRECISION_2ULP,  // normal operands and result, off by 2 ulp (a quotient bit lost)
  MM_OTHER            // anything else
} mm_cat_e;
localparam int MM_NUM = 9;

class scoreboard;
  mailbox #(fp_txn) in_mbx, out_mbx;
  fp_txn            exp_q[$];

  bit          check_flags = 1;      // legacy DUTs have no flags: the test turns this off
  int unsigned max_print   = 10;     // print details of the first N problems only

  int unsigned n_in, n_out, n_match, n_mismatch, n_unexpected, n_flushed;
  fp_coverage  cov;                  // functional coverage, sampled for every compared result
  int unsigned cat_cnt[MM_NUM];
  int unsigned exp_cls_hist[6];      // class of expected results (stimulus quality check)

  function new(mailbox #(fp_txn) in_mbx, mailbox #(fp_txn) out_mbx);
    this.in_mbx  = in_mbx;
    this.out_mbx = out_mbx;
    cov          = new();
  endfunction

  // Reset discards everything in flight (spec §6.3): forget what we were expecting.
  function void flush();
    n_flushed += exp_q.size();
    exp_q.delete();
  endfunction

  task run();
    fork
      process_inputs();
      process_outputs();
    join
  endtask

  local task process_inputs();
    fp_txn       t;
    int unsigned r, f;
    forever begin
      in_mbx.get(t);
      fdiv_ref(t.a, t.b, r, f);
      t.result = r;
      t.flags  = f[4:0];
      exp_q.push_back(t);
      exp_cls_hist[classify(t.result)]++;
      n_in++;
    end
  endtask

  local task process_outputs();
    fp_txn   act, e;
    mm_cat_e cat;
    forever begin
      out_mbx.get(act);
      n_out++;
      if (exp_q.size() == 0) begin
        n_unexpected++;
        if (n_unexpected <= max_print)
          $error("SCB: UNEXPECTED output (no input pending): result=%h flags=%05b", act.result, act.flags);
        continue;
      end
      e = exp_q.pop_front();
      cov.sample(e, act);
      if (is_match(e, act)) n_match++;
      else begin
        n_mismatch++;
        cat = categorize(e, act);
        cat_cnt[cat]++;
        if (n_mismatch <= max_print)
          $error("SCB: MISMATCH [%s] %s | got result=%h flags=%05b",
                 cat.name(), e.sprint(), act.result, act.flags);
      end
    end
  endtask

  function bit is_match(fp_txn e, fp_txn act);
    bit [31:0] er, ar;
    bit [4:0]  ef, af;
    er = e.result;  ar = act.result;     // copy to locals before comparing (xsim, M1 note 4)
    ef = e.flags;   af = act.flags;
    return (er == ar) && (!check_flags || ef == af);
  endfunction

  function mm_cat_e categorize(fp_txn e, fp_txn act);
    op_class_e ca, cb, cr;
    bit [31:0] er, ar, diff;
    ca = e.cls_a;  cb = e.cls_b;
    er = e.result; ar = act.result;
    cr = classify(er);
    if (er == ar)                                             return MM_FLAGS_ONLY;
    if (cr == OP_QNAN)                                        return MM_NAN;
    if (ca inside {OP_ZERO, OP_INF, OP_QNAN, OP_SNAN} ||
        cb inside {OP_ZERO, OP_INF, OP_QNAN, OP_SNAN})       return MM_SPECIAL_OP;
    if (ca == OP_SUB || cb == OP_SUB)                         return MM_SUBNORMAL_IN;
    if (cr == OP_SUB || cr == OP_ZERO)                        return MM_UNDERFLOW_OUT;
    if (cr == OP_INF)                                         return MM_OVERFLOW;
    diff = (er > ar) ? er - ar : ar - er;      // same sign: adjacent codes = adjacent values
    if (er[31] == ar[31] && diff == 1)                        return MM_ROUND_1ULP;
    if (er[31] == ar[31] && diff == 2)                        return MM_PRECISION_2ULP;
    return MM_OTHER;
  endfunction

  // Returns 1 if everything matched and nothing was lost.
  function bit report();
    mm_cat_e c;
    int unsigned missing = exp_q.size();
    $display("SCB: inputs accepted %0d, outputs accepted %0d", n_in, n_out);
    $display("SCB: match %0d, mismatch %0d, unexpected %0d, missing at end %0d, flushed by reset %0d",
             n_match, n_mismatch, n_unexpected, missing, n_flushed);
    $display("SCB: flags checked: %s", check_flags ? "yes" : "NO (DUT has no flags)");
    $display("SCB: expected result classes: ZERO %0d SUB %0d NORM %0d INF %0d NAN %0d",
             exp_cls_hist[0], exp_cls_hist[1], exp_cls_hist[2], exp_cls_hist[3],
             exp_cls_hist[4] + exp_cls_hist[5]);
    if (n_mismatch) begin
      $display("SCB: mismatches by category:");
      c = c.first();
      repeat (MM_NUM) begin
        if (cat_cnt[c]) $display("SCB:   %-18s %0d", c.name(), cat_cnt[c]);
        c = c.next();
      end
    end
    return (n_mismatch == 0 && n_unexpected == 0 && missing == 0 && n_out > 0);
  endfunction
endclass
