import cocotb
import os
import sys
import logging
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, FallingEdge
from cocotb.utils import get_sim_time as gst
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py", "")

FB_W = 320
DEPTH_FAR = -32768        # NEAR_IS_LARGER = 1: the most negative depth is the farthest
NEAR, FAR = 50, 30        # two depths for the same pixel; NEAR wins
RED, BLUE = 0xF800, 0x001F


async def fake_bram(dut, pixels):
    """Depth + colour memory: 2-cycle read latency, read returns the old value if a write
    to the same address happens in the same cycle. pixels[addr] = (depth, colour)."""
    reads = [DEPTH_FAR, DEPTH_FAR]
    while True:
        await RisingEdge(dut.clk)
        addr = int(dut.depth_rd_addr.value) if dut.depth_rd_addr.value.is_resolvable else 0
        read_now = pixels.get(addr, (DEPTH_FAR, 0))[0]
        if dut.wr_en.value == 1:
            pixels[int(dut.wr_addr.value)] = (dut.depth_wr_data.value.to_signed(),
                                              int(dut.color_wr_data.value))
        reads = [read_now, reads[0]]
        dut.depth_rd_data.value = reads[1]


async def draw(dut, points):
    """Reset, stream points (sx, sy, depth, rgb) one per cycle into a cleared buffer,
    and return (pixels written, cycles from the last point until done)."""
    pixels = {}
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.rst.value = 1
    dut.in_valid.value = 0
    dut.in_last.value = 0
    dut.strip_top.value = 0
    dut.depth_rd_data.value = DEPTH_FAR
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst.value = 0
    cocotb.start_soon(fake_bram(dut, pixels))

    for k, (x, y, d, colour) in enumerate(points):
        dut.sx.value = x
        dut.sy.value = y
        dut.depth.value = d
        dut.rgb.value = colour
        dut.in_valid.value = 1
        dut.in_last.value = int(k == len(points) - 1)
        await FallingEdge(dut.clk)
    dut.in_valid.value = 0
    dut.in_last.value = 0

    done_after = None
    for cycle in range(1, 8):
        await FallingEdge(dut.clk)
        if dut.done.value == 1 and done_after is None:
            done_after = cycle
    await ClockCycles(dut.clk, 2)
    dut._log.info(f"{len(points)} points -> pixels {pixels}, done {done_after} cycles after the last point")
    return pixels, done_after


@cocotb.test()
async def test_basic(dut):
    """Two pixels drawn, an off-screen point dropped, done pulses once after the last point."""
    points = [(5, 5, NEAR, RED), (10, 20, FAR, BLUE), (-3, 7, NEAR, RED), (400, 7, NEAR, RED)]
    pixels, done_after = await draw(dut, points)
    assert pixels == {5 * FB_W + 5: (NEAR, RED), 20 * FB_W + 10: (FAR, BLUE)}, \
        "wrong pixels written (or an off-screen point was drawn)"
    assert done_after == 2, "done not at the end of the 3-cycle pipeline (or pulsed more than once)"


@cocotb.test()
async def test_near_wins_far_apart(dut):
    """Same pixel, far point then near point with 5 other points in between: near wins."""
    filler = [(100 + k, 100, 0, 0) for k in range(5)]
    pixels, _ = await draw(dut, [(5, 5, FAR, BLUE)] + filler + [(5, 5, NEAR, RED)])
    assert pixels[5 * FB_W + 5] == (NEAR, RED), "far point not replaced by the near one"
    pixels, _ = await draw(dut, [(5, 5, NEAR, RED)] + filler + [(5, 5, FAR, BLUE)])
    assert pixels[5 * FB_W + 5] == (NEAR, RED), "far point overwrote the near one"


@cocotb.test()
async def test_back_to_back(dut):
    """Near then far on the same pixel, 0, 1 and 2 points apart (forwarding test))."""
    for gap in range(3):
        filler = [(100 + k, 100, 0, 0) for k in range(gap)]
        pixels, _ = await draw(dut, [(5, 5, NEAR, RED)] + filler + [(5, 5, FAR, BLUE)])
        assert pixels[5 * FB_W + 5] == (NEAR, RED), f"far point overwrote the near one ({gap} points apart)"


def depth_test_runner():
    """Simulate depth_test using the Python runner."""
    hdl_toplevel_lang = os.getenv("HDL_TOPLEVEL_LANG", "verilog")
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent
    sys.path.append(str(proj_path / "sim" / "model"))
    sources = [proj_path / "pipe.sv", proj_path / "depth_test.sv"]
    build_test_args = ["-Wall"]
    parameters = {}
    sys.path.append(str(proj_path / "sim"))
    hdl_toplevel = "depth_test"
    runner = get_runner(sim)
    runner.build(
        sources=sources,
        hdl_toplevel=hdl_toplevel,
        always=True,
        build_args=build_test_args,
        parameters=parameters,
        timescale=('1ns', '1ps'),
        waves=True
    )
    run_test_args = []
    runner.test(
        hdl_toplevel=hdl_toplevel,
        test_module=test_file,
        test_args=run_test_args,
        waves=True
    )


if __name__ == "__main__":
    depth_test_runner()