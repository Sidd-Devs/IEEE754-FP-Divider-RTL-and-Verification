"""Regression: every test x every DUT x every seed, in Vivado 2022.2 xsim.

  python scripts/regression.py                       # 10 tests x iter,pipe x seeds 1..10
  python scripts/regression.py --duts iter --seeds 3 --tests smoke random_all
  python scripts/regression.py --vectors             # also run the 200k M2 vector file once per DUT

For each DUT: compile once (scripts/run_sim.py), run all (test, seed) pairs, parse each log, then
merge the functional coverage of all runs with xcrg.
Outputs (results/):
  regression_summary.csv   one row per run
  regression_summary.txt   totals per DUT, failures, merged coverage per covergroup
Exit code 0 only if every run passed and merged coverage is 100%.
DUTs run in parallel (separate build folders); runs of one DUT are sequential (shared snapshot).
"""
import argparse
import csv
import os
import re
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_sim  # noqa: E402

ROOT = run_sim.ROOT
TESTS = ["smoke", "random_normal", "random_all", "backpressure", "back_to_back",
         "special_cases", "rounding_corners", "underflow_subnormal", "overflow_boundary",
         "reset_mid_operation"]
VEC_FILE = "../../m2_model_check/build/vectors.txt"   # relative to sim/build/<dut>


def num(pattern, text, default=0):
    m = re.search(pattern, text)
    return int(m.group(1)) if m else default


def parse_log(path):
    t = open(path, errors="replace").read() if os.path.exists(path) else ""
    return {
        "inputs":       num(r"SCB: inputs accepted (\d+)", t),
        "outputs":      num(r"outputs accepted (\d+)", t),
        "match":        num(r"SCB: match (\d+)", t),
        "mismatch":     num(r"mismatch (\d+)", t),
        "unexpected":   num(r"unexpected (\d+)", t),
        "missing":      num(r"missing at end (\d+)", t),
        "flushed":      num(r"flushed by reset (\d+)", t),
        "rand_fail":    num(r"randomize failures (\d+)", t),
        "sva_fail":     t.count("SVA FAIL"),
        "verdict_pass": ("TEST PASSED" in t and "TEST FAILED" not in t),
    }


def run_dut(dut, tests, seeds, vectors):
    build = os.path.join(ROOT, "sim", "build", dut)
    os.makedirs(build, exist_ok=True)
    shutil.rmtree(os.path.join(build, "cov"), ignore_errors=True)   # fresh coverage database
    run_sim.compile_dut(dut, build)
    jobs = [(t, s, []) for t in tests for s in seeds]
    if vectors:
        jobs.append(("vector_file", 1, [f"VEC={VEC_FILE}", "WATCHDOG_MS=200"]))
    rows = []
    for i, (test, seed, extra) in enumerate(jobs, 1):
        t0 = time.time()
        _, _, log = run_sim.run_test(dut, test, seed, run_sim.DUTS[dut][3] + extra, build)
        r = parse_log(log)
        r.update(dut=dut, test=test, seed=seed, seconds=round(time.time() - t0, 1),
                 log=os.path.relpath(log, ROOT))
        r["passed"] = (r["verdict_pass"] and r["mismatch"] == 0 and r["unexpected"] == 0 and
                       r["missing"] == 0 and r["rand_fail"] == 0 and r["sva_fail"] == 0 and
                       r["match"] > 0)
        rows.append(r)
        print(f"[{dut} {i}/{len(jobs)}] {test:<20} seed {seed:<3} "
              f"{'PASS' if r['passed'] else 'FAIL'}  {r['match']:>7} checked  {r['seconds']}s",
              flush=True)
    return rows, merge_coverage(dut, build)


