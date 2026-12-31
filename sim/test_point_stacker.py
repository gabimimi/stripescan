import cocotb
import os
import sys
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py","")

## five test points to send
a,b,c,d,e = 0x1,0x2,0x3,0x4,0x5


# (word, last) list of words leaving the stacker
words =[]


def word(low, high):
    """helper function that creates a 128 bit word from two 64 bit points,
     least significant 64 bits first"""
    ret = (high << 64) | low
    return ret



async def record(dut):
    """helper function that records words leaving the stacker """

    while True:
        await RisingEdge(dut.clk)
        if dut.points_axis_valid.value == 1 and dut.points_axis_ready.value == 1:
            words.append((int(dut.points_axis_data.value), int(dut.points_axis_tlast.value)))


async def clear(dut):
    """helper function that clears the stacker"""

    words.clear()

    dut.rst.value = 1
    dut.scan_point_axis_valid.value = 0
    dut.scan_point_axis_data.value = 0
    dut.scan_point_axis_capture_end.value = 0
    dut.points_axis_ready.value = 1 # the fifo has room
    dut.scan_done.value = 0

    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst.value = 0


async def send_point(dut, point):
    """helper function that offers points to be sent for 1 cycle """

    dut.scan_point_axis_valid.value = 1
    dut.scan_point_axis_data.value = point
    await FallingEdge(dut.clk)
    dut.scan_point_axis_valid.value = 0


async def send_end(dut):
    """helper function that sends the end flag """

    dut.scan_point_axis_valid.value = 1
    dut.scan_point_axis_capture_end.value = 1

    dut.scan_point_axis_data.value = 0xFFFF # should not be stored
    await FallingEdge(dut.clk)
    dut.scan_point_axis_valid.value = 0
    dut.scan_point_axis_capture_end.value = 0

async def send_scan_done(dut):
    """helper function to set scan done high for one cycle"""
    dut.scan_done.value = 1
    await FallingEdge(dut.clk)
    dut.scan_done.value = 0


@cocotb.test()
async def test_1(dut):
    """cocotb test for point stacker"""

    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    cocotb.start_soon(record(dut))


    # send points a b c d with end flag in middle should be 2 words sent out
    await clear(dut)
    await send_point(dut,a)
    await send_end(dut)
    await send_point(dut,b)
    await send_point(dut,c)
    await send_point(dut,d)

    await ClockCycles(dut.clk, 2)

    assert words == [(word(a,b),0), (word(c,d),0)] , f"wrong word list {words}"

    #test 2 no room in fifo should result in wait and no data is lost

    await clear(dut) #clear between tests

    dut.points_axis_ready.value = 0 #the fifo has no room
    await send_point(dut, a) # the first point is still taken

    dut.scan_point_axis_valid.value = 1 #keep offering the second point
    dut.scan_point_axis_data.value = b

    await FallingEdge(dut.clk)
    await FallingEdge(dut.clk)

    assert dut.scan_point_axis_ready.value == 0, "the second point should wait"
    assert words == [], "no word can leave while no room in fifo "

    dut.points_axis_ready.value = 1 #fifo has room again
    await FallingEdge(dut.clk)# the second point is taken on this clock
    dut.scan_point_axis_valid.value = 0
    await ClockCycles(dut.clk, 3)

    assert words == [(word(a,b),0)], f"wrong word list {words}"


    #test 3 scan finishes should send out whats left inside and mark last
    await clear(dut)

    await send_point(dut,a)
    await send_point(dut,b)
    await send_point(dut,c)

    await send_scan_done(dut) # c is still inside

    await send_scan_done(dut) # should send out empty word and last flag

    await send_point(dut,d)
    await send_point(dut,e)

    await ClockCycles(dut.clk, 2)

    assert words == [(word(a,b),0), (word(0,c),1),(word(0, 0), 1), (word(d,e),0)], f"wrong word list {words}"




def point_stacker_runner():
    """simulate point_stacker using the Python runner"""

    hdl_toplevel_lang = os.getenv("HDL_TOPLEVEL_LANG", "verilog")
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent
    sys.path.append(str(proj_path / "sim" / "model"))
    sources = [proj_path / "hdl" / "issa" / "point_stacker.sv"]
    build_test_args = ["-Wall"]
    parameters = {}
    sys.path.append(str(proj_path / "sim"))
    hdl_toplevel = "point_stacker"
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
    point_stacker_runner()
