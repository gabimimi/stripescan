import cocotb
import os
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py", "")

NUM_STRIPS, STRIP_ROWS = 24, 30
DRAW_CYCLES, WRITE_CYCLES = 5, 4 # how long the fake depth_test / strip_writer take
BIN_CYCLES = 7 # how long the fake bin_writer takes for pass 1
POINT_BLOCK, BIN_BLOCK_BASE = 0, 8
BLOCK_SHIFT = 17


def fake_bin_words(strip):
    """A different length for every bin, so a wrong strip_index shows up."""
    return strip + 1


async def responders(dut):
    """Answer read_start with bin_done (pass 1) or draw_done (pass 2), write_start with
    write_done a few cycles later, and give each bin's length."""
    draw_t = write_t = bin_t = None
    while True:
        await FallingEdge(dut.clk)
        dut.draw_done.value = int(draw_t == 0)
        dut.write_done.value = int(write_t == 0)
        dut.bin_done.value = int(bin_t == 0)
        dut.bin_words.value = fake_bin_words(int(dut.strip_index.value))
        draw_t = None if draw_t in (None, 0) else draw_t - 1
        write_t = None if write_t in (None, 0) else write_t - 1
        bin_t = None if bin_t in (None, 0) else bin_t - 1
        if dut.read_start.value and dut.binning.value:
            bin_t = BIN_CYCLES
        elif dut.read_start.value:
            draw_t = DRAW_CYCLES
        if dut.write_start.value:
            write_t = WRITE_CYCLES


async def run_frame(dut, words):
    """Reset, trigger one frame with 'words' point-list words, record the events.
    Returns a list of (event, strip_top) in order; a pass-1 read is recorded as "bin_read"."""
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.rst.value = 1
    dut.trigger.value = 0
    dut.draw_done.value = 0
    dut.write_done.value = 0
    dut.bin_done.value = 0
    dut.bin_words.value = 0
    dut.num_words.value = words
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst.value = 0
    cocotb.start_soon(responders(dut))
    dut.trigger.value = 1

    events = []
    for cycle in range(NUM_STRIPS * (DRAW_CYCLES + WRITE_CYCLES + 8) + BIN_CYCLES + 20):
        await FallingEdge(dut.clk)
        if cycle == 0:
            dut.trigger.value = 0
            dut.num_words.value = 999 # live count changes after the trigger: must be ignored
        for name in ("frame_start", "bin_start", "read_start", "write_start", "swap"):
            if getattr(dut, name).value:
                if name == "read_start" and dut.binning.value:
                    name = "bin_read"
                events.append((name, int(dut.strip_top.value)))
        if dut.read_start.value and dut.binning.value:
            assert int(dut.read_words.value) == words, "pass 1 must read the whole point list"
            assert int(dut.read_addr.value) == POINT_BLOCK << BLOCK_SHIFT, "pass 1 read from the wrong block"
        elif dut.read_start.value:
            strip = int(dut.strip_top.value) // STRIP_ROWS
            assert int(dut.read_words.value) == fake_bin_words(strip), f"strip {strip} read the wrong length"
            assert int(dut.read_addr.value) == (BIN_BLOCK_BASE + strip) << BLOCK_SHIFT, \
                f"strip {strip} read from the wrong bin"
    assert int(dut.busy.value) == 0, "not back in IDLE after the frame"
    return events


@cocotb.test()
async def test_frame(dut):
    """Pass 1 reads the point list into the bins, then 24 x (read bin, write) with
    strip_top = 0, 30, ... 690; one frame_start first, one swap last."""
    events = await run_frame(dut, 100)
    expected = [("frame_start", 0), ("bin_start", 0), ("bin_read", 0)]
    for s in range(NUM_STRIPS):
        expected += [("read_start", s * STRIP_ROWS), ("write_start", s * STRIP_ROWS)]
    expected += [("swap", (NUM_STRIPS - 1) * STRIP_ROWS)]
    assert events == expected, f"wrong sequence: got {events[:6]} ... ({len(events)} events, expected {len(expected)})"


@cocotb.test()
async def test_zero_words(dut):
    """No points: no binning and no reads, but all 24 strips are still written (screen clears), then swap."""
    events = await run_frame(dut, 0)
    names = [e for e, _ in events]
    assert names.count("read_start") == 0 and names.count("bin_read") == 0, "read started with no points"
    assert names.count("bin_start") == 0, "pass 1 ran with no points"
    assert names.count("write_start") == NUM_STRIPS, "not every strip written"
    assert names[0] == "frame_start" and names[-1] == "swap"


def render_ctrl_runner():
    """Simulate render_ctrl using the Python runner."""
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent
    runner = get_runner(sim)
    runner.build(
        sources=[proj_path / "render_ctrl.sv"],
        hdl_toplevel="render_ctrl",
        always=True,
        build_args=["-Wall"],
        timescale=('1ns', '1ps'),
        waves=True
    )
    runner.test(hdl_toplevel="render_ctrl", test_module=test_file, waves=True)


if __name__ == "__main__":
    render_ctrl_runner()