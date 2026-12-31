import cocotb
import os
import sys
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py","")

NUM_PROFILES = 80
STEPS_PER_MOVE = 40
SETTLE_CYCLES = 10 # so sim is fast

tickets = [] #(position, laser_on) of ticket handed over
bad_list = [] #failed tickets

async def fake_capture(dut):
    """acts like the camera side takes a ticket then says capture done"""

    while True:

        await FallingEdge(dut.clk)
        if int(dut.arm_valid.value) == 1:

            profile = int(dut.arm_profile_id.value)
            laser = int(dut.arm_laser_on.value)

            assert int(dut.laser_on.value) == laser, "laser should match ticket"
            tickets.append((profile, laser))


            dut.arm_ready.value = 1
            await FallingEdge(dut.clk)
            dut.arm_ready.value = 0

            if (profile, laser) in bad_list:
                dut.capture_ok.value = 0
            else:
                dut.capture_ok.value = 1

            dut.capture_done.value = 1
            await FallingEdge(dut.clk)
            dut.capture_done.value = 0

            waited = 0 # the second ticket also has to wait, even when the table did not move
            while int(dut.arm_valid.value) == 0 and int(dut.scanning.value) == 1:
                waited += 1
                await FallingEdge(dut.clk)

            if int(dut.scanning.value) == 1:
                assert waited >= SETTLE_CYCLES, f"only waited {waited} cycles before next ticket"

async def fake_motor(dut):
    """take a bit of time then says done"""

    while True:
        await FallingEdge(dut.clk)
        if int(dut.move_trigger.value) == 1:

            #act like motor
            await ClockCycles(dut.clk, STEPS_PER_MOVE)
            await FallingEdge(dut.clk)


            dut.move_done.value = 1
            await FallingEdge(dut.clk)
            dut.move_done.value = 0

            waited = 0 # the next ticket has to wait for the turntable to settle
            while int(dut.arm_valid.value) == 0:
                waited += 1
                await FallingEdge(dut.clk)
            assert waited >= SETTLE_CYCLES, f"only waited {waited} cycles after a move"

async def scan(dut):
    """press start, wait for the scan to stop, return 1 if scan_done pulsed"""

    tickets.clear()
    await FallingEdge(dut.clk)
    dut.start.value = 1
    await FallingEdge(dut.clk)
    dut.start.value = 0

    cycles = 0
    while int(dut.scanning.value) == 1:
        cycles += 1
        assert cycles < 20000, "scan never finished"
        await FallingEdge(dut.clk)
    return int(dut.scan_done.value)

async def reset(dut):
    """reset the scan_fsm and start the fake camera and motor"""

    cocotb.start_soon(Clock(dut.clk, 12, unit="ns").start()) # 83.33 MHz
    dut.rst.value = 1
    dut.start.value = 0
    dut.arm_ready.value = 0
    dut.capture_done.value = 0
    dut.capture_ok.value = 0
    dut.move_done.value = 0
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    assert int(dut.scanning.value) == 0, "scanning is not 0 on reset!"
    assert int(dut.laser_on.value) == 0, "laser is not off on reset!"
    dut.rst.value = 0
    cocotb.start_soon(fake_capture(dut))
    cocotb.start_soon(fake_motor(dut))



@cocotb.test()
async def test_a(dut):
    """cocotb test for scan_fsm"""

    await reset(dut)

    full_scan = []
    # laser on laser off for every position
    for position in range(NUM_PROFILES):
        full_scan.append((position, 1))
        full_scan.append((position, 0))


    # a full scan
    done = await scan(dut)
    assert tickets == full_scan, "wrong tickets"
    assert done == 1, "scan_done should pulse at the end"

    # if the second capture at position 3 fails the scan should stop there
    bad_list.append((3, 0))
    done = await scan(dut)
    assert tickets == full_scan[:8], "should stop after both tickets of position 3" #index 8 is first ticket of the 4th position
    assert done == 0, "scan_done should not pulse on a failed scan"


def scan_fsm_runner():
    """simulate scan_fsm using the Python runner"""

    hdl_toplevel_lang = os.getenv("HDL_TOPLEVEL_LANG", "verilog")
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent
    sys.path.append(str(proj_path / "sim" / "model"))
    sources = [proj_path / "hdl" / "issa" / "scan_fsm.sv", proj_path / "hdl" / "common" / "evt_counter.sv"]
    build_test_args = ["-Wall"]
    parameters = {"NUM_PROFILES": NUM_PROFILES, "STEPS_PER_MOVE": STEPS_PER_MOVE, "SETTLE_CYCLES": SETTLE_CYCLES}
    sys.path.append(str(proj_path / "sim"))
    hdl_toplevel = "scan_fsm"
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
    scan_fsm_runner()
