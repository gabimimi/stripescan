import cocotb
import os
import sys
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py","")

# small numbers so the sim is fast
DIR_SETUP_CYCLES = 3
STEP_HIGH_CYCLES = 4
STEP_LOW_CYCLES = 5

async def move(dut, steps, direction):
    """start one move, watch it until done, check what came out"""

    await FallingEdge(dut.clk)
    dut.num_steps.value = steps
    dut.dir.value = direction
    dut.trigger.value = 1 #
    await FallingEdge(dut.clk)
    dut.trigger.value = 0 # lower trigger after one cycle

    # once trigger is off inputs change, module should have saved the previous inputs
    dut.num_steps.value = steps + 7
    dut.dir.value = 1 - direction #flip direction

    pulses = 0     # rising edges seen on step_out
    events = 0     # cycles step_event was high
    high_time = 0  # how long the current pulse has been high
    low_time = 0   # how long step_out has been low
    cycles = 0

    while int(dut.done.value) == 0:
        assert int(dut.busy.value) == 1, "busy should be 1 during a move"
        assert int(dut.dir_out.value) == direction, "dir_out changed during a move"
        events += int(dut.step_event.value)

        if int(dut.step_out.value) == 1:
            if high_time == 0: # step_out just went up
                pulses += 1

                if pulses == 1:
                    wait = DIR_SETUP_CYCLES
                else:
                    wait = STEP_LOW_CYCLES

                assert low_time == wait, f"step_out was low for {low_time} cycles, expected {wait}"
            high_time += 1
            low_time = 0
        else:
            if high_time != 0: # step_out just came down
                assert high_time == STEP_HIGH_CYCLES, f"pulse was high for {high_time} cycles"
            high_time = 0
            low_time += 1
        cycles += 1

        assert cycles < 5000, "done never came"
        await FallingEdge(dut.clk)

    dut._log.info(f"asked for {steps} steps, got {pulses} pulses and {events} step_events")
    assert pulses == steps, f"expected {steps} pulses, got {pulses}"
    assert events == steps, f"expected {steps} step_events, got {events}"
    assert int(dut.busy.value) == 0, "busy should be 0 when done is high"
    assert int(dut.step_out.value) == 0, "step_out should be low when done is high"

@cocotb.test()
async def test_a(dut):
    """cocotb test for step_move"""

    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())

    dut.rst.value = 1
    dut.trigger.value = 0
    dut.num_steps.value = 0
    dut.dir.value = 0
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    assert int(dut.step_out.value) == 0, "step_out is not 0 on reset!"
    assert int(dut.busy.value) == 0, "busy is not 0 on reset!"
    assert int(dut.done.value) == 0, "done is not 0 on reset!"
    dut.rst.value = 0

    await move(dut, 1, 1)   # one pulse
    await move(dut, 40, 1)  # one turntable move
    await move(dut, 0, 1)   # nothing to do, should still say done
    await move(dut, 5, 0)   # other direction
    await move(dut, 3, 1)

def step_move_runner():
    """simulate step_move using the Python runner"""

    hdl_toplevel_lang = os.getenv("HDL_TOPLEVEL_LANG", "verilog")
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent
    sys.path.append(str(proj_path / "sim" / "model"))
    sources = [proj_path / "hdl" / "issa" / "step_move.sv"]
    build_test_args = ["-Wall"]
    parameters = {"DIR_SETUP_CYCLES": DIR_SETUP_CYCLES, "STEP_HIGH_CYCLES": STEP_HIGH_CYCLES, "STEP_LOW_CYCLES": STEP_LOW_CYCLES}
    sys.path.append(str(proj_path / "sim"))
    hdl_toplevel = "step_move"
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
    step_move_runner()
