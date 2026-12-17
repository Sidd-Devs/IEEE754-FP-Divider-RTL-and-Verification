// Tests. Each test only CONFIGURES the environment (stimulus mix + knobs); the environment
// does the work. test_base::configure() is virtual, so tb_top can hold any test in a
// test_base handle and call run() (polymorphism).
class test_base;
  string      name = "base";
  environment env;

  function new(virtual fp_div_if vif);
    env = new(vif);
  endfunction

  virtual function void configure();
  endfunction

  // Knobs common to every test, from plusargs given by the run script.
  function void apply_plusargs();
    int unsigned num;
    if ($test$plusargs("NO_FLAG_CHECK")) env.scb.check_flags = 0;  // legacy DUTs: no flags
    if ($test$plusargs("HOLD_DATA"))     env.drv.hold_data   = 1;  // keep a,b after transfer
    if ($test$plusargs("SERIAL")) begin                            // isolate numeric bugs
      env.drv.serial    = 1;
      env.drv.bp_pct    = 0;
      env.drv.hold_data = !$test$plusargs("JUNK");  // +JUNK: junk after handshake (bug 7 check)
    end
    if ($value$plusargs("NUM=%d", num)) env.gen.num_txns = num;    // override txn count
  endfunction

  task run();
    configure();
    apply_plusargs();
    $display("TEST: %s starting", name);
    env.run();
    if (env.report()) $display("TEST PASSED: %s", name);
    else              $display("TEST FAILED: %s", name);
  endtask
endclass


// Hand-picked values: v1 testbench values, spec corner cases, and edge pairs.
class test_smoke extends test_base;
  function new(virtual fp_div_if vif); super.new(vif); name = "smoke"; endfunction
  virtual function void configure();
    env.gen.num_txns = 0;
    env.drv.max_gap  = 2;
    // values from the v1 testbench
    env.gen.add_directed(32'h40C00000, 32'h40000000);   // 6 / 2
    env.gen.add_directed(32'h3F800000, 32'h40400000);   // 1 / 3
    env.gen.add_directed(32'h00000000, 32'h40A00000);   // 0 / 5
    env.gen.add_directed(32'h40A00000, 32'h00000000);   // 5 / 0
    // spec corner cases (same as the golden-model checks in M1/M2)
    env.gen.add_directed(32'h00000000, 32'h00000000);   // 0/0 -> NaN, NV
    env.gen.add_directed(32'h7F800000, 32'h7F800000);   // inf/inf -> NaN, NV
    env.gen.add_directed(32'h7F800001, 32'h3F800000);   // sNaN -> NaN, NV
    env.gen.add_directed(32'h7FC00000, 32'h3F800000);   // qNaN -> NaN
    env.gen.add_directed(32'h7F7FFFFF, 32'h3F000000);   // overflow
    env.gen.add_directed(32'h00800000, 32'h40000000);   // exact subnormal result
    env.gen.add_directed(32'h00800001, 32'h40000000);   // tie to even, subnormal
    env.gen.add_directed(32'h00800003, 32'h40000000);   // tie rounds up, subnormal
    env.gen.add_directed(32'h00000001, 32'h3F000000);   // subnormal input
    env.gen.add_directed(32'h00000001, 32'h40000000);   // min subnormal / 2 -> 0, UF
    env.gen.add_directed(32'h00FFFFFF, 32'h3F800001);   // just above min normal
    env.gen.add_directed(32'hC0490FDB, 32'h402DF854);   // -pi / e
  endfunction
endclass


class test_random_normal extends test_base;
  function new(virtual fp_div_if vif); super.new(vif); name = "random_normal"; endfunction
  virtual function void configure();
    fp_txn_normal t = new();
    env.gen.blueprint = t;              // derived transaction plugged in
    env.gen.num_txns  = 5000;
  endfunction
endclass


class test_random_all extends test_base;
  function new(virtual fp_div_if vif); super.new(vif); name = "random_all"; endfunction
  virtual function void configure();
    env.gen.num_txns = 5000;            // default fp_txn weights: all 6 operand classes
  endfunction
endclass


// Directed vectors from a file (+VEC=<file>, one "aaaaaaaa bbbbbbbb" hex pair per line), e.g. the
// 200k targeted vectors of the golden-model cross-check (sim/m2_model_check).
class test_vector_file extends test_base;
  function new(virtual fp_div_if vif); super.new(vif); name = "vector_file"; endfunction
  virtual function void configure();
    string     fname;
    int        fd;
    bit [31:0] a, b;
    if (!$value$plusargs("VEC=%s", fname)) $fatal(1, "vector_file test needs +VEC=<file>");
    fd = $fopen(fname, "r");
    if (fd == 0) $fatal(1, "cannot open %s", fname);
    while ($fscanf(fd, "%h %h\n", a, b) == 2) env.gen.add_directed(a, b);
    $fclose(fd);
    env.gen.num_txns = 0;
    env.drv.max_gap  = 1;
  endfunction
endclass


// ---------------- corner-region tests (M6) ----------------
class test_special_cases extends test_base;
  function new(virtual fp_div_if vif); super.new(vif); name = "special_cases"; endfunction
  virtual function void configure();
    fp_txn_special t = new();
    env.gen.blueprint = t;
    env.gen.num_txns  = 3000;
  endfunction
endclass

class test_rounding_corners extends test_base;
  function new(virtual fp_div_if vif); super.new(vif); name = "rounding_corners"; endfunction
  virtual function void configure();
    fp_txn_rounding t = new();
    env.gen.blueprint = t;
    env.gen.num_txns  = 3000;
  endfunction
endclass

class test_underflow_subnormal extends test_base;
  function new(virtual fp_div_if vif); super.new(vif); name = "underflow_subnormal"; endfunction
  virtual function void configure();
    fp_txn_underflow t = new();
    env.gen.blueprint = t;
    env.gen.num_txns  = 3000;
  endfunction
endclass

class test_overflow_boundary extends test_base;
  function new(virtual fp_div_if vif); super.new(vif); name = "overflow_boundary"; endfunction
  virtual function void configure();
    fp_txn_overflow t = new();
    env.gen.blueprint = t;
    env.gen.num_txns  = 3000;
  endfunction
endclass

class test_reset_mid_operation extends test_base;
  function new(virtual fp_div_if vif); super.new(vif); name = "reset_mid_operation"; endfunction
  virtual function void configure();
    env.gen.num_txns      = 2000;
    env.drv.bp_pct        = 20;
    env.drv.max_gap       = 60;       // gaps longer than the latency: the DUT is sometimes empty,
                                      // so resets hit both "busy" and "idle" (pipe needs this)
    env.reset_gap_max     = 400;      // a reset every 50..400 cycles
  endfunction
endclass


class test_backpressure extends test_base;
  function new(virtual fp_div_if vif); super.new(vif); name = "backpressure"; endfunction
  virtual function void configure();
    env.gen.num_txns = 2000;
    env.drv.bp_pct   = 50;              // out_ready low half the time
  endfunction
endclass


class test_back_to_back extends test_base;
  function new(virtual fp_div_if vif); super.new(vif); name = "back_to_back"; endfunction
  virtual function void configure();
    env.gen.num_txns = 5000;
    env.drv.max_gap  = 0;               // new input every cycle the DUT allows
  endfunction
endclass
