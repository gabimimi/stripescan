import cocotb
import os
import sys
import random
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, ClockCycles, Timer, ReadOnly
from cocotb_tools.runner import get_runner

test_file = Path(__file__).stem

H_RES, V_RES = 16, 12
ROW_STRIDE = 3
WORDS_PER_ROW = H_RES // 8
KEPT_ROWS = (V_RES + ROW_STRIDE - 1) // ROW_STRIDE


def off_pixel(row, col):
    return ((row & 0xFF) << 8) | (col & 0xFF)


async def cyc(dut, n=1):
    await ClockCycles(dut.clk, n)


async def play_pixels(dut, gap=2):
    for v in range(V_RES):
        for h in range(H_RES):
            await FallingEdge(dut.clk)
            dut.pixel_valid.value = 1
            dut.pixel_h.value = h
            dut.pixel_v.value = v
            dut.pixel_rgb.value = off_pixel(v, h)
            await FallingEdge(dut.clk)
            dut.pixel_valid.value = 0
            await cyc(dut, gap)
        await cyc(dut, 40)


async def fake_arbiter(dut, mem, stall_prob=0.3, latency=6):
    """Stands in for Issa's memory_arbiter laser ports"""
    waddr = 0
    while True:
        await FallingEdge(dut.clk)
        dut.wr_ready.value = 0 if random.random() < stall_prob else 1
        dut.rd_req_ready.value = 1
        dut.rd_valid.value = 0
        await ReadOnly()
        if int(dut.wr_valid.value) and int(dut.wr_ready.value):
            mem[waddr] = int(dut.wr_data.value)
            waddr = 0 if int(dut.wr_last.value) else waddr + 1
        if int(dut.rd_req_valid.value):
            addr = int(dut.rd_addr.value)
            ln = int(dut.rd_len.value)
            await RisingEdge(dut.clk)
            await FallingEdge(dut.clk)
            dut.rd_req_ready.value = 0
            await cyc(dut, latency)
            for i in range(ln):
                while True:
                    await FallingEdge(dut.clk)
                    if not int(dut.rd_almost_full.value):
                        break
                dut.rd_valid.value = 1
                dut.rd_data.value = mem.get(addr + i, 0)
                dut.rd_last.value = 1 if i == ln - 1 else 0
                await FallingEdge(dut.clk)
                dut.rd_valid.value = 0
                dut.rd_last.value = 0
            continue
        await RisingEdge(dut.clk)


async def watch_r_off(dut, got):
    while True:
        await RisingEdge(dut.clk)
        await ReadOnly()
        if int(dut.r_off_valid.value):
            got.append((int(dut.pixel_v.value), int(dut.pixel_h.value), int(dut.r_off.value)))


@cocotb.test()
async def test_diff(dut):
    dut._log.info("Starting off_frame_diff test...")
    random.seed(3)
    for s in ("laser_on", "capturing", "pixel_valid", "pixel_h", "pixel_v", "pixel_rgb",
              "wr_ready", "rd_req_ready", "rd_data", "rd_valid", "rd_last", "col_lookup"):
        getattr(dut, s).value = 0
    dut.rst.value = 1
    cocotb.start_soon(Clock(dut.clk, 5, unit="ns").start())
    await cyc(dut, 5)
    await FallingEdge(dut.clk)
    dut.rst.value = 0

    mem = {}
    cocotb.start_soon(fake_arbiter(dut, mem))

    # ---- OFF frame: kept rows should land in mem, packed 8 per word
    dut._log.info("OFF frame: store")
    dut.laser_on.value = 0
    dut.capturing.value = 1
    await cyc(dut, 2)
    await play_pixels(dut)
    dut.capturing.value = 0
    await cyc(dut, 20)

    exp_mem = {}
    for slot in range(KEPT_ROWS):
        row = slot * ROW_STRIDE
        for w in range(WORDS_PER_ROW):
            word = 0
            for k in range(8):
                word |= off_pixel(row, w * 8 + k) << (16 * k)
            exp_mem[slot * WORDS_PER_ROW + w] = word
    assert mem == exp_mem, f"\nmem {mem}\nexp {exp_mem}"
    dut._log.info(f"  {len(mem)} words stored, all correct")

    # ---- ON frame: r_off must be the red of the same pixel in the off frame
    dut._log.info("ON frame: read back")
    got = []
    cocotb.start_soon(watch_r_off(dut, got))
    dut.laser_on.value = 1
    dut.capturing.value = 1
    await cyc(dut, 60)
    await play_pixels(dut)
    await cyc(dut, 10)

    exp = [(v, h, off_pixel(v, h) >> 11) for v in range(0, V_RES, ROW_STRIDE) for h in range(H_RES)]
    assert got == exp, f"\ngot {got}\nexp {exp}"
    dut._log.info(f"  {len(got)} off-frame reds matched on {KEPT_ROWS} kept rows")

    await FallingEdge(dut.clk)
    dut.col_lookup.value = 5
    await cyc(dut, 2)
    await ReadOnly()
    assert int(dut.rgb_off.value) == off_pixel(9, 5), hex(int(dut.rgb_off.value))
    dut._log.info(f"  rgb_off(row 9, col 5) = 0x{int(dut.rgb_off.value):04x}")
    await FallingEdge(dut.clk)
    dut.capturing.value = 0

    dut._log.info("OFF FRAME DIFF TEST PASSED!")


def is_runner():
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent.parent
    sys.path.append(str(proj_path / "sim" / "camera"))
    runner = get_runner(sim)
    runner.build(sources=[proj_path / "hdl" / "gabi" / "off_frame_diff.sv"], hdl_toplevel="off_frame_diff",
                 always=True, build_args=["-Wall", "-g2012"],
                 parameters={"H_RES": H_RES, "V_RES": V_RES, "ROW_STRIDE": ROW_STRIDE},
                 timescale=("1ns", "1ps"), build_dir=proj_path / "sim" / "sim_build" / "off_frame_diff", waves=True)
    runner.test(hdl_toplevel="off_frame_diff", test_module=test_file, waves=True)


if __name__ == "__main__":
    is_runner()