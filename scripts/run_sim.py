"""Compile and run the fp_div testbench in Vivado 2022.2 xsim.

Examples:
  python scripts/run_sim.py --dut legacy_iter --test smoke
  python scripts/run_sim.py --dut legacy_pipe --test random_all --seed 3
  python scripts/run_sim.py --dut legacy_iter --test random_normal --plusarg HOLD_DATA
  python scripts/run_sim.py --dut legacy_iter --test smoke --no-compile   (reuse last build)

Builds go to sim/build/<dut>/, logs to sim/build/<dut>/logs/<test>_s<seed>.log.
Prints the PASS/FAIL line and the scoreboard summary. Exit code 0 = PASSED.
"""
import argparse
import os
import re
import subprocess
import sys

VIVADO_BIN = os.environ.get("VIVADO_BIN", r"D:\Vivado\2022.2\bin")   # override with env var
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

RTL_COMMON = ["rtl/lzc.sv", "rtl/fp_unpack.sv", "rtl/fp_special.sv",
              "rtl/fp_div_step.sv", "rtl/fp_denorm.sv", "rtl/fp_round.sv"]

# DUT name -> (compile-time define, Verilog-2001 files, SystemVerilog files, default plusargs)
DUTS = {
    # ideal behavioural DUT: proves the testbench gives no false failures
    "ref":         ("DUT_REF", [], [], []),
    "iter":        ("DUT_ITER", [], RTL_COMMON + ["rtl/fp_div_iter.sv"], []),
    "pipe":        ("DUT_PIPE", [], RTL_COMMON + ["rtl/fp_div_pipe.sv"], []),
    "legacy_iter": ("DUT_LEGACY_ITER",
                    ["legacy/iterative/fp_div_iterative_vivado.v"],
                    ["legacy/adapters/legacy_iter_adapter.sv"],
                    ["NO_FLAG_CHECK"]),
    "legacy_pipe": ("DUT_LEGACY_PIPE",
                    ["legacy/pipelined/fp_div_iterative_pipe.v"],
                    ["legacy/adapters/legacy_pipe_adapter.sv"],
                    ["NO_FLAG_CHECK"]),
}

TB_FILES = ["tb/fp_div_if.sv", "tb/tb_pkg.sv", "tb/ref_dut.sv", "tb/sva/fp_div_sva.sv",
            "tb/wb_cov.sv", "tb/tb_top.sv"]


def tool(name):
    return '"' + os.path.join(VIVADO_BIN, name + ".bat") + '"'


def q(path):
    return '"' + os.path.join(ROOT, path) + '"'


def sh(cmd, cwd, log=None):
    out = open(log, "w") if log else subprocess.DEVNULL
    rc = subprocess.call(cmd, shell=True, cwd=cwd, stdout=out, stderr=subprocess.STDOUT)
    if log:
        out.close()
    return rc


def compile_dut(dut, build, rtl_dir=None, fatal=True):
    """Compile one DUT + testbench into `build`. rtl_dir: use the rtl/*.sv files from this folder
    instead (mutation testing). Returns True on success; exits on failure unless fatal=False."""
    define, v_files, sv_files, _ = DUTS[dut]
    if rtl_dir:
        sv_files = [os.path.join(rtl_dir, os.path.basename(f)) if f.startswith("rtl/") else f
                    for f in sv_files]
    steps = [("xsc", f'{tool("xsc")} {q("tb/dpi/fdiv_ref.c")}')]
    if v_files:
        # --relax: legacy v1 pipe uses a signal before declaring it (accepted by Vivado
        # synthesis, rejected by strict xvlog). Legacy code is kept unchanged on purpose.
        steps.append(("xvlog_v", f'{tool("xvlog")} --relax ' + " ".join(q(f) for f in v_files)))
    steps += [
        ("xvlog_sv", f'{tool("xvlog")} -sv -d {define} -i {q("tb")} ' +
                     " ".join(q(f) for f in sv_files + TB_FILES)),
        ("xelab", f'{tool("xelab")} tb_top -sv_lib dpi -timescale 1ns/1ps -s snap'),
    ]
    for name, cmd in steps:
        log = os.path.join(build, f"compile_{name}.log")
        if sh(cmd, build, log) != 0:
            if not fatal:
                return False
            print(open(log).read()[-4000:])
            sys.exit(f"COMPILE FAILED at step {name} (log: {log})")
    return True


def run_test(dut, test, seed, plusargs, build):
    os.makedirs(os.path.join(build, "logs"), exist_ok=True)
    log = os.path.join(build, "logs", f"{test}_s{seed}.log")
    args = " ".join(f'-testplusarg "{p}"' for p in [f"TEST={test}"] + plusargs)
    # functional coverage: one database per run, merged later with xcrg
    cov = f'-cov_db_dir cov -cov_db_name {test}_s{seed}'
    sh(f'{tool("xsim")} snap -R -sv_seed {seed} {args} {cov} -log "{log}"', build)
    text = open(log).read() if os.path.exists(log) else ""
    n_sva = text.count("SVA FAIL")
    passed = "TEST PASSED" in text and "TEST FAILED" not in text and n_sva == 0
    summary = [l for l in text.splitlines()
               if l.startswith(("SCB:", "GEN:", "TEST", "TB:", "COV:")) or "Fatal" in l
               or "illegal" in l.lower()]
    summary.append(f"SVA: {n_sva} assertion failures")
    summary += [l for l in text.splitlines() if "SVA FAIL" in l][:5]
    return passed, summary, log


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dut", required=True, choices=sorted(DUTS))
    ap.add_argument("--test", default="smoke")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--plusarg", action="append", default=[])
    ap.add_argument("--no-compile", action="store_true")
    a = ap.parse_args()

    build = os.path.join(ROOT, "sim", "build", a.dut)
    os.makedirs(build, exist_ok=True)
    if not a.no_compile:
        compile_dut(a.dut, build)
    plusargs = DUTS[a.dut][3] + a.plusarg
    passed, summary, log = run_test(a.dut, a.test, a.seed, plusargs, build)
    print("\n".join(summary))
    print(f"[{a.dut} / {a.test} / seed {a.seed}] {'PASSED' if passed else 'FAILED'}  (log: {log})")
    sys.exit(0 if passed else 1)


if __name__ == "__main__":
    main()
