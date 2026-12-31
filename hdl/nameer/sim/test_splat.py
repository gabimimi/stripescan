import os
import random
from pathlib import Path
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, ClockCycles
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py", "")

STRIP_ROWS, SPLAT_RADIUS = 30, 1
SQUARE = [(dx, dy) for dy in range(-SPLAT_RADIUS, SPLAT_RADIUS + 1)
          for dx in range(-SPLAT_RADIUS, SPLAT_RADIUS + 1)]  # row by row
PIPE_DELAY = 6  # cycles the real pipeline takes to react to almost_full


async def setup(dut, strip_top=0):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.strip_top.value = strip_top
    dut.in_valid.value, dut.in_last.value = 0, 0
    dut.in_sx.value, dut.in_sy.value, dut.in_depth.value, dut.in_rgb.value = 0, 0, 0, 0
    dut.rst.value = 1
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst.value = 0


async def run(dut, points, push_chance=1.0, timeout=20000):
    """Send (sx, sy, depth, rgb) points, the last one marked last, respecting almost_full
    PIPE_DELAY cycles late like the real pipeline. A point of None sends a last marker on
    an invalid beat. Returns the pixels out [(sx, sy, depth, rgb)], the index of the pixel
    out_last came with (or 'alone'), and whether almost_full was ever seen high."""
    pixels, last_seen, saw_almost_full = [], [], False
    af_history = [0] * PIPE_DELAY
    queue = list(enumerate(points))
    for _ in range(timeout):
        dut.in_valid.value = dut.in_last.value = 0
        if queue and not af_history[0] and random.random() < push_chance:
            k, p = queue.pop(0)
            dut.in_last.value = int(k == len(points) - 1)
            if p is not None:
                dut.in_sx.value, dut.in_sy.value, dut.in_depth.value, dut.in_rgb.value = p
                dut.in_valid.value = 1
        await FallingEdge(dut.clk)
        af_history = af_history[1:] + [int(dut.almost_full.value)]
        saw_almost_full |= bool(af_history[-1])
        if dut.out_valid.value:
            pixels.append((dut.out_sx.value.to_signed(), dut.out_sy.value.to_signed(),
                           dut.out_depth.value.to_signed(), int(dut.out_rgb.value)))
        if dut.out_last.value:
            last_seen.append(len(pixels) - 1 if dut.out_valid.value else "alone")
        if not queue and last_seen:
            break
    assert len(last_seen) == 1, f"out_last seen {len(last_seen)} times"
    return pixels, last_seen[0], saw_almost_full


def squares(points, strip_top=0):
    """What splat should send: every kept point's square, in order."""
    out = []
    for p in points:
        if p is None:
            continue
        sx, sy, depth, rgb = p
        if -SPLAT_RADIUS <= sy - strip_top < STRIP_ROWS + SPLAT_RADIUS:
            out += [(sx + dx, sy + dy, depth, rgb) for dx, dy in SQUARE]
    return out


@cocotb.test()
async def test_one_square(dut):
    """One point becomes 9 pixels, row by row, with its depth and colour; last on the 9th."""
    await setup(dut)
    points = [(10, 5, -300, 0xABCD)]
    pixels, last_at, _ = await run(dut, points)
    assert pixels == squares(points), f"got {pixels}"
    assert last_at == len(SQUARE) - 1, f"out_last on pixel {last_at}"


@cocotb.test()
async def test_negative_coordinates(dut):
    """A point at (0, 0) gives pixels at -1, which depth_test drops: splat must sign-extend."""
    await setup(dut)
    points = [(0, 0, 7, 0x1234)]
    pixels, _, _ = await run(dut, points)
    assert pixels == squares(points), f"got {pixels}"


@cocotb.test()
async def test_strip_filter(dut):
    """With strip_top = 30: squares reaching rows 30..59 are kept, the rest dropped."""
    top = 30
    await setup(dut, strip_top=top)
    rows = [top - 2, top - 1, top, top + STRIP_ROWS - 1, top + STRIP_ROWS, top + STRIP_ROWS + 1]
    points = [(20, sy, 0, k + 1) for k, sy in enumerate(rows)]
    pixels, _, _ = await run(dut, points)
    kept = sorted({rgb for *_, rgb in pixels})
    assert kept == [2, 3, 4, 5], f"kept points {kept}: rows {top - 1} to {top + STRIP_ROWS} should stay"
    assert pixels == squares(points, top)


@cocotb.test()
async def test_last_marker_alone(dut):
    """A last marker on an invalid beat comes out alone, after every pixel."""
    await setup(dut)
    points = [(10, 10, 0, 1), (11, 10, 0, 2), None]
    pixels, last_at, _ = await run(dut, points)
    assert pixels == squares(points)
    assert last_at == "alone", "out_last should come on its own beat"


@cocotb.test()
async def test_last_point_filtered(dut):
    """The last point is outside the strip: its pixels are dropped but out_last still comes."""
    await setup(dut)
    points = [(10, 10, 0, 1), (10, 500, 0, 2)]
    pixels, last_at, _ = await run(dut, points)
    assert pixels == squares(points)
    assert last_at == "alone"


@cocotb.test()
async def test_back_pressure(dut):
    """Points arrive faster than 9 cycles each: almost_full holds the sender and nothing is lost."""
    await setup(dut)
    random.seed(3)
    points = [(random.randint(0, 100), random.randint(-1, STRIP_ROWS), random.randint(-500, 500),
               random.randint(1, 0xFFFF)) for _ in range(300)]
    pixels, last_at, saw_almost_full = await run(dut, points, push_chance=0.8, timeout=100000)
    assert saw_almost_full, "the FIFO never filled, so back-pressure was not exercised"
    assert pixels == squares(points), "pixels lost, duplicated or out of order"
    assert last_at == len(pixels) - 1


def splat_runner():
    """Simulate splat using the Python runner."""
    proj_path = Path(__file__).resolve().parent.parent
    runner = get_runner(os.getenv("SIM", "icarus"))
    runner.build(
        sources=[proj_path / "splat.sv", proj_path / "sync_fifo.sv"],
        hdl_toplevel="splat",
        always=True,
        build_args=["-Wall"],
        parameters={'STRIP_ROWS': STRIP_ROWS, 'SPLAT_RADIUS': SPLAT_RADIUS},
        timescale=('1ns', '1ps'),
        waves=True
    )
    runner.test(hdl_toplevel="splat", test_module=test_file, waves=True)


if __name__ == "__main__":
    splat_runner()