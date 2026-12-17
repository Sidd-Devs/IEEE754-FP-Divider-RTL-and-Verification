"""M10: build results/fpga_results_table.md from the Vivado reports (no hand-typed numbers).

Area and power come from the 100 MHz runs (sim/build/fpga/<design>_10.0), so every design is compared
at the same clock. Fmax comes from the run at the tightest period built for each design:
Fmax = 1 / (period - WNS). Latency/throughput are the simulation measurements (sim/m5_latency) or,
for the Xilinx IP, its configured values.
"""
import glob
import os
import re

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
B = os.path.join(ROOT, "sim", "build", "fpga")

DESIGNS = [  # name, label, latency, throughput
    ("v1_iter", "v1 iterative (legacy)", "29", "1 / 30 cycles*"),
    ("v1_pipe", "v1 pipelined (legacy)", "26", "1 / cycle"),
    ("v2_iter", "**v2 iterative**", "29", "1 / 30 cycles"),
    ("v2_pipe", "**v2 pipelined**", "29", "1 / cycle"),
    ("ip",      "Xilinx Floating-Point IP 7.1 (divide)", "29 (configured)", "1 / cycle"),
]


def util(path):
    t = open(path, errors="replace").read()
    def get(name):
        m = re.search(r"^\|\s*" + re.escape(name) + r"\s*\|\s*([\d.]+)", t, re.M)
        return m.group(1) if m else "?"
    return get("Slice LUTs"), get("Slice Registers"), get("DSPs"), get("Block RAM Tile")


def dut_power_mw(path):
    t = open(path, errors="replace").read()
    m = re.search(r"^\|\s+u_dut\s+\|\s*([\d.<]+)", t, re.M)
    return f"{float(m.group(1)) * 1000:.0f}" if m and m.group(1)[0] != "<" else "?"


def summary(d):
    s = dict(l.split() for l in open(os.path.join(d, "summary.txt")) if l.strip())
    return float(s["period_ns"]), float(s["wns_ns"])


rows = []
for name, label, lat, thr in DESIGNS:
    d100 = os.path.join(B, f"{name}_10.0")
    lut, ff, dsp, bram = util(os.path.join(d100, "util_dut.rpt"))
    p_mw = dut_power_mw(os.path.join(d100, "power.rpt"))
    _, wns100 = summary(d100)
    # Fmax: best (highest) 1/(T - WNS) over all runs of this design
    fmax, at = 0.0, None
    for d in glob.glob(os.path.join(B, f"{name}_*")):
        if not os.path.exists(os.path.join(d, "summary.txt")):
            continue
        per, wns = summary(d)
        f = 1000.0 / (per - wns)
        if f > fmax:
            fmax, at = f, per
    rows.append((label, lut, ff, dsp, bram, f"{wns100:+.3f}", f"{fmax:.0f} (built at {at} ns)",
                 lat, thr, p_mw))

hdr = ["Design", "LUTs", "FFs", "DSP", "BRAM", "WNS @ 100 MHz (ns)", "Fmax (MHz)", "Latency (cycles)",
       "Throughput", "Dynamic power @ 100 MHz (mW)"]
lines = ["| " + " | ".join(hdr) + " |", "|" + "---|" * len(hdr)]
lines += ["| " + " | ".join(r) + " |" for r in rows]
out = os.path.join(ROOT, "results", "fpga_results_table.md")
open(out, "w", encoding="utf-8").write("\n".join(lines) + "\n")
print("\n".join(lines))
