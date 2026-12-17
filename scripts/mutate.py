"""Mutation testing: does the testbench catch deliberately injected RTL bugs?

For each mutant: copy rtl/ to sim/build/mut/<id>/rtl, apply ONE text edit (each edit must match
exactly once), compile it for every DUT it affects, run the test suite, and record which checks
fired (scoreboard mismatches / lost transactions / each SVA id). The real rtl/ is never touched.

  python scripts/mutate.py                 # all mutants, all 10 tests, seed 1, NUM=1000
  python scripts/mutate.py --only M01 M05  # selected mutants
  python scripts/mutate.py --dry-run       # only check that every edit applies

Outputs: results/mutation_summary.txt and results/mutation_summary.csv
A mutant is KILLED if at least one test fails on at least one DUT it was compiled for.
"""
import argparse
import csv
import os
import re
import shutil
import sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_sim     # noqa: E402
import regression  # noqa: E402

ROOT = run_sim.ROOT
BOTH, ITER, PIPE = ["iter", "pipe"], ["iter"], ["pipe"]

# (id, description, DUTs, [(file, old text, new text), ...])
MUTANTS = [
    ("M01", "ties rounded away from zero instead of to even", BOTH, [
        ("fp_round.sv", "assign up   = g && (s || m[0]);", "assign up   = g;")]),
    ("M02", "sticky bit ignored in rounding", BOTH, [
        ("fp_round.sv", "assign up   = g && (s || m[0]);", "assign up   = g && m[0];")]),
    ("M03", "exponent bias off by one (126)", BOTH, [
        ("fp_denorm.sv", "assign be  = 11'(e) + 11'sd127;", "assign be  = 11'(e) + 11'sd126;")]),
    ("M04", "subnormal input not normalized (no LZC shift)", BOTH, [
        ("fp_unpack.sv", "mant = {1'b0, f} << (lz + 5'd1);", "mant = {1'b0, f};")]),
    ("M05", "leading-zero count off by one", BOTH, [
        ("lzc.sv", "if (x[i]) cnt = CW'(W - 1 - i);", "if (x[i]) cnt = CW'(W - i);")]),
    ("M06", "subnormal output flushed to zero (no gradual underflow)", BOTH, [
        ("fp_round.sv", "result = {sign, 7'd0, fr[23], fr[22:0]};", "result = {sign, 31'd0};")]),
    ("M07", "overflow threshold off by one (254)", BOTH, [
        ("fp_round.sv", "end else if (be_n >= 11'sd255) begin", "end else if (be_n >= 11'sd254) begin")]),
    ("M08", "UF raised for every subnormal result, even exact ones", BOTH, [
        ("fp_round.sv", "flags  = {3'b000, nx, nx};", "flags  = {3'b000, 1'b1, nx};")]),
    ("M09", "wrong sign for finite / inf (always +0)", BOTH, [
        ("fp_special.sv", "// 5: finite / inf\n      result = {s, 31'd0};",
                          "// 5: finite / inf\n      result = {1'b0, 31'd0};")]),
    # The pipe rebuilds special results in stage R from its own constant (it does not use
    # fp_special's QNAN), so the same bug needs an edit in each design.
    ("M10", "NaN result not canonical (payload bit set)", BOTH, [
        ("fp_special.sv", "QNAN = 32'h7FC0_0000;", "QNAN = 32'h7FC0_0001;"),
        ("fp_div_pipe.sv", "K_NAN:   sp_res = 32'h7FC0_0000;", "K_NAN:   sp_res = 32'h7FC0_0001;")]),
    ("M11", "DZ flag also raised for 0/0", BOTH, [
        ("fp_special.sv", "// 3: 0 / 0\n      result = QNAN;  flags = NV;",
                          "// 3: 0 / 0\n      result = QNAN;  flags = NV | DZ;")]),
    ("M12", "pre-normalize compare uses <= instead of <", BOTH, [
        ("fp_div_iter.sv", "assign a_lt_b = (rem[23:0] < dvsr);", "assign a_lt_b = (rem[23:0] <= dvsr);"),
        ("fp_div_pipe.sv", "assign a_lt_b = (remA[23:0] < dvsrA);", "assign a_lt_b = (remA[23:0] <= dvsrA);")]),
    ("M13", "iter: in_ready also high in OUT state (v1 bug 8)", ITER, [
        ("fp_div_iter.sv", "assign in_ready = (state == S_IDLE) && rst_done;",
                           "assign in_ready = (state == S_IDLE || state == S_OUT) && rst_done;")]),
    ("M14", "iter: divisor re-read from pins after the handshake (v1 bug 7)", ITER, [
        ("fp_div_iter.sv", "          rem  <= rem_nx;\n",
                           "          rem  <= rem_nx;\n          if (cnt == 5'd0) dvsr <= mb;\n")]),
    ("M15", "iter: output dropped without waiting for out_ready (v1 bug 9)", ITER, [
        ("fp_div_iter.sv", "S_OUT: if (out_ready) begin", "S_OUT: if (1'b1) begin")]),
    ("M16", "pipe: stage 12 ignores the stall", PIPE, [
        ("fp_div_pipe.sv", "else if (adv) v[i+1] <= v[i];", "else if (adv || i == 12) v[i+1] <= v[i];"),
        ("fp_div_pipe.sv", "        if (adv) begin\n          rem[i+1]",
                           "        if (adv || i == 12) begin\n          rem[i+1]")]),
    ("M17", "pipe: in_ready ignores the stall", PIPE, [
        ("fp_div_pipe.sv", "assign in_ready = adv && rst_done;", "assign in_ready = rst_done;")]),
    ("M18", "pipe: output register ignores the stall", PIPE, [
        ("fp_div_pipe.sv", "else if (adv) out_valid <= vR;", "else out_valid <= vR;"),
        ("fp_div_pipe.sv", "    if (adv) begin\n      result <=", "    begin\n      result <=")]),
]


