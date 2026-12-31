import cocotb
import os
import sys
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, ClockCycles, Timer, ReadOnly
from cocotb_tools.runner import get_runner

test_file = Path(__file__).stem

V_RES = 8          # tiny frame
ROW_STRIDE = 3     # keep rows 0, 3, 6
SKIP_FRAMES = 1


async def frame_start(dut):
    """First pixel of a frame: h = 0, v = 0."""
    await FallingEdge(dut.clk)
    dut.pixel_valid.value = 1
    dut.pixel_h_count.value = 0
    dut.pixel_v_count.value = 0
    await FallingEdge(dut.clk)
    dut.pixel_valid.value = 0


async def row_result(dut, row, found, col_q, last):
    """One row_valid pulse like stripe_detect would make."""
    await FallingEdge(dut.clk)
    dut.row_valid.value = 1
    dut.row_index.value = row
    dut.found.value = found
    dut.col_q.value = col_q
    dut.frame_done.value = last
    await FallingEdge(dut.clk)
    dut.row_valid.value = 0
    dut.frame_done.value = 0
    await ClockCycles(dut.clk, 5)


async def play_frame(dut, tag):
    """A whole frame: start, then one result per row. col_q encodes the
    frame tag and row so the test can see which frame a row came from."""
    await frame_start(dut)
    await ClockCycles(dut.clk, 20)
    for r in range(V_RES):
        found = 0 if r == 4 else 1          # row 4 has no stripe
        await row_result(dut, r, found, tag * 1000 + r, last=(r == V_RES - 1))
    await ClockCycles(dut.clk, 50)          # vertical blanking


async def send_ticket(dut, profile, angle, laser):
    await FallingEdge(dut.clk)
    dut.arm_valid.value = 1
    dut.arm_profile_id.value = profile
    dut.arm_laser_on.value = laser
    # wait for a rising edge where arm_ready is 1: that's the handshake
    while True:
        await ReadOnly()
        ready = int(dut.arm_ready.value)
        await RisingEdge(dut.clk)
        if ready:
            break
    await FallingEdge(dut.clk)
    dut.arm_valid.value = 0


async def collect(dut, rows, ends):
    while True:
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        if int(dut.cap_row_valid.value) == 1:
            rows.append((int(dut.cap_row_index.value),
                         int(dut.cap_col_q.value)))
            assert int(dut.cap_frame_end.value) == 0, "row and end in the same cycle"
        if int(dut.cap_frame_end.value) == 1:
            ends.append((int(dut.cap_ok.value), len(rows)))


@cocotb.test()
async def test_capture(dut):
    dut._log.info("Starting capture_ctrl test...")

    dut.rst.value = 1
    dut.arm_valid.value = 0
    dut.arm_profile_id.value = 0
    dut.arm_laser_on.value = 0
    dut.pixel_valid.value = 0
    dut.pixel_h_count.value = 0
    dut.pixel_v_count.value = 0
    dut.row_valid.value = 0
    dut.row_index.value = 0
    dut.col_q.value = 0
    dut.found.value = 0
    dut.frame_done.value = 0

    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await ClockCycles(dut.clk, 5)
    await FallingEdge(dut.clk)
    dut.rst.value = 0

    rows, ends = [], []
    cocotb.start_soon(collect(dut, rows, ends))

    # 1. no ticket: a frame goes by, nothing comes out
    dut._log.info("TEST 1: frame with no ticket")
    await play_frame(dut, tag=1)
    assert rows == [] and ends == [], f"leaked: {rows} {ends}"

    # 2. ticket, then frame 2 (skipped) and frame 3 (captured)
    dut._log.info("TEST 2: ticket -> skip one frame -> capture the next")
    await send_ticket(dut, profile=5, angle=200, laser=1)
    assert int(dut.profile_id.value) == 5
    assert int(dut.laser_on.value) == 1
    assert int(dut.arm_ready.value) == 0, "should be busy after accepting a ticket"

    await play_frame(dut, tag=2)       # skipped
    assert rows == [], f"rows leaked from the skipped frame: {rows}"
    await play_frame(dut, tag=3)       # captured

    dut._log.info(f"  rows out: {rows}")
    dut._log.info(f"  ends out: {ends}")
    expected_rows = [(r, 3000 + r) for r in range(0, V_RES, ROW_STRIDE)]
    assert rows == expected_rows, f"got {rows}, expected {expected_rows}"
    assert ends == [(1, len(expected_rows))], f"ends: {ends}"
    assert int(dut.arm_ready.value) == 1, "should be idle again"

    # 3. another frame with no ticket: still nothing
    dut._log.info("TEST 3: frame after capture, no ticket")
    n = len(rows)
    await play_frame(dut, tag=4)
    assert len(rows) == n and len(ends) == 1

    # 4. a new frame starting mid-capture is an error (ok = 0)
    dut._log.info("TEST 4: frame start during capture -> ok = 0")
    await send_ticket(dut, profile=7, angle=280, laser=1)
    await play_frame(dut, tag=5)                     # skipped
    await frame_start(dut)                           # captured frame begins
    await ClockCycles(dut.clk, 10)
    await row_result(dut, 0, 1, 6000, last=0)        # one kept row
    await frame_start(dut)                           # ...then a new frame, too early
    await ClockCycles(dut.clk, 5)
    assert rows[-1] == (0, 6000)
    assert ends[-1] == (0, n + 1), f"early-frame end: {ends[-1]}"
    assert int(dut.arm_ready.value) == 1

    dut._log.info("CAPTURE CTRL TEST PASSED!")


def is_runner():
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent.parent
    sys.path.append(str(proj_path / "sim" / "camera"))

    sources = [proj_path / "hdl" / "gabi" / "capture_ctrl.sv"]

    runner = get_runner(sim)
    runner.build(
        sources=sources,
        hdl_toplevel="capture_ctrl",
        always=True,
        build_args=["-Wall", "-g2012"],
        parameters={"ROW_STRIDE": ROW_STRIDE, "SKIP_FRAMES": SKIP_FRAMES},
        timescale=("1ns", "1ps"),
        build_dir=proj_path / "sim" / "sim_build" / "capture_ctrl",
        waves=True
    )
    runner.test(hdl_toplevel="capture_ctrl", test_module=test_file, waves=True)


if __name__ == "__main__":
    is_runner()
