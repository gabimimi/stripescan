import cocotb
import os
import sys
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, ClockCycles, Timer
from cocotb_tools.runner import get_runner
 
test_file = Path(__file__).stem
 
V_RES = 8
FRAC = 8
HALF_W = 1
LATENCY = 4
H_SCAN = 32        
 
 
async def write_row(dut, row, found, col):
    await FallingEdge(dut.clk_cam)
    dut.row_valid.value = 1
    dut.row_index.value = row
    dut.found.value = found
    dut.col_q.value = (col << FRAC) + 0x3F
    await FallingEdge(dut.clk_cam)
    dut.row_valid.value = 0
 
 
async def scan_row(dut, v):
    hits = []
    history = []

    await FallingEdge(dut.clk_pix)
    dut.v_count.value = v
    dut.in_frame.value = 0
    await ClockCycles(dut.clk_pix, 4)
    for h in range(H_SCAN + LATENCY + 2):
        await FallingEdge(dut.clk_pix)
        dut.h_count.value = min(h, H_SCAN - 1)
        dut.v_count.value = v
        dut.in_frame.value = 1 if h < H_SCAN else 0
        history.append(h)
        await RisingEdge(dut.clk_pix)
        await Timer(1, unit="ns")
        if int(dut.on_stripe.value) == 1:
            hits.append(history[-LATENCY])
    return hits
 
 
@cocotb.test()
async def test_overlay(dut):
    dut._log.info("Starting stripe_overlay test...")
 
    dut.rst_cam.value = 1
    dut.rst_pix.value = 1
    dut.row_valid.value = 0
    dut.row_index.value = 0
    dut.col_q.value = 0
    dut.found.value = 0
    dut.enable.value = 1
    dut.h_count.value = 0
    dut.v_count.value = 0
    dut.in_frame.value = 0
 
    cocotb.start_soon(Clock(dut.clk_cam, 5, unit="ns").start())    
    cocotb.start_soon(Clock(dut.clk_pix, 13, unit="ns").start())   
 
    await ClockCycles(dut.clk_cam, 10)
    await FallingEdge(dut.clk_cam)
    dut.rst_cam.value = 0
    await FallingEdge(dut.clk_pix)
    dut.rst_pix.value = 0

    await write_row(dut, 2, 1, 10)
    await write_row(dut, 3, 0, 20)      
    await write_row(dut, 5, 1, 0)       
    await ClockCycles(dut.clk_pix, 5)
 
    hits = await scan_row(dut, 2)
    dut._log.info(f"row 2 hits: {hits}")
    assert hits == [9, 10, 11], hits

    hits = await scan_row(dut, 3)
    dut._log.info(f"row 3 hits: {hits}")
    assert hits == [], hits

    hits = await scan_row(dut, 5)
    dut._log.info(f"row 5 hits: {hits}")
    assert hits == [0, 1], hits

    hits = await scan_row(dut, 7)
    assert hits == [], hits

    await FallingEdge(dut.clk_pix)
    dut.enable.value = 0
    hits = await scan_row(dut, 2)
    dut._log.info(f"row 2 with enable=0: {hits}")
    assert hits == [], hits
 
    dut._log.info("STRIPE OVERLAY TEST PASSED!")
 
 
def is_runner():
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent.parent
    sys.path.append(str(proj_path / "sim" / "camera"))
 
    sources = [
        proj_path / "hdl" / "gabi" / "stripe_overlay.sv",
        proj_path / "hdl" / "common" / "xilinx_true_dual_port_read_first_2_clock_ram.v",
    ]
 
    runner = get_runner(sim)
    runner.build(
        sources=sources,
        hdl_toplevel="stripe_overlay",
        always=True,
        build_args=["-Wall", "-g2012"],
        parameters={"V_RES": V_RES, "FRAC": FRAC, "HALF_W": HALF_W, "LATENCY": LATENCY},
        timescale=("1ns", "1ps"),
        build_dir=proj_path / "sim" / "sim_build" / "stripe_overlay",
        waves=True
    )
    runner.test(hdl_toplevel="stripe_overlay", test_module=test_file, waves=True)
 
 
if __name__ == "__main__":
    is_runner()