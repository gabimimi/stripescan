"""Creates strip_clear.mem, the start-up contents of the strip buffer: every entry is {DEPTH_FAR, BG_COLOR}.
DEPTH_FAR = 0x7FFF for NEAR_IS_LARGER = 0 (0x8000 for NEAR_IS_LARGER = 1), BG_COLOR = 0x0000 (black)."""
from pathlib import Path

SCREEN_W, STRIP_ROWS = 1280, 24
DEPTH_FAR, BG_COLOR = 0x7FFF, 0x0000
NUM_ENTRIES = SCREEN_W * STRIP_ROWS

out_path = Path(__file__).resolve().parent.parent / "data" / "strip_clear.mem"
with open(out_path, "w") as f:
    for _ in range(NUM_ENTRIES):
        f.write(f"{DEPTH_FAR:04x}{BG_COLOR:04x}\n")

print(f"wrote {NUM_ENTRIES} lines to {out_path}")