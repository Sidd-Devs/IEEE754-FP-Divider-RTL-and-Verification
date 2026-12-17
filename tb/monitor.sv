// Passive monitors: watch the pins, never drive them. Each completed handshake becomes a
// transaction sent to the scoreboard. Only ACCEPTED transfers count (valid && ready).

class monitor_in;
  virtual fp_div_if.MON vif;
  mailbox #(fp_txn)     mon2scb;
  int unsigned          n_seen;

  function new(virtual fp_div_if.MON vif, mailbox #(fp_txn) mon2scb);
    this.vif     = vif;
    this.mon2scb = mon2scb;
  endfunction

  task run();
    fp_txn t;
    forever begin
      @(vif.mon_cb);
      if (vif.mon_cb.rst_n && vif.mon_cb.in_valid && vif.mon_cb.in_ready) begin
        t = new();
        t.id = n_seen++;
        t.set_ab(vif.mon_cb.a, vif.mon_cb.b);
        mon2scb.put(t);
      end
    end
  endtask
endclass


class monitor_out;
  virtual fp_div_if.MON vif;
  mailbox #(fp_txn)     mon2scb;
  int unsigned          n_seen;

  function new(virtual fp_div_if.MON vif, mailbox #(fp_txn) mon2scb);
    this.vif     = vif;
    this.mon2scb = mon2scb;
  endfunction

  task run();
    fp_txn t;
    forever begin
      @(vif.mon_cb);
      if (vif.mon_cb.rst_n && vif.mon_cb.out_valid && vif.mon_cb.out_ready) begin
        t = new();
        t.id     = n_seen++;
        t.result = vif.mon_cb.result;
        t.flags  = vif.mon_cb.flags;
        mon2scb.put(t);
      end
    end
  endtask
endclass
