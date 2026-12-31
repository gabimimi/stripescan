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

proj_path = Path(__file__).resolve().parent.parent
SINCOS_PATH = proj_path / "data" / "sincos.mem"
STEP_CYCLES = 4 # CLK_FREQ_HZ = 1000, STEP_TIME_MS = 4 

def rom_entry(angle):
    """Expected (sin, cos) for an angle, read from the same file the ROM loads."""
    word = int(open(SINCOS_PATH).read().split()[angle], 16)
    return signed16(word >> 16), signed16(word & 0xFFFF)


def sin_cos(dut):
    return signed16(int(dut.sin_a.value)), signed16(int(dut.cos_a.value))


async def hold_button(dut, button, steps):
    """Hold a button for exactly 'steps' angle steps."""
    button.value = 1
    await ClockCycles(dut.clk, steps * STEP_CYCLES, rising=False)
    button.value = 0


async def new_frame(dut):
    """Pulse frame_start, then wait for the ROM read."""
    dut.frame_start.value = 1
    await FallingEdge(dut.clk)
    dut.frame_start.value = 0
    await FallingEdge(dut.clk)


@cocotb.test()
async def test_a(dut):
    """view_ctrl: reset, stepping, per-frame latch, wrap-around"""
    dut._log.info("Starting...")
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut._log.info("Holding reset...")
    dut.rst.value = 1
    dut.btn_cw.value = 0
    dut.btn_ccw.value = 0
    dut.frame_start.value = 0
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst.value = 0
    await FallingEdge(dut.clk)

    assert sin_cos(dut) == (0, 16384), "not angle 0 after reset"

    await hold_button(dut, dut.btn_cw, 3)
    dut._log.info(f"after 3 cw steps: angle = {int(dut.angle.value)}")
    assert int(dut.angle.value) == 3
    assert sin_cos(dut) == (0, 16384), "sin/cos changed without frame_start"

    await new_frame(dut)
    dut._log.info(f"after frame_start: sin, cos = {sin_cos(dut)}")
    assert sin_cos(dut) == rom_entry(3)

    await hold_button(dut, dut.btn_ccw, 4)
    dut._log.info(f"after 4 ccw steps: angle = {int(dut.angle.value)}")
    assert int(dut.angle.value) == 255, "did not wrap from 0 to 255"

    await new_frame(dut)
    assert sin_cos(dut) == rom_entry(255)


def view_ctrl_runner():
    """Simulate view_ctrl using the Python runner."""
    hdl_toplevel_lang = os.getenv("HDL_TOPLEVEL_LANG", "verilog")
    sim = os.getenv("SIM", "icarus")
    sys.path.append(str(proj_path / "sim" / "model"))
    sources = [proj_path / "view_ctrl.sv"]
    build_test_args = ["-Wall"]
    parameters = {'CLK_FREQ_HZ': 1000, 'STEP_TIME_MS': 4, 'SINCOS_FILE': f'"{SINCOS_PATH}"'}
    sys.path.append(str(proj_path / "sim"))
    hdl_toplevel = "view_ctrl"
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
    view_ctrl_runner()