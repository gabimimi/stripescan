import cocotb
import os
import sys
import logging
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge
from cocotb.utils import get_sim_time as gst
from cocotb_tools.runner import get_runner
from test_helpers import signed16
test_file = os.path.basename(__file__).replace(".py", "")

ONE = 16384  # 1.0 in Q1.14


def pack(z, y, x):
    """Build in_data = {rgb, z, y, x} (rgb left 0). Masking to 16 bits turns negative
    Python ints into the two's-complement bit patterns the hardware expects."""
    return ((z & 0xFFFF) << 32) | ((y & 0xFFFF) << 16) | (x & 0xFFFF)




async def rotate(dut, sin_a, cos_a, x, y, z):
    """Send one point, wait 2 cycles, return the rotated (x, y, z)."""
    dut.sin_a.value = sin_a
    dut.cos_a.value = cos_a
    dut.in_data.value = pack(z, y, x)
    dut.in_valid.value = 1
    await FallingEdge(dut.clk)
    dut.in_valid.value = 0
    await FallingEdge(dut.clk)
    assert dut.out_valid.value == 1, "out_valid not high 2 cycles later"
    out = int(dut.out_data.value)
    result = (signed16(out & 0xFFFF), signed16((out >> 16) & 0xFFFF), signed16((out >> 32) & 0xFFFF))
    dut._log.info(f"sin = {sin_a}, cos = {cos_a}: ({x}, {y}, {z}) -> {result}")
    return result


@cocotb.test()
async def test_a(dut):
    """rotate_y: 0, 90, 180 degrees and a negative point"""
    dut._log.info("Starting...")
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut._log.info("Holding reset...")
    dut.rst.value = 1
    dut.in_valid.value = 0
    dut.in_last.value = 0
    await ClockCycles(dut.clk, 2)
    await FallingEdge(dut.clk)
    dut.rst.value = 0

    assert await rotate(dut, 0, ONE, 100, 20, 50) == (100, 20, 50)      # 0 deg: unchanged
    assert await rotate(dut, ONE, 0, 100, 20, 50) == (50, 20, -100)     # 90 deg: (x, z) -> (z, -x)
    assert await rotate(dut, 0, -ONE, 100, 20, 50) == (-100, 20, -50)   # 180 deg: x, z flip
    assert await rotate(dut, ONE, 0, -80, 5, -40) == (-40, 5, 80)       # 90 deg, negative point


def rotate_y_runner():
    """Simulate rotate_y using the Python runner"""
    hdl_toplevel_lang = os.getenv("HDL_TOPLEVEL_LANG", "verilog")
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent
    sys.path.append(str(proj_path / "sim" / "model"))
    sources = [proj_path / "pipe.sv", proj_path / "rotate_y.sv"]
    build_test_args = ["-Wall"]
    parameters = {}
    sys.path.append(str(proj_path / "sim"))
    hdl_toplevel = "rotate_y"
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
    rotate_y_runner()