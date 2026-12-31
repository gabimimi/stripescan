import os
from pathlib import Path
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, ClockCycles
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py", "")

proj_path = Path(__file__).resolve().parent.parent
RECIP_FILE = proj_path / "data" / "recip.mem" 
ROM_FILE = proj_path / "hdl" / "xilinx_single_port_ram_read_first.v"

SCREEN_W, SCREEN_H = 1280, 720
VIEW_DIST = 6400
DIST_IDX_SHIFT, RECIP_SHIFT = 4, 16
LATENCY = 4


def pack_point(x, y, z, rgb):
    """Build in_data = {rgb, z, y, x}. Masking to 16 bits turns negative
    Python ints into the two's-complement bit patterns the hardware expects."""
    return ((rgb & 0xFFFF) << 48) | ((z & 0xFFFF) << 32) | ((y & 0xFFFF) << 16) | (x & 0xFFFF)


def expected_offset(v, z):
    """What the hardware should compute for one axis: v * table[d >> 4] >> 16."""
    table = [int(line, 16) for line in RECIP_FILE.read_text().split()]
    entry = table[(z + VIEW_DIST) >> DIST_IDX_SHIFT]
    return (v * entry) >> RECIP_SHIFT


async def setup(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.in_valid.value, dut.in_last.value, dut.in_data.value, dut.rst.value = 0, 0, 0, 1
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst.value = 0


async def run_points(dut, pts):
    """Send (x, y, z, color) points back to back; return [(sx, sy, depth, rgb, last)],
    the cycle each valid output came out, and the cycle out_last was seen."""
    out, when, last_at = [], [], None
    for k in range(len(pts) + LATENCY + 2):
        if k < len(pts):
            x, y, z, c = pts[k]
            dut.in_data.value = pack_point(x, y, z, c)
            dut.in_valid.value = 1
            dut.in_last.value = int(k == len(pts) - 1)
        else:
            dut.in_valid.value = dut.in_last.value = 0
        await FallingEdge(dut.clk)
        if dut.out_valid.value:
            out.append((dut.sx.value.to_signed(), dut.sy.value.to_signed(), dut.depth.value.to_signed(),
                        int(dut.rgb.value), int(dut.out_last.value)))
            when.append(k)
        if dut.out_last.value:
            last_at = k
    return out, when, last_at


@cocotb.test()
async def test_centre_and_offsets(dut):
    """Origin lands at the screen centre; x right and y down match the table maths."""
    await setup(dut)
    pts = [(0, 0, 0, 0x1111), (1600, 0, 0, 0x2222), (0, 1600, 0, 0x3333), (-1600, -800, 800, 0x4444)]
    out, _, _ = await run_points(dut, pts)
    assert len(out) == 4, f"expected 4 points out, got {len(out)}"
    assert out[0][:2] == (SCREEN_W // 2, SCREEN_H // 2), f"origin went to {out[0][:2]}"
    for (x, y, z, c), (sx, sy, depth, rgb, _) in zip(pts, out):
        assert sx == SCREEN_W // 2 + expected_offset(x, z), f"x={x} z={z}: sx={sx}"
        assert sy == SCREEN_H // 2 + expected_offset(y, z), f"y={y} z={z}: sy={sy}"
        assert depth == z and rgb == c, "depth or rgb not carried with its point"
    assert out[2][1] > SCREEN_H // 2, "positive y should go down the screen"


@cocotb.test()
async def test_nearer_is_bigger(dut):
    """The same x lands further from the centre when the point is nearer the eye."""
    await setup(dut)
    out, _, _ = await run_points(dut, [(1600, 0, 1600, 0), (1600, 0, 0, 0), (1600, 0, -1600, 0)])
    far, mid, near = (o[0] - SCREEN_W // 2 for o in out)
    assert 0 < far < mid < near, f"offsets far/mid/near = {far}/{mid}/{near}"


@cocotb.test()
async def test_dropped_points(dut):
    """Behind the eye, too close, past the table and wrapping off screen are all dropped,
    and out_last still comes out after a dropped last point."""
    await setup(dut)
    pts = [(0, 0, -7000, 0),                         # behind the eye
           (0, 0, -VIEW_DIST + 16 * 30, 0),          # table entry 0: too close
           (0, 0, 32767, 0),                         # past the end of the table
           (-32768, 0, -VIEW_DIST + 16 * 63, 0)]     # first usable entry, but x so large it would wrap
    out, _, last_at = await run_points(dut, pts)
    assert out == [], f"expected every point dropped, got {out}"
    assert last_at == len(pts) - 1 + LATENCY - 1, f"out_last at cycle {last_at}"


@cocotb.test()
async def test_four_cycle_delay(dut):
    """Outputs come LATENCY cycles after inputs; last only on the final point."""
    await setup(dut)
    out, when, _ = await run_points(dut, [(0, 0, 0, 0)] * 4)
    assert when == [k + LATENCY - 1 for k in range(4)], when # sampled at the falling edge after the capturing edge
    assert [o[4] for o in out] == [0, 0, 0, 1]


def project_runner():
    """Simulate project using the Python runner."""
    runner = get_runner(os.getenv("SIM", "icarus"))
    runner.build(
        sources=[proj_path / "project.sv", proj_path / "pipe.sv", ROM_FILE],
        hdl_toplevel="project",
        always=True,
        build_args=["-Wall"],
        parameters={'RECIP_FILE': f'"{RECIP_FILE}"'},
        timescale=('1ns', '1ps'),
        waves=True
    )
    runner.test(hdl_toplevel="project", test_module=test_file, waves=True)


if __name__ == "__main__":
    project_runner()