// ---------------------------------------------------------------------------------------------
// Transaction: one division a / b, plus the response (result, flags) once known.
//
// Operands are NOT randomized as raw 32-bit words. Each operand is built from separate rand
// fields (sign, exp, frac) chosen to match an operand class (zero, subnormal, normal, inf, qNaN,
// sNaN), then joined in post_randomize(). The class itself is picked first by a tiny
// class_picker that holds only the `dist` (two-step randomization).
// Both choices work around Vivado 2022.2 xsim solver limits: see docs/xsim_capability.md.
// ---------------------------------------------------------------------------------------------

// Picks one operand class using weighted distribution. Holds ONLY the dist constraint.
class class_picker;
  rand op_class_e    c;
  int unsigned       w[6];             // weights, index = op_class_e value

  constraint c_w { c dist { OP_ZERO := w[0], OP_SUB  := w[1], OP_NORM := w[2],
                            OP_INF  := w[3], OP_QNAN := w[4], OP_SNAN := w[5] }; }
endclass


class fp_txn;
  int unsigned     id;

  // ---- stimulus fields ----
  rand op_class_e  cls_a, cls_b;
  rand bit         sign_a, sign_b;
  rand bit [7:0]   exp_a,  exp_b;
  rand bit [22:0]  frac_a, frac_b;

  op_class_e       sel_a, sel_b;       // chosen in step 1 by the pickers (state variables)
  int unsigned     w_a[6] = '{1, 3, 10, 1, 1, 1};   // default class weights for a
  int unsigned     w_b[6] = '{1, 3, 10, 1, 1, 1};   // default class weights for b
  class_picker     pick_a, pick_b;

  bit [31:0]       a, b;               // assembled operands (what the driver sends)

  // ---- response fields (filled by monitor_out or by the reference model) ----
  bit [31:0]       result;
  bit [4:0]        flags;

  // ---- constraints ----
  constraint c_sel { cls_a == sel_a;  cls_b == sel_b; }

  constraint c_fields_a {
    cls_a == OP_ZERO -> (exp_a == 0   && frac_a == 0);
    cls_a == OP_SUB  -> (exp_a == 0   && frac_a != 0);
    cls_a == OP_NORM -> (exp_a inside {[1:254]});
    cls_a == OP_INF  -> (exp_a == 255 && frac_a == 0);
    cls_a == OP_QNAN -> (exp_a == 255 && frac_a inside {[23'h400000:23'h7FFFFF]});
    cls_a == OP_SNAN -> (exp_a == 255 && frac_a inside {[23'h000001:23'h3FFFFF]});
  }
  constraint c_fields_b {
    cls_b == OP_ZERO -> (exp_b == 0   && frac_b == 0);
    cls_b == OP_SUB  -> (exp_b == 0   && frac_b != 0);
    cls_b == OP_NORM -> (exp_b inside {[1:254]});
    cls_b == OP_INF  -> (exp_b == 255 && frac_b == 0);
    cls_b == OP_QNAN -> (exp_b == 255 && frac_b inside {[23'h400000:23'h7FFFFF]});
    cls_b == OP_SNAN -> (exp_b == 255 && frac_b inside {[23'h000001:23'h3FFFFF]});
  }

  // Two-step randomization. Returns 1 on success.
  function int do_randomize();
    if (pick_a == null) pick_a = new();
    if (pick_b == null) pick_b = new();
    pick_a.w = w_a;
    pick_b.w = w_b;
    if (!pick_a.randomize()) return 0;          // step 1: choose classes with dist
    if (!pick_b.randomize()) return 0;
    sel_a = pick_a.c;
    sel_b = pick_b.c;
    choose_knobs();                             // derived classes pick their own modes here
    return this.randomize();                    // step 2: fields under class constraints
  endfunction

  // Hook for derived classes: set non-rand "mode" variables (state variables for the solver)
  // with $urandom BEFORE randomize(). Same xsim reason as the class picker.
  virtual function void choose_knobs();
  endfunction

  function void post_randomize();
    a = {sign_a, exp_a, frac_a};
    b = {sign_b, exp_b, frac_b};
  endfunction

  // For directed stimulus: set the operands directly.
  function void set_ab(bit [31:0] a_in, bit [31:0] b_in);
    a = a_in;  b = b_in;
    {sign_a, exp_a, frac_a} = a_in;
    {sign_b, exp_b, frac_b} = b_in;
    cls_a = classify(a_in);
    cls_b = classify(b_in);
  endfunction

  // Deep copy of the data fields into a NEW object (pickers are not needed by the copy).
  function fp_txn copy();
    fp_txn c = new();
    c.id     = id;
    c.cls_a  = cls_a;   c.cls_b  = cls_b;
    c.sign_a = sign_a;  c.sign_b = sign_b;
    c.exp_a  = exp_a;   c.exp_b  = exp_b;
    c.frac_a = frac_a;  c.frac_b = frac_b;
    c.a      = a;       c.b      = b;
    c.result = result;  c.flags  = flags;
    return c;
  endfunction

  function string sprint();
    return $sformatf("id=%0d a=%h(%s) b=%h(%s) result=%h flags=%05b",
                     id, a, cls_a.name(), b, cls_b.name(), result, flags);
  endfunction
