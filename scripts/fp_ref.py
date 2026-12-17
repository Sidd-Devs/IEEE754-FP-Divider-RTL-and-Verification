"""Independent exact-arithmetic model of IEEE-754 binary32 division (spec: docs/spec.md).

Used only to cross-check the DPI-C golden model (tb/dpi/fdiv_ref.c). It shares no code
or method with it: the C model uses the host FPU, this one uses exact rational arithmetic
(fractions.Fraction) and implements rounding, tininess and flags by hand from the standard.

Flags are returned as a 5-bit int: {NV, DZ, OF, UF, NX} = bits 4..0.
"""
from fractions import Fraction

NV, DZ, OF, UF, NX = 0x10, 0x08, 0x04, 0x02, 0x01
QNAN = 0x7FC00000
MIN_NORMAL = Fraction(1, 2**126)        # 2^-126
SUB_ULP = Fraction(1, 2**149)           # 2^-149, smallest subnormal step
OVERFLOW_AT = Fraction(2**128)          # first value too big for binary32


def classify(x):
    s, e, f = x >> 31, (x >> 23) & 0xFF, x & 0x7FFFFF
    if e == 0xFF:
        if f == 0:
            return "inf"
        return "qnan" if f >> 22 else "snan"
    if e == 0:
        return "zero" if f == 0 else "sub"
    return "norm"


def magnitude(x):
    """Exact value of a finite, non-negative binary32 bit pattern (sign ignored)."""
    e, f = (x >> 23) & 0xFF, x & 0x7FFFFF
    if e == 0:
        return f * SUB_ULP
    return (0x800000 + f) * Fraction(2) ** (e - 150)


def floor_log2(q):
    """Largest integer E with 2^E <= q (q > 0)."""
    E = q.numerator.bit_length() - q.denominator.bit_length()
    if Fraction(2) ** E > q:
        E -= 1
    return E


def round_half_even(x):
    n = x.numerator // x.denominator
    r = x - n
    if r > Fraction(1, 2) or (r == Fraction(1, 2) and n % 2 == 1):
        n += 1
    return n


def encode(sign, v):
    """Encode an exactly-representable non-negative value v (already rounded)."""
    if v == 0:
        return sign << 31
    if v < MIN_NORMAL:
        return (sign << 31) | int(v / SUB_ULP)
    E = floor_log2(v)
    frac = int(v / Fraction(2) ** (E - 23)) - 0x800000
    return (sign << 31) | ((E + 127) << 23) | frac


def fdiv(a, b):
    ca, cb = classify(a), classify(b)
    sign = (a >> 31) ^ (b >> 31)

    if ca in ("qnan", "snan") or cb in ("qnan", "snan"):
        return QNAN, NV if "snan" in (ca, cb) else 0
    if (ca == "inf" and cb == "inf") or (ca == "zero" and cb == "zero"):
        return QNAN, NV
    if ca == "inf":
        return (sign << 31) | 0x7F800000, 0
    if cb == "inf" or ca == "zero":
        return sign << 31, 0
    if cb == "zero":
        return (sign << 31) | 0x7F800000, DZ

    q = magnitude(a) / magnitude(b)          # exact quotient, q > 0
    E = floor_log2(q)

    # Tininess AFTER rounding: round to 24 significant bits with unbounded exponent,
    # then check if that result is below the smallest normal.
    ulp_unb = Fraction(2) ** (E - 23)
    v_unb = round_half_even(q / ulp_unb) * ulp_unb
    tiny = v_unb < MIN_NORMAL

    if v_unb >= OVERFLOW_AT:                 # RNE overflow -> infinity
        return (sign << 31) | 0x7F800000, OF | NX

    # Real rounding: below 2^-126 the step size is fixed at 2^-149 (subnormal range).
    ulp = ulp_unb if E >= -126 else SUB_ULP
    v = round_half_even(q / ulp) * ulp
    flags = 0
    if v != q:
        flags |= NX
        if tiny:
            flags |= UF
    return encode(sign, v), flags


if __name__ == "__main__":
    # Same hand-computed vectors as the M1 test, as a self-check of this model.
    vecs = [
        (0x40C00000, 0x40000000, 0x40400000, 0b00000),
        (0x3F800000, 0x40400000, 0x3EAAAAAB, 0b00001),
        (0x3F800000, 0x00000000, 0x7F800000, 0b01000),
        (0x00000000, 0x00000000, 0x7FC00000, 0b10000),
        (0x7F800000, 0x7F800000, 0x7FC00000, 0b10000),
        (0x7F800001, 0x3F800000, 0x7FC00000, 0b10000),
        (0x7FC00000, 0x3F800000, 0x7FC00000, 0b00000),
        (0x7F7FFFFF, 0x3F000000, 0x7F800000, 0b00101),
        (0x00800000, 0x40000000, 0x00400000, 0b00000),
        (0x00800001, 0x40000000, 0x00400000, 0b00011),
        (0x00800003, 0x40000000, 0x00400002, 0b00011),
        (0x00000001, 0x3F000000, 0x00000002, 0b00000),
        (0x00000001, 0x40000000, 0x00000000, 0b00011),
        (0x00FFFFFF, 0x3F800001, 0x00FFFFFD, 0b00001),
    ]
    bad = 0
    for a, b, r, f in vecs:
        gr, gf = fdiv(a, b)
        if (gr, gf) != (r, f):
            bad += 1
            print(f"MISMATCH a={a:08x} b={b:08x} got {gr:08x}/{gf:05b} exp {r:08x}/{f:05b}")
    print(f"fp_ref self-check: {len(vecs) - bad}/{len(vecs)} PASS" if not bad else "FAIL")
