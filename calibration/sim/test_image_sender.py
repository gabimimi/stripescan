import cocotb
import os
import sys
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py","")

INPUT_CLOCK_FREQ = 16000000
BAUD_RATE = 1000000
WIDTH = 8
HEIGHT = 4

# bytes the sender handed to the transmitter
received = []

# pixel number n has red, green and blue all equal to n,
#since the sender makes pixels 8 bits (adds 3 zeros for red and blue 8n ,and 2 zeros for green 4n),
#and since we get gray = (red + 2*green + blue)/4 = 8n + 8n +8n/4 = 6n, so all should be 6n
expected = [6 * n for n in range(WIDTH * HEIGHT)]

async def camera(dut):
    """helper function that shows the same test picture like the camera does"""

    while True:
        for v in range(HEIGHT):
            for h in range(WIDTH):
                n = v * WIDTH + h # pixel number, counting along the rows
                await FallingEdge(dut.clk)
                dut.camera_h_count.value = h
                dut.camera_v_count.value = v

                dut.camera_pixel.value = (n << 11) | (n << 5) | n # rgb565, n in red, green and blue

                dut.camera_valid.value = 1
                await FallingEdge(dut.clk)
                dut.camera_valid.value = 0


async def record(dut):
    """helper function that records every byte handed to the transmitter"""

    while True:
        await RisingEdge(dut.clk)
        if dut.trigger.value == 1:
            received.append(int(dut.send_byte.value))


async def clear(dut):
    """helper function that resets the sender"""

    dut.rst.value = 1
    dut.start.value = 0
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)

    dut.rst.value = 0
    received.clear()


async def send_picture(dut):
    """helper function that presses start for one cycle and waits for the picture to finish"""

    dut.start.value = 1
    await FallingEdge(dut.clk)
    dut.start.value = 0

    cycles = 0
    while int(dut.sending.value) == 1:
        await FallingEdge(dut.clk)
        cycles += 1
        assert cycles < 100000, "sending never went low" # aprx 5500 cycles for 8 by 4 pic


@cocotb.test()
async def test_1(dut):
    """cocotb test for image sender"""

    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    cocotb.start_soon(camera(dut))
    cocotb.start_soon(record(dut))

    # test 1 one picture should come out whole and in order
    await clear(dut)
    assert int(dut.dout.value) == 1, "dout is not 1 on reset"
    assert int(dut.sending.value) == 0, "sending is not 0 on reset"

    await send_picture(dut)

    assert received == expected, f"wrong picture {received}"

    # test 2 start comes in the middle of a row, that row should still be sent whole
    await clear(dut)

    #waiit untill camera  is in middle of row 0
    while not (dut.camera_valid.value == 1 and dut.camera_v_count.value == 0 and dut.camera_h_count.value == 3):
        await FallingEdge(dut.clk)

    await send_picture(dut)

    assert received == expected, f"wrong picture {received}"


def image_sender_runner():
    """simulate image_sender using the Python runner"""

    hdl_toplevel_lang = os.getenv("HDL_TOPLEVEL_LANG", "verilog")
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent
    sys.path.append(str(proj_path / "sim" / "model"))
    sources = [proj_path / "hdl" / "calibration_image_sender.sv", proj_path / "hdl" / "uart_transmit.sv"]
    build_test_args = ["-Wall"]
    parameters = {"INPUT_CLOCK_FREQ": INPUT_CLOCK_FREQ, "BAUD_RATE": BAUD_RATE, "WIDTH": WIDTH, "HEIGHT": HEIGHT}
    sys.path.append(str(proj_path / "sim"))
    hdl_toplevel = "image_sender"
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
    image_sender_runner()
