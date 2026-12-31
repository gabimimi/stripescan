import os
from pathlib import Path
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, ClockCycles
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py", "")

SCREEN_W, SCREEN_H, STRIP_ROWS, SPLAT_RADIUS = 1280, 720, 30, 1


async def setup(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.binning.value, dut.in_valid.value, dut.in_last.value = 1, 0, 0
    dut.sx.value, dut.sy.value, dut.depth.value, dut.rgb.value = 0, 0, 0, 0
    dut.rst.value = 1
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst.value = 0


async def send(dut, sx, sy, valid=1, last=0, depth=0, rgb=0):
    """Drive one point for one cycle; return what came out one cycle later."""
    dut.sx.value, dut.sy.value, dut.depth.value, dut.rgb.value = sx, sy, depth, rgb
    dut.in_valid.value, dut.in_last.value = valid, last
    await FallingEdge(dut.clk)
    dut.in_valid.value = dut.in_last.value = 0
    return {"push": int(dut.push.value), "is_point": int(dut.entry_is_point.value),
            "is_last": int(dut.entry_is_last.value),
            "bins": (int(dut.bin_lo.value), int(dut.bin_hi.value)), "point": int(dut.entry_point.value)}


def expected_bins(sy):
    """Strips covered by rows sy-R .. sy+R, clamped to the screen."""
    top = max(sy - SPLAT_RADIUS, 0)
    bottom = min(sy + SPLAT_RADIUS, SCREEN_H - 1)
    return (top // STRIP_ROWS, bottom // STRIP_ROWS)


@cocotb.test()
async def test_bins_by_row(dut):
    """Middle of a strip gets one bin, either side of an edge gets two, screen edges clamp."""
    await setup(dut)
    cases = {45: (1, 1), 29: (0, 1), 30: (0, 1), 31: (1, 1), 0: (0, 0), -1: (0, 0),
             719: (23, 23), 720: (23, 23), 690: (22, 23), 359: (11, 12)}
    for sy, bins in cases.items():
        out = await send(dut, 100, sy)
        assert out["push"] and out["is_point"], f"sy={sy} was not pushed"
        assert out["bins"] == bins, f"sy={sy}: bins {out['bins']}, expected {bins}"


@cocotb.test()
async def test_every_row(dut):
    """The multiply-and-shift matches row // STRIP_ROWS on every row of the screen."""
    await setup(dut)
    for sy in range(-1, SCREEN_H + 1):
        out = await send(dut, 100, sy)
        assert out["bins"] == expected_bins(sy), f"sy={sy}: bins {out['bins']}, expected {expected_bins(sy)}"


@cocotb.test()
async def test_off_screen_dropped(dut):
    """Squares entirely off screen are not pushed; one row or column on screen still is."""
    await setup(dut)
    for sx, sy in [(100, -2), (100, 721), (-2, 100), (1281, 100), (-4096, -4096)]:
        out = await send(dut, sx, sy)
        assert not out["push"], f"({sx}, {sy}) is off screen but was pushed"
    for sx, sy in [(-1, 100), (1280, 100)]:
        out = await send(dut, sx, sy)
        assert out["push"], f"({sx}, {sy}) touches the screen but was dropped"


@cocotb.test()
async def test_last_marker(dut):
    """A last marker on an invalid or off-screen beat is still pushed, without a point."""
    await setup(dut)
    out = await send(dut, 100, 100, valid=0, last=1)
    assert out["push"] and out["is_last"] and not out["is_point"], out
    out = await send(dut, 100, -50, valid=1, last=1)
    assert out["push"] and out["is_last"] and not out["is_point"], out
    out = await send(dut, 100, 100, valid=1, last=1)
    assert out["push"] and out["is_last"] and out["is_point"], out


@cocotb.test()
async def test_packing(dut):
    """Entry is {rgb, depth, sy, sx} with sx and sy sign-extended to 16 bits."""
    await setup(dut)
    out = await send(dut, -1, 5, depth=-300, rgb=0xABCD)
    expected = (0xABCD << 48) | ((-300 & 0xFFFF) << 32) | (5 << 16) | 0xFFFF
    assert out["point"] == expected, f"packed {out['point']:016x}, expected {expected:016x}"


@cocotb.test()
async def test_not_binning(dut):
    """Nothing is pushed in pass 2, not even a last marker."""
    await setup(dut)
    dut.binning.value = 0
    out = await send(dut, 100, 100, valid=1, last=1)
    assert not out["push"], "pushed while binning was low"


def bin_assign_runner():
    """Simulate bin_assign using the Python runner."""
    proj_path = Path(__file__).resolve().parent.parent
    runner = get_runner(os.getenv("SIM", "icarus"))
    runner.build(
        sources=[proj_path / "bin_assign.sv"],
        hdl_toplevel="bin_assign",
        always=True,
        build_args=["-Wall"],
        parameters={},
        timescale=('1ns', '1ps'),
        waves=True
    )
    runner.test(hdl_toplevel="bin_assign", test_module=test_file, waves=True)


if __name__ == "__main__":
    bin_assign_runner()