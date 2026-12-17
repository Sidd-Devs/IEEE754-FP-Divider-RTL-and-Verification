// Driver: turns transactions into pin activity on the input side, and drives out_ready
// (output backpressure) on the output side. Both obey the valid/ready protocol.
class driver;
  virtual fp_div_if.DRV vif;
  mailbox #(fp_txn)     gen2drv;

  // ---- knobs (set by the test) ----
  int unsigned max_gap   = 3;    // idle cycles between inputs: random 0..max_gap (0 = back-to-back)
  int unsigned bp_pct    = 0;    // % of cycles where out_ready is low (0 = never stall)
  bit          hold_data = 0;    // 1: keep a,b after the transfer; 0: drive random junk
                                 //    (junk exposes a DUT that reads inputs AFTER the handshake)
  bit          serial    = 0;    // 1: one transaction at a time - hold a,b and wait for the
                                 //    output before sending the next input. Used on legacy RTL
                                 //    to separate numeric bugs from protocol bugs.
  int unsigned n_sent;

  function new(virtual fp_div_if.DRV vif, mailbox #(fp_txn) gen2drv);
    this.vif     = vif;
    this.gen2drv = gen2drv;
  endfunction

  task reset(int unsigned cycles = 5);
    vif.drv_cb.rst_n     <= 1'b0;
    vif.drv_cb.in_valid  <= 1'b0;
    vif.drv_cb.out_ready <= 1'b0;
    vif.drv_cb.a         <= '0;
    vif.drv_cb.b         <= '0;
    repeat (cycles) @(vif.drv_cb);
    vif.drv_cb.rst_n     <= 1'b1;
    @(vif.drv_cb);
  endtask

  task run();
    fork
      drive_inputs();
      drive_out_ready();
    join
  endtask

  local task drive_inputs();
    fp_txn t;
    forever begin
      gen2drv.get(t);
      repeat ($urandom_range(0, max_gap)) @(vif.drv_cb);
      vif.drv_cb.in_valid <= 1'b1;
      vif.drv_cb.a        <= t.a;
      vif.drv_cb.b        <= t.b;
      @(vif.drv_cb);
      // hold valid + data until accepted (no transfer can happen on an edge in reset)
      while (!(vif.drv_cb.in_ready && vif.drv_cb.rst_n)) @(vif.drv_cb);
      n_sent++;
      vif.drv_cb.in_valid <= 1'b0;
      if (!hold_data) begin
        vif.drv_cb.a <= $urandom;
        vif.drv_cb.b <= $urandom;
      end
      if (serial) wait_for_output();
    end
  endtask

  // Serial mode: wait (max 300 cycles) until out_valid is seen, then one idle cycle.
  // (Serial mode is used without backpressure, so out_valid means the output was taken.)
  local task wait_for_output();
    int unsigned n = 0;
    do begin
      @(vif.drv_cb);
      n++;
    end while (!vif.drv_cb.out_valid && n < 300);
    @(vif.drv_cb);
  endtask

  local task drive_out_ready();
    forever begin
      vif.drv_cb.out_ready <= ($urandom_range(1, 100) > bp_pct);
      @(vif.drv_cb);
    end
  endtask
endclass
