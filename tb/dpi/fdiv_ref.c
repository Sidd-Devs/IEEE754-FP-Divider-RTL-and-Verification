// Golden reference model for fp_div v2: IEEE-754 binary32 divide with exception flags.
// Called from SystemVerilog via DPI-C. Runs on the host FPU (x86-64 SSE):
// round-to-nearest-even, tininess detected after rounding, no FTZ/DAZ.
// Cross-checked against an independent exact-arithmetic model (scripts/fp_ref.py), see M2.
#include <fenv.h>
#include <string.h>

#define FL_NV 0x10
#define FL_DZ 0x08
#define FL_OF 0x04
#define FL_UF 0x02
#define FL_NX 0x01

void fdiv_ref(unsigned int a, unsigned int b, unsigned int *res, unsigned int *flags)
{
    float fa, fb;
    volatile float r;
    unsigned int ri;
    int ex;

    memcpy(&fa, &a, 4);              // bit-cast, no value conversion
    memcpy(&fb, &b, 4);

    feclearexcept(FE_ALL_EXCEPT);
    r = fa / fb;                     // volatile: forces the divide to happen here
    ex = fetestexcept(FE_ALL_EXCEPT);

    memcpy(&ri, (const void *)&r, 4);
    if (((ri >> 23) & 0xFF) == 0xFF && (ri & 0x7FFFFF) != 0)
        ri = 0x7FC00000u;            // canonical quiet NaN (spec)

    *res   = ri;
    *flags = ((ex & FE_INVALID)   ? FL_NV : 0) |
             ((ex & FE_DIVBYZERO) ? FL_DZ : 0) |
             ((ex & FE_OVERFLOW)  ? FL_OF : 0) |
             ((ex & FE_UNDERFLOW) ? FL_UF : 0) |
             ((ex & FE_INEXACT)   ? FL_NX : 0);
}
