"""M1 capability test runner for Vivado 2022.2 xsim.

Usage:  python run.py            (normal run)
        python run.py --sva-neg  (also enables a deliberately failing assertion)
All outputs go to ./build (git-ignored).
"""
import os
import subprocess
import sys

VIVADO_BIN = os.environ.get("VIVADO_BIN", r"D:\Vivado\2022.2\bin")   # override with env var
HERE = os.path.dirname(os.path.abspath(__file__))
BUILD = os.path.join(HERE, "build")


def run(cmd):
    print(">>", cmd, flush=True)
    rc = subprocess.call(cmd, shell=True, cwd=BUILD)
    if rc != 0:
        sys.exit(f"command failed (rc={rc}): {cmd}")


def tool(name):
    return '"' + os.path.join(VIVADO_BIN, name + ".bat") + '"'


def main():
    os.makedirs(BUILD, exist_ok=True)
    neg = "--sva-neg" in sys.argv
    # 1. compile the C reference model into a shared library (xsim.dir/work/xsc/dpi.dll)
    run(f'{tool("xsc")} "{os.path.join(HERE, "fdiv_ref.c")}"')
    # 2. compile SystemVerilog
    run(f'{tool("xvlog")} -sv "{os.path.join(HERE, "tb_cap.sv")}"')
    # 3. elaborate, linking the DPI library
    run(f'{tool("xelab")} tb_cap -sv_lib dpi -debug typical -s cap_sim')
    # 4. simulate
    plus = "-testplusarg SVA_NEG" if neg else ""
    run(f'{tool("xsim")} cap_sim -R -sv_seed 1 {plus} -log xsim_run.log')


if __name__ == "__main__":
    main()
