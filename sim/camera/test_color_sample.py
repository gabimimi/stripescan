import cocotb
import os
import sys
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, ClockCycles, Timer
from cocotb_tools.runner import get_runner

test_file = Path(__file__).stem

H_RES, V_RES = 16, 12
ROW_STRIDE = 3
MAX_PTS = 4
FRAC = 8

ON_POINTS = [(0, 5, 100, 10, 1500, 1),
             (3, 9, 110, 20, 1510, 1),
             (6, 2, 120, 30, 1520, 0),
             (9, 14, 130, 40, 1530, 1)]

#off-frame pixel so we can check the right pixel was sampled
def off_pixel(row, col):
    return ((row & 0xFF) << 8) | (col & 0xFF)


async def cyc(dut, n=1):
    await ClockCycles(dut.clk, n)


async def send_point(dut, row, col, x, y, z, ok):
    await FallingEdge(dut.clk)
    dut.row_in.value = row
    dut.col_in.value = col << FRAC
    await cyc(dut, 2)
    await FallingEdge(dut.clk)
    dut.point_valid.value = 1 
    dut.point_usable_now.value = ok
    dut.x.value = x & 0xFFFF
    dut.y.value = y & 0xFFFF
    dut.z.value = z & 0xFFFF
    await FallingEdge(dut.clk)
    dut.point_valid.value = 0


async def play_pixels(dut):
    for v in range(V_RES):
        for h in range(H_RES):
            await FallingEdge(dut.clk)
            dut.pixel_valid.value = 1
            dut.pixel_h.value = h

            dut.pixel_rgb.value = off_pixel(v, h)
            await FallingEdge(dut.clk)
            dut.pixel_valid.value = 0
            await cyc(dut, 2)


async def frame_end(dut, ok=1):
    await FallingEdge(dut.clk)
    dut.frame_end.value = 1
    dut.frame_ok.value = ok
    await FallingEdge(dut.clk)
    dut.frame_end.value = 0


async def collect(dut, pts, ends):
    while True:
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        if int(dut.out_valid.value):
            pts.append((int(dut.x_out.value), int(dut.y_out.value), int(dut.z_out.value), int(dut.rgb_out.value)))
        if int(dut.out_end.value):
            ends.append((int(dut.end_word_value.value), len(pts)))


@cocotb.test()
async def test_color(dut):
    dut._log.info("Starting color_sample test...")
    for s in ("laser_on", "capturing", "point_valid", "point_usable_now", "x", "y", "z", "row_in", "col_in",
              "pixel_valid", "pixel_h", "pixel_rgb", "frame_end", "frame_ok"):
        getattr(dut, s).value = 0
    dut.rst.value = 1
    cocotb.start_soon(Clock(dut.clk, 5, unit="ns").start())
    await cyc(dut, 5)
    await FallingEdge(dut.clk)
    dut.rst.value = 0

    pts, ends = [], []
    cocotb.start_soon(collect(dut, pts, ends))

    #on frame: laser_on = 1, points arrive, END passes through with no points
    dut._log.info("ON frame")
    dut.laser_on.value = 1
    dut.capturing.value = 1
    await cyc(dut, 2)
    for p in ON_POINTS:
        await send_point(dut, *p)
        await cyc(dut, 3)
    dut.capturing.value = 0
    await frame_end(dut, ok=1)
    await cyc(dut, 5)
    assert pts == [], f"points leaked on the ON frame: {pts}"
    assert ends == [(1, 0)], ends

    #off frame: laser_on = 0, pixels stream, colours get sampled
    dut._log.info("OFF frame")
    dut.laser_on.value = 0
    dut.capturing.value = 1
    await cyc(dut, 2)
    await play_pixels(dut)
    dut.capturing.value = 0
    await frame_end(dut, ok=1)
    await cyc(dut, MAX_PTS + 10)

    for p in pts:
        dut._log.info(f"  point x={p[0]} y={p[1]} z={p[2]} rgb=0x{p[3]:04x}")
    expected = [(x, y, z, off_pixel(row, col)) for (row, col, x, y, z, ok) in ON_POINTS if ok]
    assert pts == expected, f"got {pts}\nexp {expected}"
    assert ends == [(1, 0), (1, 3)], ends

    #a second position: storage must have been cleared
    dut._log.info("second position, one point")
    dut.laser_on.value = 1; dut.capturing.value = 1
    await cyc(dut, 2)
    await send_point(dut, 3, 7, 200, 0, 1600, 1)
    dut.capturing.value = 0
    await frame_end(dut)
    dut.laser_on.value = 0; dut.capturing.value = 1
    await cyc(dut, 2)
    await play_pixels(dut)
    dut.capturing.value = 0
    await frame_end(dut)
    await cyc(dut, MAX_PTS + 10)
    assert pts[3:] == [(200, 0, 1600, off_pixel(3, 7))], pts[3:]
    assert ends[-1] == (1, 4), ends

    dut._log.info("COLOR SAMPLE TEST PASSED!")


def is_runner():
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent.parent
    sys.path.append(str(proj_path / "sim" / "camera"))
    runner = get_runner(sim)
    runner.build(sources=[proj_path / "hdl" / "gabi" / "color_sample.sv"], hdl_toplevel="color_sample",
                 always=True, build_args=["-Wall", "-g2012"],
                 parameters={"H_RES": H_RES, "ROW_STRIDE": ROW_STRIDE, "MAX_PTS": MAX_PTS, "FRAC": FRAC},
                 timescale=("1ns", "1ps"), build_dir=proj_path / "sim" / "sim_build" / "color_sample", waves=True)
    runner.test(hdl_toplevel="color_sample", test_module=test_file, waves=True)


if __name__ == "__main__":
    is_runner()