from pathlib import Path
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, ClockCycles


async def setup(dut):
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    dut.in_valid.value, dut.in_last.value, dut.sx.value, dut.sy.value, dut.rgb.value = 0, 0, 0, 0, 0
    dut.rst.value = 1
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst.value = 0


async def send(dut, pts):
    """Send (sx, sy, last) back to back; return per-cycle (wr_en, wr_addr, wr_data, done)."""
    seen = []
    for k in range(len(pts) + 3):
        if k < len(pts):
            sx, sy, last = pts[k]
            dut.sx.value, dut.sy.value, dut.rgb.value = sx, sy, 0x100 + k
            dut.in_valid.value, dut.in_last.value = 1, last
        else:
            dut.in_valid.value = dut.in_last.value = 0
        await FallingEdge(dut.clk)
        seen.append((int(dut.wr_en.value), int(dut.wr_addr.value), int(dut.wr_data.value), int(dut.done.value)))
    return seen


@cocotb.test()
async def test_clip_table(dut):
    """On-screen points write sy*320+sx; off-screen points never write."""
    await setup(dut)
    pts = [(160, 90, 0), (0, 0, 0), (319, 179, 0), (-1, 90, 0), (320, 90, 0),
           (160, -1, 0), (160, 180, 0), (-2912, 3000, 0)]
    seen = await send(dut, pts)
    for k, (sx, sy, _) in enumerate(pts):
        en, addr, data, _ = seen[k]
        if 0 <= sx < 320 and 0 <= sy < 180:
            assert en and addr == sy * 320 + sx and data == 0x100 + k, f"({sx},{sy}) -> {seen[k]}"
        else:
            assert not en, f"off-screen ({sx},{sy}) was written"
    assert seen[2][1] == 57599, "bottom-right corner address"
    assert not any(s[0] for s in seen[len(pts):]), "wr_en stayed high after the last point"


@cocotb.test()
async def test_done_with_clipped_last(dut):
    """done fires once even when the last point is off-screen."""
    await setup(dut)
    seen = await send(dut, [(10, 10, 0), (-50, -50, 1)])
    assert [s[3] for s in seen] == [0, 1, 0, 0, 0], [s[3] for s in seen]


if __name__ == "__main__":
    try:
        from cocotb_tools.runner import get_runner
    except ImportError:
        from cocotb.runner import get_runner
    here = Path(__file__).resolve().parent
    r = get_runner("icarus")
    r.build(sources=[here.parent / "hdl" / "clip_draw.sv"], hdl_toplevel="clip_draw",
            always=True, build_args=["-g2012"], build_dir=str(here / "sim_build_cd"))
    r.test(hdl_toplevel="clip_draw", test_module="test_clip_draw", test_dir=here,
           build_dir=str(here / "sim_build_cd"))