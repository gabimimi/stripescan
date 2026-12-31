"""
Generates a perspective reciprocal table used by project, in .mem format.
One line per distance step, NUM_ENTRIES lines. Line k holds
round(FOCAL_PX * 2^RECIP_SHIFT / d) with d = k * 2^DIST_IDX_SHIFT (Q12.4 units)
as a 16-bit unsigned hex word, so  screen offset = (x * entry) >> RECIP_SHIFT = FOCAL_PX * x / d.
Entries that would not fit in 16 bits (point too close to the eye) are written as 0,
and project drops any point whose entry is 0.
"""
from pathlib import Path

FOCAL_PX = 1000 # screen pixels per unit of x/d
DIST_IDX_SHIFT = 4 # one entry per 2^4 Q12.4 units = 1 mm
RECIP_SHIFT = 16
ENTRY_BITS = 16
NUM_ENTRIES = 1024
MAX_ENTRY = (1 << ENTRY_BITS) - 1

out_path = Path(__file__).resolve().parent.parent / "data" / "recip.mem"
dropped = 0
with open(out_path, "w") as f:
    for k in range(NUM_ENTRIES):
        d = k << DIST_IDX_SHIFT
        entry = round(FOCAL_PX * (1 << RECIP_SHIFT) / d) if d > 0 else 0
        if entry > MAX_ENTRY:
            entry = 0
            dropped += 1
        f.write(f"{entry:04x}\n")

print(f"wrote {NUM_ENTRIES} lines to {out_path} ({dropped} too-close entries set to 0)")