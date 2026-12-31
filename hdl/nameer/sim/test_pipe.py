import cocotb
import os
import sys
import logging
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge
from cocotb.utils import get_sim_time as gst
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py", "")

STAGES = 2


@cocotb.test()
async def test_a(dut):
    """pipe (WIDTH=8, STAGES=2): each value comes out 2 cycles later. reset clears it"""
    dut._log.info("Starting...")
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut._log.info("Holding reset...")
    dut.rst.value = 1
    dut.d_in.value = 0
    await ClockCycles(dut.clk, 2)
    await FallingEdge(dut.clk)
    dut.rst.value = 0

    seen = []
    for value in [10, 20, 30, 40, 0, 0]:
        dut.d_in.value = value
        await FallingEdge(dut.clk)
        seen.append(int(dut.d_out.value))
        dut._log.info(f"d_in = {value}, d_out = {seen[-1]}")
    # each value appears STAGES - 1 samples later
    assert seen == [0, 10, 20, 30, 40, 0], f"got {seen}"

    dut._log.info("Checking reset...")
    dut.rst.value = 1
    await FallingEdge(dut.clk)
    assert int(dut.d_out.value) == 0, "reset did not clear the output"


def pipe_runner():
    """Simulate pipe using the Python runner"""
    hdl_toplevel_lang = os.getenv("HDL_TOPLEVEL_LANG", "verilog")
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent
    sys.path.append(str(proj_path / "sim" / "model"))
    sources = [proj_path / "pipe.sv"]
    build_test_args = ["-Wall"]
    parameters = {'WIDTH': 8, 'STAGES': STAGES}
    sys.path.append(str(proj_path / "sim"))
    hdl_toplevel = "pipe"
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
    pipe_runner()