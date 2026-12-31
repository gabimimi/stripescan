import cocotb
import os
import sys
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py","")

@cocotb.test()
async def test_a(dut):
    """cocotb test for point store"""

    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())


    # reset the point store
    dut.rst.value = 1
    dut.clear.value = 0
    dut.pt_valid.value = 0
    dut.pt_is_end.value = 0
    dut.pt_data.value = 0
    dut.capture_ok.value = 0
    dut.read_addr.value = 0


    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)

    # release reset
    dut.rst.value = 0

    # three points one per cycle
    for point in [0xA1, 0xA2, 0xA3]:
        dut.pt_valid.value = 1
        dut.pt_data.value = point
        await FallingEdge(dut.clk)
    assert dut.point_count.value == 0, "no end word yet count should still be 0"

    # the end word
    dut.pt_is_end.value = 1
    dut.capture_ok.value = 1
    await FallingEdge(dut.clk)
    dut.pt_valid.value = 0
    dut.pt_is_end.value = 0
    assert dut.point_count.value == 3, "count should be 3 after the end word"

    # read the first and last point back
    dut.read_addr.value = 0
    await ClockCycles(dut.clk, 3)
    assert dut.read_data.value == 0xA1, "point 0 read back wrong"
    dut.read_addr.value = 2
    await ClockCycles(dut.clk, 3)
    assert dut.read_data.value == 0xA3, "point 2 read back wrong"

def point_store_runner():
    """simulate point_store using the Python runner"""

    hdl_toplevel_lang = os.getenv("HDL_TOPLEVEL_LANG", "verilog")
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent
    sys.path.append(str(proj_path / "sim" / "model"))
    sources = [proj_path / "hdl" / "issa" / "point_store.sv", proj_path / "hdl" / "common" / "evt_counter.sv", proj_path / "hdl" / "common" / "xilinx_true_dual_port_read_first_1_clock_ram.v"]
    build_test_args = ["-Wall"]
    parameters = {}
    sys.path.append(str(proj_path / "sim"))
    hdl_toplevel = "point_store"
    runner = get_runner(sim)
    runner.build(
        sources=sources,
        hdl_toplevel=hdl_toplevel,
        always=True,
        build_args=build_test_args,
        parameters=parameters,
        timescale = ('1ns','1ps'),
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
    point_store_runner()
