// Environment: builds all components, connects them with mailboxes, runs them in parallel,
// and decides when the test is over.
//
//   generator --gen2drv--> driver ==pins==> DUT ==pins==> monitor_out --mo2scb--> scoreboard
//                                    \=> monitor_in --mi2scb-------------------->/
//                                    \=> hs_monitor (handshake coverage)
class environment;
  virtual fp_div_if vif;

  mailbox #(fp_txn) gen2drv, mi2scb, mo2scb;
  generator         gen;
  driver            drv;
  monitor_in        mon_in;
  monitor_out       mon_out;
  scoreboard        scb;
  hs_monitor        hs;

  int unsigned drain_timeout = 500;  // cycles with no new output before we stop waiting
  int unsigned reset_gap_max = 0;    // > 0: random resets every 50..reset_gap_max cycles

  function new(virtual fp_div_if vif);
    this.vif = vif;
    gen2drv  = new(4);               // bounded: the generator stays at most 4 ahead of the driver
    mi2scb   = new();
    mo2scb   = new();
    gen      = new(gen2drv);
    drv      = new(vif, gen2drv);
    mon_in   = new(vif, mi2scb);
    mon_out  = new(vif, mo2scb);
    scb      = new(mi2scb, mo2scb);
    hs       = new(vif);
  endfunction

  task run();
    int unsigned idle, last_out;
    drv.reset();
    fork
      gen.run();
      drv.run();
      mon_in.run();
      mon_out.run();
      scb.run();
      hs.run();
    join_none
    if (reset_gap_max > 0)
      fork random_resets(); join_none

    // `@` (not `wait`) is safe here: we start waiting before the generator can finish,
    // because the forked processes only start once this process blocks.
    @(gen.done);
    wait (drv.n_sent == gen.n_sent);
    reset_gap_max = 0;               // stop the reset process before draining

    // Drain: wait until every accepted input has produced an output, or until no output
    // has appeared for drain_timeout cycles (a DUT that loses transactions never catches up).
    idle = 0;
    last_out = scb.n_out;
    while (scb.exp_q.size() > 0 && idle < drain_timeout) begin
      @(posedge vif.clk);
      if (scb.n_out != last_out) begin last_out = scb.n_out; idle = 0; end
      else idle++;
    end
    repeat (20) @(posedge vif.clk);  // catch any extra, unexpected outputs
  endtask

  // Reset while traffic is running (spec §6.3). Only rst_n is driven: the driver keeps
  // holding its current input, which is accepted normally after reset.
  local task random_resets();
    while (reset_gap_max > 0) begin
      repeat ($urandom_range(50, reset_gap_max)) @(vif.drv_cb);
      if (reset_gap_max == 0) break;
      vif.drv_cb.rst_n <= 1'b0;
      @(vif.drv_cb);                 // reset is now visible to the DUT
      hs.sample_reset(scb.exp_q.size() > 0);
      scb.flush();                   // everything accepted before reset is discarded
      repeat ($urandom_range(0, 2)) @(vif.drv_cb);
      vif.drv_cb.rst_n <= 1'b1;
      @(vif.drv_cb);
    end
  endtask

  function bit report();
    bit pass;
    gen.report();
    pass = scb.report() && (gen.n_rand_fail == 0);
    scb.cov.report();
    hs.report();
    return pass;
  endfunction
endclass
