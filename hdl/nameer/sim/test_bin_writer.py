import os
import random
from pathlib import Path
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, ClockCycles, ReadOnly
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py", "")

NUM_BINS, BIN_BLOCK_BASE = 24, 8
BLOCK_SHIFT = 17


class FakeArbiter:
    """Accepts renderer writes into a dict, with wr_ready high a given fraction of cycles.
    write_finished toggles finish_delay cycles after a write with wr_last is accepted."""

    def __init__(self, dut, ready_chance=1.0, finish_delay=5):
        self.dut, self.ready_chance, self.finish_delay = dut, ready_chance, finish_delay
        self.mem, self.writes, self.finish_toggles = {}, [], 0
        dut.wr_ready.value = 0
        dut.write_finished.value = 0
        cocotb.start_soon(self.run())

    async def finish_later(self):
        await ClockCycles(self.dut.clk, self.finish_delay)
        await FallingEdge(self.dut.clk)
        self.dut.write_finished.value = 1 - int(self.dut.write_finished.value)
        self.finish_toggles += 1

    async def run(self):
        while True:
            await FallingEdge(self.dut.clk)
            self.dut.wr_ready.value = int(random.random() < self.ready_chance)
            await ReadOnly()
            if self.dut.wr_valid.value and self.dut.wr_ready.value:
                addr, last = int(self.dut.wr_addr.value), int(self.dut.wr_last.value)
                self.mem[addr] = int(self.dut.wr_data.value)
                self.writes.append((addr, last))
                if last:
                    cocotb.start_soon(self.finish_later())

    def bin_points(self, b, words):
        """Points read back from bin b in reader order (low half first), empty halves skipped."""
        pts = []
        for w in range(words):
            word = self.mem.get(((BIN_BLOCK_BASE + b) << BLOCK_SHIFT) | w, None)
            assert word is not None, f"bin {b} word {w} was never written"
            for half in (word & (2**64 - 1), word >> 64):
                if half:
                    pts.append(half)
        return pts


