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

CYCLES_PER_WORD = 6   # the arbiter gives the renderer one read slot every 6 cycles


def make_point(i):
    """A non-zero test point: rgb = 0x1234, y = i + 5, x = i + 1 (z = 0)."""
    return (0x1234 << 48) | ((i + 5) << 16) | (i + 1)


def pack_words(points):
    """Two points per 128-bit word, first point in the low half; an odd count leaves a zero slot."""
    words = []
    for k in range(0, len(points), 2):
        low = points[k]
        high = points[k + 1] if k + 1 < len(points) else 0
        words.append((high << 64) | low)
    return words


async def fake_arbiter(dut, words, requests):
    """Accept one read request, then deliver one word every CYCLES_PER_WORD cycles
    through a first-word-fall-through FIFO (resp_valid = not empty, resp_ready pops)."""
    fifo, to_send, count = [], [], 0
    dut.req_ready.value = 1
    while True:
        await FallingEdge(dut.clk)
        if dut.req_valid.value and dut.req_ready.value:
            requests.append((int(dut.req_addr.value), int(dut.req_len.value)))
            to_send = list(words[:int(dut.req_len.value)])
        popped = bool(fifo) and bool(dut.resp_ready.value)
        await RisingEdge(dut.clk)
        if popped:
            fifo.pop(0)
        if to_send:
            count += 1
            if count % CYCLES_PER_WORD == 0:
                fifo.append(to_send.pop(0))
        dut.resp_valid.value = 1 if fifo else 0
        dut.resp_data.value = fifo[0] if fifo else 0


async def read_points(dut, num_points):
    """Reset, start point_reader on a list of num_points, and collect what comes out."""
    points = [make_point(i) for i in range(num_points)]
    words = pack_words(points)
    requests = []

    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.rst.value = 1
    dut.start.value = 0
    dut.req_ready.value = 0
    dut.resp_valid.value = 0
    dut.resp_data.value = 0
    dut.read_addr.value = 0
    dut.hold.value = 0.
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst.value = 0
    cocotb.start_soon(fake_arbiter(dut, words, requests))

    dut.start.value = 1
    dut.num_words.value = len(words)
    await FallingEdge(dut.clk)
    dut.start.value = 0

    received, last_beats = [], []
    for _ in range(len(words) * (CYCLES_PER_WORD + 4) + 20):
        await FallingEdge(dut.clk)
        if dut.out_valid.value:
            received.append(int(dut.out_data.value))
        if dut.out_last.value:
            last_beats.append(int(dut.out_valid.value))
    dut._log.info(f"{num_points} points, {len(words)} words: request {requests}, "
                  f"received {len(received)} points, last beat valid = {last_beats}")
    return points, received, last_beats, requests, len(words)


@cocotb.test()
async def test_even(dut):
    """6 points (3 full words): one request, every point in order, last on a real point"""
    points, received, last_beats, requests, num_words = await read_points(dut, 6)
    assert requests == [(0, num_words)], "wrong read request"
    assert received == points, "points missing or out of order"
    assert last_beats == [1], "out_last not exactly once, on a valid point"
    assert int(dut.busy.value) == 0, "still busy after the last word"


@cocotb.test()
async def test_odd(dut):
    """7 points (last word half empty): empty slot not output, out_last on the empty beat"""
    points, received, last_beats, requests, num_words = await read_points(dut, 7)
    assert requests == [(0, num_words)], "wrong read request"
    assert received == points, "points missing, out of order, or a ghost point from the empty slot"
    assert last_beats == [0], "out_last not exactly once, on the empty final beat"
    assert int(dut.busy.value) == 0, "still busy after the last word"


def point_reader_runner():
    """Simulate point_reader using the Python runner."""
    hdl_toplevel_lang = os.getenv("HDL_TOPLEVEL_LANG", "verilog")
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent
    sys.path.append(str(proj_path / "sim" / "model"))
    sources = [proj_path / "point_reader.sv"]
    build_test_args = ["-Wall"]
    parameters = {}
    sys.path.append(str(proj_path / "sim"))
    hdl_toplevel = "point_reader"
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
    point_reader_runner()