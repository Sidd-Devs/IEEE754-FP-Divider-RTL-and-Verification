// Generator: makes transactions and puts them in the gen2drv mailbox.
// First sends any directed pairs, then num_txns random ones made from `blueprint`.
// A test changes the mix by plugging in a derived transaction as the blueprint (polymorphism).
class generator;
  mailbox #(fp_txn) gen2drv;
  fp_txn            blueprint;
  int unsigned      num_txns = 100;
  bit [31:0]        directed_a[$], directed_b[$];
  event             done;              // triggered after the last transaction is handed over

  int unsigned      n_sent, n_rand_fail;
  int unsigned      hist_a[6], hist_b[6];   // how many of each operand class were generated

  function new(mailbox #(fp_txn) gen2drv);
    this.gen2drv = gen2drv;
    blueprint = new();
  endfunction

  function void add_directed(bit [31:0] a, bit [31:0] b);
    directed_a.push_back(a);
    directed_b.push_back(b);
  endfunction

  task run();
    fp_txn t;
    foreach (directed_a[i]) begin
      t = new();
      t.set_ab(directed_a[i], directed_b[i]);
      send(t);
    end
    repeat (num_txns) begin
      if (!blueprint.do_randomize()) begin
        n_rand_fail++;
        $error("GEN: randomize() failed");
        continue;
      end
      send(blueprint.copy());          // copy: the mailbox gets its own object
    end
    -> done;
  endtask

  local task send(fp_txn t);
    t.id = n_sent;
    hist_a[t.cls_a]++;
    hist_b[t.cls_b]++;
    gen2drv.put(t);
    n_sent++;
  endtask

  function void report();
    $display("GEN: sent %0d transactions (%0d directed), randomize failures %0d",
             n_sent, directed_a.size(), n_rand_fail);
    $display("GEN: class mix a: ZERO %0d SUB %0d NORM %0d INF %0d QNAN %0d SNAN %0d",
             hist_a[0], hist_a[1], hist_a[2], hist_a[3], hist_a[4], hist_a[5]);
    $display("GEN: class mix b: ZERO %0d SUB %0d NORM %0d INF %0d QNAN %0d SNAN %0d",
             hist_b[0], hist_b[1], hist_b[2], hist_b[3], hist_b[4], hist_b[5]);
  endfunction
endclass