def make_rtl(mid, edits):
    """Copy rtl/ and apply the edits. Raises if an edit does not match exactly once."""
    dst = os.path.join(ROOT, "sim", "build", "mut", mid, "rtl")
    shutil.rmtree(dst, ignore_errors=True)
    shutil.copytree(os.path.join(ROOT, "rtl"), dst)
    for fname, old, new in edits:
        path = os.path.join(dst, fname)
        text = open(path, encoding="utf-8").read()
        n = text.count(old)
        if n != 1:
            raise RuntimeError(f"{mid}: edit for {fname} matches {n} times (must be exactly 1)")
        open(path, "w", encoding="utf-8").write(text.replace(old, new))
    return dst


def run_mutant(m, tests, num):
    mid, desc, duts, edits = m
    rtl = make_rtl(mid, edits)
    out = []
    for dut in duts:
        build = os.path.join(ROOT, "sim", "build", "mut", f"{mid}_{dut}")
        shutil.rmtree(build, ignore_errors=True)
        os.makedirs(build)
        if not run_sim.compile_dut(dut, build, rtl_dir=rtl, fatal=False):
            out.append(dict(mid=mid, desc=desc, dut=dut, killed=True, by="COMPILE ERROR",
                            failed_tests=[], sva=Counter(), mism=0, lost=0))
            continue
        failed, sva, mism, lost = [], Counter(), 0, 0
        for t in tests:
            _, _, log = run_sim.run_test(dut, t, 1, [f"NUM={num}"], build)
            r = regression.parse_log(log)
            text = open(log, errors="replace").read() if os.path.exists(log) else ""
            sva.update(re.findall(r"SVA FAIL (A-[A-Z-]+)", text))
            mism += r["mismatch"]
            lost += r["missing"] + r["unexpected"]
            ok = (r["verdict_pass"] and r["mismatch"] == 0 and r["missing"] == 0 and
                  r["unexpected"] == 0 and r["sva_fail"] == 0 and r["match"] > 0)
            if not ok:
                failed.append(t)
        by = []
        if mism:
            by.append(f"scoreboard ({mism} mismatches)")
        if lost:
            by.append(f"scoreboard ({lost} lost/extra)")
        by += [f"{k} x{v}" for k, v in sva.most_common()]
        if failed and not by:
            by.append("test verdict / watchdog")
        out.append(dict(mid=mid, desc=desc, dut=dut, killed=bool(failed), by="; ".join(by),
                        failed_tests=failed, sva=sva, mism=mism, lost=lost))
        print(f"{mid} {dut}: {'KILLED' if failed else 'SURVIVED'}  tests failed: {len(failed)}/{len(tests)}"
              f"  [{'; '.join(by)}]", flush=True)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", nargs="*")
    ap.add_argument("--tests", nargs="+", default=regression.TESTS)
    ap.add_argument("--num", type=int, default=1000, help="random transactions per test")
    ap.add_argument("--jobs", type=int, default=3)
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()
    muts = [m for m in MUTANTS if not a.only or m[0] in a.only]

    if a.dry_run:
        for m in muts:
            make_rtl(m[0], m[3])
            print(f"{m[0]}: all {len(m[3])} edit(s) apply  ({m[1]})")
        return

    with ThreadPoolExecutor(max_workers=a.jobs) as ex:
        rows = [r for res in ex.map(lambda m: run_mutant(m, a.tests, a.num), muts) for r in res]

    with open(os.path.join(ROOT, "results", "mutation_summary.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["mutant", "description", "dut", "killed", "tests_failed", "killed_by"])
        for r in rows:
            w.writerow([r["mid"], r["desc"], r["dut"], r["killed"],
                        " ".join(r["failed_tests"]), r["by"]])

    killed_m = {m[0] for m in muts if all(r["killed"] for r in rows if r["mid"] == m[0])}
    lines = [f"Mutation testing: {len(muts)} mutants, tests: {len(a.tests)} (seed 1, NUM={a.num})", ""]
    for m in muts:
        lines.append(f"{m[0]}  {m[1]}")
        for r in (r for r in rows if r["mid"] == m[0]):
            lines.append(f"     {r['dut']:<5} {'KILLED  ' if r['killed'] else 'SURVIVED'} "
                         f"by: {r['by'] or '-'}")
            lines.append(f"           failing tests: {', '.join(r['failed_tests']) or 'none'}")
    lines += ["", f"MUTANTS KILLED: {len(killed_m)} / {len(muts)}"]
    text = "\n".join(lines)
    open(os.path.join(ROOT, "results", "mutation_summary.txt"), "w").write(text + "\n")
    print("\n" + text)


if __name__ == "__main__":
    main()
