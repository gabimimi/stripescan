"""
Generates a sin/cos lookup table in a .mem file format.
One line per angle, 2^ANGLE_BITS lines (one full turn). Each line is a 32-bit hex word
{sin, cos}, each a signed Q1.14 value (16384 = 1.0) stored as 16-bit two's complement.
Line k holds angle k * 360 / 2^ANGLE_BITS degrees.
"""
import math
from pathlib import Path

ANGLE_BITS = 8                  
FRAC_BITS = 14                  
NUM_ANGLES = 1 << ANGLE_BITS
ONE = 1 << FRAC_BITS


def to_hex16(v):
    """Signed value -> 4 hex digits of its 16-bit two's-complement pattern"""
    return f"{v & 0xFFFF:04x}"


out_path = Path(__file__).resolve().parent / "sincos.mem"
with open(out_path, "w") as f:
    for k in range(NUM_ANGLES):
        theta = 2 * math.pi * k / NUM_ANGLES
        sin_q = round(math.sin(theta) * ONE)
        cos_q = round(math.cos(theta) * ONE)
        f.write(to_hex16(sin_q) + to_hex16(cos_q) + "\n")

print(f"wrote {NUM_ANGLES} lines to {out_path}")