async def setup(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.push.value, dut.entry_is_point.value, dut.entry_is_last.value = 0, 0, 0
    dut.entry_point.value, dut.bin_lo.value, dut.bin_hi.value = 0, 0, 0
    dut.start.value, dut.strip_index.value = 0, 0
    dut.rst.value = 1
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst.value = 0


async def run_frame(dut, entries, push_chance=1.0, timeout=20000):
    """Pulse start, push (point, lo, hi) entries plus a last marker, respecting almost_full
    with a few cycles of delay like the real pipeline. Return whether almost_full was ever high."""
    dut.start.value = 1
    await FallingEdge(dut.clk)
    dut.start.value = 0
    queue = [(p, lo, hi, 1, 0) for p, lo, hi in entries] + [(0, 0, 0, 0, 1)]
    af_history = [0] * 6         
    cycle, saw_almost_full = 0, False
    while cycle < timeout:
        held = af_history[0]
        if queue and not held and random.random() < push_chance:
            p, lo, hi, is_point, is_last = queue.pop(0)
            dut.entry_point.value, dut.bin_lo.value, dut.bin_hi.value = p, lo, hi
            dut.entry_is_point.value, dut.entry_is_last.value, dut.push.value = is_point, is_last, 1
        else:
            dut.push.value = 0
        await FallingEdge(dut.clk)
        af_history = af_history[1:] + [int(dut.almost_full.value)]
        saw_almost_full |= bool(af_history[-1])
        if dut.done.value:
            return saw_almost_full
        cycle += 1
    raise AssertionError("done never pulsed")


async def bin_lengths(dut):
    lengths = []
    for b in range(NUM_BINS):
        dut.strip_index.value = b
        await ReadOnly()
        lengths.append(int(dut.bin_words.value))
        await FallingEdge(dut.clk)
    return lengths


def expected_bins(entries):
    bins = [[] for _ in range(NUM_BINS)]
    for p, lo, hi in entries:
        bins[lo].append(p)
        if hi != lo:
            bins[hi].append(p)
    return bins


async def check_frame(dut, arb, entries):
    lengths = await bin_lengths(dut)
    want = expected_bins(entries)
    for b in range(NUM_BINS):
        assert arb.bin_points(b, lengths[b]) == want[b], f"bin {b} holds the wrong points"
        assert lengths[b] == len(want[b]) // 2 + 1, f"bin {b}: {lengths[b]} words for {len(want[b])} points"
    lasts = [last for _, last in arb.writes]
    assert lasts.count(1) == 1 and lasts[-1] == 1, "wr_last must be on the final write only"


def point(k):
    return random.getrandbits(63) | (1 << 63) | k # never all zeros


@cocotb.test()
async def test_basic(dut):
    """A few points, one bin each: packed two per word, in order, with a flush word per bin."""
    await setup(dut)
    arb = FakeArbiter(dut)
    entries = [(point(k), b, b) for k, b in enumerate([0, 0, 0, 5, 23, 5, 5, 5])]
    await run_frame(dut, entries)
    await check_frame(dut, arb, entries)


@cocotb.test()
async def test_edge_points_in_both_bins(dut):
    """An entry with bin_lo != bin_hi lands in both bins."""
    await setup(dut)
    arb = FakeArbiter(dut)
    entries = [(point(k), lo, hi) for k, (lo, hi) in enumerate([(0, 1), (0, 1), (1, 1), (3, 4), (22, 23)])]
    await run_frame(dut, entries)
    await check_frame(dut, arb, entries)


@cocotb.test()
async def test_empty_frame(dut):
    """Only a last marker: every bin gets one all-zero flush word."""
    await setup(dut)
    arb = FakeArbiter(dut)
    await run_frame(dut, [])
    assert await bin_lengths(dut) == [1] * NUM_BINS
    assert all(v == 0 for v in arb.mem.values()) and len(arb.mem) == NUM_BINS


@cocotb.test()
async def test_done_waits_for_finish(dut):
    """done only pulses after write_finished toggles, not when the last write is accepted."""
    await setup(dut)
    arb = FakeArbiter(dut, finish_delay=40)
    await run_frame(dut, [(point(1), 2, 2)])
    assert arb.finish_toggles == 1, "done pulsed before write_finished toggled"


@cocotb.test()
async def test_random_stalls(dut):
    """Many points with random bins, a slow arbiter and bursty input: nothing lost."""
    await setup(dut)
    arb = FakeArbiter(dut, ready_chance=0.2)
    entries = []
    for k in range(600):
        lo = random.randrange(NUM_BINS)
        hi = lo + 1 if (lo < NUM_BINS - 1 and random.random() < 0.1) else lo
        entries.append((point(k), lo, hi))
    saw_almost_full = await run_frame(dut, entries, push_chance=0.7, timeout=100000)
    assert saw_almost_full, "the FIFO never filled, so back-pressure was not exercised"
    await check_frame(dut, arb, entries)


@cocotb.test()
async def test_start_clears(dut):
    """A second frame starts from empty bins."""
    await setup(dut)
    arb = FakeArbiter(dut)
    await run_frame(dut, [(point(k), 7, 7) for k in range(5)])
    arb.mem.clear()
    arb.writes.clear()
    entries = [(point(k), 7, 7) for k in range(2)]
    await run_frame(dut, entries)
    await check_frame(dut, arb, entries)


def bin_writer_runner():
    """Simulate bin_writer using the Python runner."""
    proj_path = Path(__file__).resolve().parent.parent
    runner = get_runner(os.getenv("SIM", "icarus"))
    runner.build(
        sources=[proj_path / "bin_writer.sv", proj_path / "sync_fifo.sv"],
        hdl_toplevel="bin_writer",
        always=True,
        build_args=["-Wall"],
        parameters={},
        timescale=('1ns', '1ps'),
        waves=True
    )
    runner.test(hdl_toplevel="bin_writer", test_module=test_file, waves=True)


if __name__ == "__main__":
    bin_writer_runner()