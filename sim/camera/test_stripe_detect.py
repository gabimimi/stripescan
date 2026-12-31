import cocotb
import os
import sys
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, ClockCycles, Timer
from cocotb_tools.runner import get_runner

test_file = Path(__file__).stem

# Small frame so the expected answers can be worked out by hand.
H_RES = 16
V_RES = 8
FRAC = 8
THRESH = 40


def red(r5):
    """RGB565 pixel with only red set. score = r5 * 8 (G = B = 0)."""
    return (r5 & 0x1F) << 11


def make_row(cols):
    """cols: {column: r5}. Everything else black."""
    return [red(cols.get(x, 0)) for x in range(H_RES)]


# One hand-made frame. Each row tests one behaviour.
# score = R5 * 8 :  5 -> 40, 10 -> 80, 15 -> 120, 20 -> 160
FRAME = [
    make_row({4: 10, 5: 20, 6: 10}),   # 0 symmetric peak at col 5
    make_row({4: 5,  5: 20, 6: 15}),   # 1 right-heavy: (120-40)*256/320 = +64
    make_row({4: 15, 5: 20, 6: 5}),    # 2 left-heavy:  -64
    make_row({}),                      # 3 empty row
    make_row({7: 5}),                  # 4 score == threshold -> rejected
    make_row({3: 20, 9: 20}),          # 5 tie -> leftmost (col 3)
    make_row({1: 20, 2: 10}),          # 6 peak at col 1, 80*256/240 = 85.33 -> 85
    make_row({10: 10, 15: 20}),        # 7 col 15 can't be peak -> col 10
]

# (found, col_q) per row
EXPECTED = [
    (1, 5 * 256),
    (1, 5 * 256 + 64),
    (1, 5 * 256 - 64),
    (0, None),
    (0, None),
    (1, 3 * 256),
    (1, 1 * 256 + 85),
    (1, 10 * 256),
]


async def send_pixel(dut, x, y, pix, gap=3):
    """One pixel, then `gap` idle clocks (camera is slower than clk)."""
    await FallingEdge(dut.clk)
    dut.pixel_h_count.value = x
    dut.pixel_v_count.value = y
    dut.pixel_data.value = pix
    dut.pixel_valid.value = 1

    await FallingEdge(dut.clk)
    dut.pixel_valid.value = 0
    await ClockCycles(dut.clk, gap)


async def collect_rows(dut, results):
    """Background task: record every row_valid pulse."""
    while True:
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        if int(dut.row_valid.value) == 1:
            results.append((
                int(dut.row_index.value),
                int(dut.found.value),
                int(dut.col_q.value),
                int(dut.frame_done.value),
            ))


@cocotb.test()
async def test_hand_frame(dut):
    """Push the hand-made frame through and check every row."""
    dut._log.info("Starting stripe_detect test...")

    dut.rst.value = 1
    dut.pixel_valid.value = 0
    dut.pixel_h_count.value = 0
    dut.pixel_v_count.value = 0
    dut.pixel_data.value = 0
    dut.threshold.value = THRESH
    dut.r_off.value = 0
    dut.r_off_valid.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())

    await ClockCycles(dut.clk, 5)
    await FallingEdge(dut.clk)
    dut.rst.value = 0

    results = []
    cocotb.start_soon(collect_rows(dut, results))

    for y, row in enumerate(FRAME):
        for x, pix in enumerate(row):
            await send_pixel(dut, x, y, pix)
        # horizontal blanking: long enough for the divider to finish
        await ClockCycles(dut.clk, 300)

    await ClockCycles(dut.clk, 300)

    dut._log.info(f"got {len(results)} row results")
    for r in results:
        dut._log.info(f"  row {r[0]}: found={r[1]} col_q={r[2]} ({r[2]/256:.3f} px) frame_done={r[3]}")

    assert len(results) == V_RES, f"expected {V_RES} row results, got {len(results)}"

    for (row, found, col_q, frame_done), (exp_found, exp_col) in zip(results, EXPECTED):
        assert found == exp_found, f"row {row}: found={found}, expected {exp_found}"
        if exp_found:
            assert col_q == exp_col, (
                f"row {row}: col_q={col_q} ({col_q/256:.3f}), "
                f"expected {exp_col} ({exp_col/256:.3f})"
            )
        assert frame_done == (1 if row == V_RES - 1 else 0), \
            f"row {row}: frame_done={frame_done}"

    # rows must come out in order
    assert [r[0] for r in results] == list(range(V_RES))

    dut._log.info("STRIPE DETECT TEST PASSED!")


def is_runner():
    sim = os.getenv("SIM", "icarus")

    # this file lives in sim/camera/, so the repo root is two levels up
    proj_path = Path(__file__).resolve().parent.parent.parent
    sys.path.append(str(proj_path / "sim" / "camera"))

    sources = [
        proj_path / "hdl" / "gabi" / "stripe_detect.sv",
        proj_path / "hdl" / "common" / "divider.sv",
    ]

    runner = get_runner(sim)

    runner.build(
        sources=sources,
        hdl_toplevel="stripe_detect",
        always=True,
        build_args=["-Wall", "-g2012"],
        parameters={"H_RES": H_RES, "V_RES": V_RES, "FRAC": FRAC},
        timescale=("1ns", "1ps"),
        build_dir=proj_path / "sim" / "sim_build" / "stripe_detect",
        waves=True
    )

    runner.test(
        hdl_toplevel="stripe_detect",
        test_module=test_file,
        waves=True
    )


if __name__ == "__main__":
    is_runner()