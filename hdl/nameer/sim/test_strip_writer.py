import cocotb
import os
import sys
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, FallingEdge
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py", "")

# small strip so the test is short: 32 x 2 pixels = 4 words per row, 8 words in all
SCREEN_W, STRIP_ROWS = 32, 2
WORDS_PER_ROW = SCREEN_W // 8
STRIP_TOP, FB_BLOCK = 5, 1
BG_COLOR, DEPTH_FAR = 0x0000, -32768
CYCLES_PER_WORD = 6 # the arbiter takes one write every 6 cycles


async def fake_strip_buffer(dut, colours, cleared):
    """Port B: 2-cycle read latency, read-first (a clear in the same cycle returns the old colour)."""
    reads = [0, 0]
    while True:
        await RisingEdge(dut.clk)
        addr = int(dut.strip_addr.value)
        old = colours[addr]
        if dut.strip_clear_en.value == 1:
            colours[addr] = int(dut.strip_clear_color.value)
            cleared.add(addr)
        reads = [old, reads[0]]
        dut.strip_color.value = reads[1]


async def fake_arbiter(dut, words):
    """Accept a word every CYCLES_PER_WORD cycles. flips write_finished a few cycles after the last."""
    count = 0
    while True:
        await FallingEdge(dut.clk)
        count += 1
        dut.wr_ready.value = int(count % CYCLES_PER_WORD == 0)
        await RisingEdge(dut.clk)
        if dut.wr_valid.value == 1 and dut.wr_ready.value == 1:
            words.append((int(dut.wr_addr.value), int(dut.wr_data.value), int(dut.wr_last.value)))
            if dut.wr_last.value == 1:
                await ClockCycles(dut.clk, 4)
                dut.write_finished.value = 1 - int(dut.write_finished.value)


@cocotb.test()
async def test_a(dut):
    """One strip: every word has the right address and 8 pixels, last word flagged,
    done only after write_finished flips, and every pixel cleared afterwards."""
    colours = [k + 1 for k in range(SCREEN_W * STRIP_ROWS)]   # pixel k has colour k + 1
    expected_colours = list(colours)
    cleared, words = set(), []
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.rst.value = 1
    dut.start.value = 0
    dut.wr_ready.value = 0
    dut.write_finished.value = 0
    dut.strip_color.value = 0
    dut.strip_top.value = STRIP_TOP
    dut.fb_block.value = FB_BLOCK
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst.value = 0
    cocotb.start_soon(fake_strip_buffer(dut, colours, cleared))
    cocotb.start_soon(fake_arbiter(dut, words))

    dut.start.value = 1
    await FallingEdge(dut.clk)
    dut.start.value = 0
    done_seen_at = None
    for cycle in range(400):
        await FallingEdge(dut.clk)
        if dut.done.value == 1:
            done_seen_at = len(words)
            break
    dut._log.info(f"{len(words)} words written, done after {cycle} cycles")

    assert len(words) == WORDS_PER_ROW * STRIP_ROWS, "wrong number of words"
    for n, (addr, data, last) in enumerate(words):
        row, word_col = divmod(n, WORDS_PER_ROW)
        assert addr == (FB_BLOCK << 17) | ((STRIP_TOP + row) * WORDS_PER_ROW + word_col), f"word {n}: wrong address"
        pixels = [(data >> (16 * k)) & 0xFFFF for k in range(8)]
        first = row * SCREEN_W + word_col * 8
        assert pixels == expected_colours[first:first + 8], f"word {n}: wrong pixels {pixels}"
        assert last == int(n == len(words) - 1), f"word {n}: wr_last wrong"
    assert done_seen_at is not None, "done never pulsed (write_finished toggle not seen?)"
    assert cleared == set(range(SCREEN_W * STRIP_ROWS)), "not every pixel was cleared"
    assert all(c == BG_COLOR for c in colours), "strip buffer not back to the background colour"
    assert int(dut.busy.value) == 0, "still busy after done"


def strip_writer_runner():
    """Simulate strip_writer using the Python runner."""
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent
    sources = [proj_path / "pipe.sv", proj_path / "strip_writer.sv"]
    runner = get_runner(sim)
    runner.build(
        sources=sources,
        hdl_toplevel="strip_writer",
        always=True,
        build_args=["-Wall"],
        parameters={'SCREEN_W': SCREEN_W, 'STRIP_ROWS': STRIP_ROWS},
        timescale=('1ns', '1ps'),
        waves=True
    )
    runner.test(hdl_toplevel="strip_writer", test_module=test_file, waves=True)


if __name__ == "__main__":
    strip_writer_runner()