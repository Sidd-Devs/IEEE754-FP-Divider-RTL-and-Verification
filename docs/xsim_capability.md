# M1 — Vivado 2022.2 xsim capability test

Test: `sim/m1_capability/` (`tb_cap.sv`, `fdiv_ref.c`, `run.py`). Run with `python run.py`
(add `--sva-neg` to enable a deliberately false assertion). Date: 2026-12-17.

## Results (10 seeds, 1–10)

| Feature | Result | Evidence |
|---|---|---|
| DPI-C (`xsc` → `xelab -sv_lib dpi`) | ✅ Works | 14/14 hand-computed vectors match, on all seeds |
| Golden model behaviour | ✅ As spec | RNE; tininess after rounding; no FTZ/DAZ (subnormal in/out exact); NV/DZ/OF/UF/NX correct |
| Constrained random (`rand`, implication, `inside`, `constraint_mode`, inline `with`, `post_randomize`, inheritance) | ✅ Works, with the workaround below | 0 constraint violations, 10 seeds |
| `dist` | ⚠️ **Not reliable** — see limitation 1 | |
| Covergroups + cross, `get_coverage()` | ✅ Works | 100% on all seeds |
| `xcrg` text/html report | ✅ Works | `xcrg -dir <covdb> -report_format text -report_dir <dir>` |
| Interface, clocking blocks, modports, virtual-interface style driving | ✅ Works | 200/200 transfers through the valid/ready DUT |
| Concurrent SVA (`assert property`, `|=>`, `$stable`, `disable iff`) + `bind` | ✅ Works | Real check: 0 failures. Deliberately false check: 268 failures reported |
| `cover property` | ❌ **Not supported** | xelab: *"System Verilog Cover is not supported yet for simulation"* |

## Limitations found and how the project handles them

1. **`dist` is ignored when the same variable appears in implication constraints.**
   Weights 1:8:1 gave about 7/1975/18 instead of about 200/1600/200. Adding `solve kind before data` made
   it worse (0/2000/0).
   **Workaround (used in the real TB):** two-step randomization.
   - A small "picker" class holds only the `dist`.
   - Its result goes into a plain (non-rand) member `sel`.
   - Constraint `kind == sel` then selects the kind in the main `randomize()`.
   - Result: 192/1594/214. ✅
2. **Some constraint styles make `randomize()` fail intermittently** (about 2–8% of calls):
   - setting a rand variable inside `pre_randomize()`
   - using `rand_mode(0)` on the selector
   - exact-value part-select constraints such as `data[30:0] == 0`

   **Workaround:** build each operand from separate `rand` fields (`sign`, `exp`, `frac`), constrain the fields,
   and assemble the 32-bit word in `post_randomize()`. Result: 0 failures over 10 seeds × 2000 calls.
3. **`cover property` is ignored.**
   **Workaround:** count interesting sequences (back-to-back accepts, stall then release) with small RTL-side
   counters or `assert property` hit counters, and sample them into covergroups.
4. **Comparing struct fields read straight out of a queue (`vecs[i].r !== r`) gave wrong results.**
   **Workaround:** copy the fields into local variables before comparing.

Every `randomize()` call in the real TB is checked. A failure counts as a test error, so no limitation
can hide silently.

## Found later (M6)

5. **`default disable iff` is not supported.** xelab error XSIM 43-3980.
   **Workaround:** a macro puts `@(posedge clk) disable iff (rst_n !== 1'b1)` on every assertion. Using
   `!== 1'b1` also treats an unknown `rst_n` before the first reset as "in reset".
6. **The constraint `(x - y) inside {[-4:4]}` made every `randomize()` fail.**
   **Workaround:** the equivalent `x == y + delta` with `rand int delta inside {[-4:4]}`.
7. **`get_coverage()` on a module covergroup, called from a `final` block, printed a wrong
   (lower) value.** The `xcrg` database is authoritative and is the only coverage number reported.