endclass


// Normal operands only, with exponents kept mid-range so the result is always a normal
// number: exercises the main datapath (division + rounding) without boundary effects.
class fp_txn_normal extends fp_txn;
  constraint c_mid { exp_a inside {[64:190]};  exp_b inside {[64:190]}; }
  function new();
    w_a = '{0, 0, 1, 0, 0, 0};
    w_b = '{0, 0, 1, 0, 0, 0};
  endfunction
endclass


// ---------------------------------------------------------------------------------------------
// Corner-region transactions (M6). Each one extends fp_txn: same fields and checks, extra
// constraints that steer the stimulus into one region of the spec.
// ---------------------------------------------------------------------------------------------

// Special operands: zero / inf / NaN-heavy weights so every one of the 36 class pairs is hit.
class fp_txn_special extends fp_txn;
  function new();
    w_a = '{3, 1, 2, 3, 2, 2};
    w_b = '{3, 1, 2, 3, 2, 2};
  endfunction
endclass


// Results near and below the smallest normal number (spec §4.3).
// be_t = target biased result exponent = Ea - Eb + 127 (one less after pre-normalization).
// be_t <= 0 means a subnormal result. With pow2_b, b is a power of two: the quotient is exact
// before denormalization, so the shift creates exact ties (the only place ties exist in division).
// ones_a: a = 1.111...1 (all-ones fraction). With a power-of-two divisor and the right exponent,
// the quotient lands EXACTLY halfway between the largest subnormal and 2^-126; ties-to-even then
// rounds up into the smallest normal number 0x00800000 (the only way to reach that case).
class fp_txn_underflow extends fp_txn;
  rand int be_t;
  bit      pow2_b, ones_a;
  constraint c_uf   { be_t inside {[-26:2]};
                      int'(exp_b) == int'(exp_a) + 127 - be_t; }
  constraint c_pow2 { pow2_b -> frac_b == 0; }
  constraint c_ones { ones_a -> frac_a == 23'h7FFFFF; }
  function new();
    w_a = '{0, 1, 4, 0, 0, 0};                 // mostly normal a, some subnormal a
    w_b = '{0, 0, 1, 0, 0, 0};
  endfunction
  virtual function void choose_knobs();
    pow2_b = $urandom_range(0, 1);
    ones_a = ($urandom_range(0, 3) == 0);
  endfunction
endclass


// Results near the largest finite number / overflow (spec §4.4).
class fp_txn_overflow extends fp_txn;
  rand int be_t;
  constraint c_of { be_t inside {[250:258]};
                    int'(exp_a) == int'(exp_b) + be_t - 127; }
  function new();
    w_a = '{0, 0, 1, 0, 0, 0};
    w_b = '{0, 1, 6, 0, 0, 0};                 // a subnormal divisor also overflows
  endfunction
endclass


// Rounding corners with normal results (spec §4.2):
//   mode 0: b is a power of two           -> exact quotient (G = 0, S = 0)
//   mode 1: b has a short significand     -> repeating quotient bits, many G/S/lsb mixes
//   mode 2: frac_a within +-4 of frac_b   -> quotient very close to 1 (or 2 after pre-normalize)
class fp_txn_rounding extends fp_txn;
  rand int     k;
  rand int     delta;
  int unsigned mode;
  constraint c_mid  { exp_a inside {[64:190]};  exp_b inside {[64:190]}; }
  constraint c_k    { k inside {[0:15]};  delta inside {[-4:4]}; }
  // NOTE: written as "x == y + delta". The equivalent "(x - y) inside {[-4:4]}" made every
  // randomize() fail in xsim 2022.2 (docs/xsim_capability.md).
  constraint c_mode { mode == 0 -> frac_b == 0;
                      mode == 1 -> frac_b == k * 524288;          // only the top 4 bits set
                      mode == 2 -> int'(frac_a) == int'(frac_b) + delta; }
  function new();
    w_a = '{0, 0, 1, 0, 0, 0};
    w_b = '{0, 0, 1, 0, 0, 0};
  endfunction
  virtual function void choose_knobs();
    mode = $urandom_range(0, 2);
  endfunction
endclass