def merge_coverage(dut, build):
    """Merge all runs' coverage with xcrg; return [(covergroup, score)] and the overall score."""
    rep = os.path.join(build, "cov_merged")
    shutil.rmtree(rep, ignore_errors=True)
    run_sim.sh(f'{run_sim.tool("xcrg")} -dir cov -report_format text -report_dir cov_merged',
               build, os.path.join(build, "xcrg.log"))
    txt = os.path.join(rep, "xcrg_func_cov_report.txt")
    if not os.path.exists(txt):
        return None, []
    text = open(txt, errors="replace").read()
    score = re.search(r"Coverage Score\s*:,\s*([\d.]+)", text)
    groups = re.findall(r"^\s+(\S+::\S+)\s*,([\d.]+)", text, re.M)
    seen, out = set(), []
    for g, s in groups:
        if g not in seen:
            seen.add(g)
            out.append((g, float(s)))
    dest = os.path.join(ROOT, "results", f"coverage_{dut}.txt")
    shutil.copy(txt, dest)
    return (float(score.group(1)) if score else None), out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--duts", nargs="+", default=["iter", "pipe"])
    ap.add_argument("--tests", nargs="+", default=TESTS)
    ap.add_argument("--seeds", type=int, default=10, help="seeds 1..N")
    ap.add_argument("--vectors", action="store_true", help="also run the M2 vector file")
    a = ap.parse_args()
    seeds = list(range(1, a.seeds + 1))
    os.makedirs(os.path.join(ROOT, "results"), exist_ok=True)
    t_start = time.time()

    with ThreadPoolExecutor(max_workers=len(a.duts)) as ex:
        futs = {d: ex.submit(run_dut, d, a.tests, seeds, a.vectors) for d in a.duts}
        results = {d: f.result() for d, f in futs.items()}

    rows = [r for d in a.duts for r in results[d][0]]
    cols = ["dut", "test", "seed", "passed", "inputs", "outputs", "match", "mismatch", "unexpected",
            "missing", "flushed", "rand_fail", "sva_fail", "seconds", "log"]
    with open(os.path.join(ROOT, "results", "regression_summary.csv"), "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=cols, extrasaction="ignore")
        w.writeheader()
        w.writerows(rows)

    lines = [f"Regression: {len(a.tests)} tests x {len(a.duts)} DUTs x seeds 1..{a.seeds}"
             f"{' + vector_file' if a.vectors else ''}  (Vivado 2022.2 xsim)",
             f"Wall time: {round((time.time() - t_start) / 60, 1)} min", ""]
    all_ok = True
    for d in a.duts:
        rs = results[d][0]
        score, groups = results[d][1]
        n_pass = sum(r["passed"] for r in rs)
        lines += [f"== {d}",
                  f"  runs passed        : {n_pass} / {len(rs)}",
                  f"  checked txns       : {sum(r['match'] + r['mismatch'] for r in rs):,}",
                  f"  mismatches         : {sum(r['mismatch'] for r in rs)}",
                  f"  missing/unexpected : {sum(r['missing'] for r in rs)} / {sum(r['unexpected'] for r in rs)}",
                  f"  flushed by reset   : {sum(r['flushed'] for r in rs):,}",
                  f"  randomize failures : {sum(r['rand_fail'] for r in rs)}",
                  f"  SVA failures       : {sum(r['sva_fail'] for r in rs)}",
                  f"  merged coverage    : {score}%"]
        lines += [f"      {g:<45} {s:6.2f}%" for g, s in groups]
        for r in rs:
            if not r["passed"]:
                lines.append(f"  FAILED: {r['test']} seed {r['seed']}  ({r['log']})")
        all_ok &= (n_pass == len(rs)) and score is not None and score >= 100.0
        lines.append("")
    lines.append("REGRESSION PASSED" if all_ok else "REGRESSION FAILED")
    text = "\n".join(lines)
    open(os.path.join(ROOT, "results", "regression_summary.txt"), "w").write(text + "\n")
    print("\n" + text)
    sys.exit(0 if all_ok else 1)


if __name__ == "__main__":
    main()
