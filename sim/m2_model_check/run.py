"""M2: cross-check the DPI-C golden model against the independent Python exact model.

1. Generate vectors (random over all operand classes + targeted corner regions).
2. Run them through the DPI-C model in xsim.
3. Compare every result and flag set with scripts/fp_ref.py.

Usage: python run.py [num_random] [seed]      (defaults: 100000, 1)
"""
import os
import random
import subprocess
import sys
from collections import Counter

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "scripts"))
import fp_ref  # noqa: E402

VIVADO_BIN = os.environ.get("VIVADO_BIN", r"D:\Vivado\2022.2\bin")   # override with env var
BUILD = os.path.join(HERE, "build")


def tool(name):
    return '"' + os.path.join(VIVADO_BIN, name + ".bat") + '"'


def sh(cmd):
    rc = subprocess.call(cmd, shell=True, cwd=BUILD, stdout=subprocess.DEVNULL)
    if rc != 0:
        sys.exit(f"command failed (rc={rc}): {cmd}  (see logs in {BUILD})")


def fp(sign, exp, frac):
    return (sign << 31) | (exp << 23) | frac


def rnd_operand(rng, cls):
    s = rng.getrandbits(1)
    if cls == "zero":
        return fp(s, 0, 0)
    if cls == "sub":
        return fp(s, 0, rng.randint(1, 0x7FFFFF))
    if cls == "norm":
        return fp(s, rng.randint(1, 254), rng.getrandbits(23))
    if cls == "inf":
        return fp(s, 255, 0)
    if cls == "qnan":
        return fp(s, 255, 0x400000 | rng.getrandbits(22))
    return fp(s, 255, rng.randint(1, 0x3FFFFF))          # snan


def gen_vectors(n, rng):
    """Returns list of (a, b, category)."""
    classes = ["zero", "sub", "norm", "inf", "qnan", "snan"]
    weights = [1, 3, 10, 1, 1, 1]
    v = []
    for _ in range(n):                                    # all classes, mostly normal
        v.append((rnd_operand(rng, rng.choices(classes, weights)[0]),
                  rnd_operand(rng, rng.choices(classes, weights)[0]), "random_all"))
    for _ in range(n // 4):                               # result near underflow boundary
        ea = rng.randint(1, 254)
        eb = min(254, max(1, ea + 127 + rng.randint(-2, 26)))
        v.append((fp(rng.getrandbits(1), ea, rng.getrandbits(23)),
                  fp(rng.getrandbits(1), eb, rng.getrandbits(23)), "underflow"))
    for _ in range(n // 4):                               # result near overflow boundary
        eb = rng.randint(1, 254)
        ea = min(254, max(1, eb + 127 + rng.randint(-2, 1)))
        v.append((fp(rng.getrandbits(1), ea, rng.getrandbits(23)),
                  fp(rng.getrandbits(1), eb, rng.getrandbits(23)), "overflow"))
    for _ in range(n // 4):                               # divide by power of two -> exact ties in subnormal range
        a = fp(rng.getrandbits(1), rng.randint(1, 30), rng.getrandbits(23))
        b = fp(rng.getrandbits(1), rng.randint(127, 160), 0)
        v.append((a, b, "pow2_ties"))
    for _ in range(n // 4):                               # subnormal operands
        v.append((rnd_operand(rng, rng.choice(["sub", "norm"])),
                  rnd_operand(rng, rng.choice(["sub", "norm"])), "subnormal_in"))
    edges = [0x00000000, 0x80000000, 0x00000001, 0x007FFFFF, 0x00800000, 0x00800001,
             0x3F800000, 0x3F800001, 0x3F7FFFFF, 0x40000000, 0x7F7FFFFF, 0x7F800000,
             0xFF800000, 0x7FC00000, 0x7F800001, 0xFFBFFFFF, 0x3EAAAAAB, 0x40490FDB]
    for a in edges:                                       # every pair of edge values
        for b in edges:
            v.append((a, b, "edge_pairs"))
    return v


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 100000
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    rng = random.Random(seed)
    os.makedirs(BUILD, exist_ok=True)

    vecs = gen_vectors(n, rng)
    with open(os.path.join(BUILD, "vectors.txt"), "w") as f:
        for a, b, _ in vecs:
            f.write(f"{a:08x} {b:08x}\n")

    sh(f'{tool("xsc")} "{os.path.join(ROOT, "tb", "dpi", "fdiv_ref.c")}"')
    sh(f'{tool("xvlog")} -sv "{os.path.join(HERE, "tb_model_check.sv")}"')
    sh(f'{tool("xelab")} tb_model_check -sv_lib dpi -s mc_sim')
    sh(f'{tool("xsim")} mc_sim -R -testplusarg "IN=vectors.txt" -testplusarg "OUT=dpi_out.txt" -log xsim_run.log')

    with open(os.path.join(BUILD, "dpi_out.txt")) as f:
        dpi = [tuple(int(x, 16) for x in line.split()) for line in f if line.strip()]
    if len(dpi) != len(vecs):
        sys.exit(f"FAIL: DPI produced {len(dpi)} lines for {len(vecs)} vectors")

    per_cat, bad_cat = Counter(), Counter()
    res_class, flag_hits = Counter(), Counter()
    shown = 0
    for (a, b, cat), (da, db, dr, df) in zip(vecs, dpi):
        assert (a, b) == (da, db)
        pr, pf = fp_ref.fdiv(a, b)
        per_cat[cat] += 1
        res_class[fp_ref.classify(pr)] += 1
        for name, bit in (("NV", 16), ("DZ", 8), ("OF", 4), ("UF", 2), ("NX", 1)):
            flag_hits[name] += bool(pf & bit)
        if (pr, pf) != (dr, df):
            bad_cat[cat] += 1
            if shown < 20:
                shown += 1
                print(f"MISMATCH [{cat}] a={a:08x} b={b:08x} dpi={dr:08x}/{df:05b} py={pr:08x}/{pf:05b}")

    total, bad = sum(per_cat.values()), sum(bad_cat.values())
    print(f"\nseed {seed}: {total} vectors, {total - bad} match, {bad} mismatch")
    for c in per_cat:
        print(f"  {c:<14} {per_cat[c]:>7}  mismatches {bad_cat[c]}")
    print("  result classes:", dict(res_class))
    print("  flag set counts:", dict(flag_hits))
    print("M2 MODEL CROSS-CHECK", "PASS" if bad == 0 else "FAIL")


if __name__ == "__main__":
    main()
