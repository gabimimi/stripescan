import cocotb
import os
import sys
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge
from cocotb_tools.runner import get_runner
test_file = os.path.basename(__file__).replace(".py","")

# small numbers so the sim is fast
MAX_ADDRESS = 16
POINT_WRITE_BLOCK = 1
DISPLAY_READ_BLOCK = 2
LASER_ON_BLOCK = 3

P_block = POINT_WRITE_BLOCK << 17 #this is how we set the point block addr in the arbiter as params
D_block = DISPLAY_READ_BLOCK << 17 #same as point
L_block = LASER_ON_BLOCK << 17 #same as point

log = []
queue = []
memory = {}


async def fake_memory(dut):
    """acts like the memory side takes a request then gives out a response variable num of cycles later"""

    while True:


        await RisingEdge(dut.clk)
        if int(dut.memrequest_en.value) and not (int(dut.memrequest_busy.value)):

            addr = int(dut.memrequest_addr.value)
            write_en = int(dut.memrequest_write_enable.value)
            data = int(dut.memrequest_write_data.value)
            log.append((addr, write_en, data))
            queue.append([addr, write_en, data,4]) # 4 cycles to respond

        await FallingEdge(dut.clk)
        dut.memrequest_complete.value = 0


        for req in queue:
            req[3] -= 1

        if len(queue) > 0 and queue[0][3] <= 0:

            addr, write_en, data, wait_cycles = queue.pop(0)

            if write_en:
                memory[addr] = data
            else:
                dut.memrequest_resp_data.value = memory.get(addr, 0) #use get to avoid key errror if wrong address is requested

            dut.memrequest_complete.value = 1

async def reset(dut):
    """reset the memory arbiter and start the memory sim"""

    log.clear()
    queue.clear()
    memory.clear()

    dut.rst.value = 1
    #memrequest signals
    dut.memrequest_resp_data.value = 0
    dut.memrequest_complete.value = 0
    dut.memrequest_busy.value = 0

    #points axis signals
    dut.points_axis_valid.value = 0
    dut.points_axis_data.value = 0
    dut.points_axis_tlast.value = 0

    #display out axis signals
    dut.display_out_axis_af.value = 1

    #renderer write axis signals
    dut.renderer_write_axis_valid.value = 0
    dut.renderer_write_axis_data.value = 0
    dut.renderer_write_axis_tlast.value = 0
    dut.renderer_write_axis_addr.value = 0

    #renderer read request axis signals
    dut.renderer_read_request_axis_valid.value = 0
    dut.renderer_read_request_axis_addr.value = 0
    dut.renderer_read_request_axis_len.value = 0


    dut.renderer_read_response_axis_af.value = 0

    #laser write axis signals
    dut.laser_write_axis_valid.value = 0
    dut.laser_write_axis_data.value = 0
    dut.laser_write_axis_tlast.value = 0

    #laser read request axis signals
    dut.laser_read_request_axis_valid.value = 0
    dut.laser_read_request_axis_len.value = 0
    dut.laser_read_request_axis_addr.value = 0

    dut.laser_read_response_axis_af.value = 0

    await ClockCycles(dut.clk, 3)

    await FallingEdge(dut.clk)
    dut.rst.value = 0


async def send_word_helper(dut, stakeholder, data, last=0, addr=None):
    """helper function to send a word to the memory arbiter to any of
     the writing stakeholders point, laser or renderer"""

    #get the corresponding signals for stakeholder
    if stakeholder == "points":
        word_data = dut.points_axis_data
        tlast = dut.points_axis_tlast
        valid = dut.points_axis_valid
        ready = dut.points_axis_ready
    elif stakeholder == "laser":
        word_data = dut.laser_write_axis_data
        tlast = dut.laser_write_axis_tlast
        valid = dut.laser_write_axis_valid
        ready = dut.laser_write_axis_ready
    elif stakeholder == "renderer":
        word_data = dut.renderer_write_axis_data
        tlast = dut.renderer_write_axis_tlast
        valid = dut.renderer_write_axis_valid
        ready = dut.renderer_write_axis_ready


    await FallingEdge(dut.clk)
    #set the address for renderer write axis if it has one
    if stakeholder == "renderer":
        dut.renderer_write_axis_addr.value = addr

    word_data.value = data
    tlast.value = last
    valid.value = 1

    while True:
        await RisingEdge(dut.clk)
        #wait for the ready signal to be high and stop
        if int(ready.value) == 1:
            break

    #let cycle end and reset signals
    await FallingEdge(dut.clk)
    valid.value = 0
    tlast.value = 0


async def send_request_helper(dut, stakeholder, len, addr=None):
    """helper function to send a read request to the memory arbiter on behalf of any of
     the reading stakeholders laser or renderer which use the format start addr and length to read"""

    #get the corresponding signals for stakeholders
    if stakeholder == "renderer":
        valid = dut.renderer_read_request_axis_valid
        ready = dut.renderer_read_request_axis_ready
        length = dut.renderer_read_request_axis_len
        address = dut.renderer_read_request_axis_addr
    elif stakeholder == "laser":
        valid = dut.laser_read_request_axis_valid
        ready = dut.laser_read_request_axis_ready
        length = dut.laser_read_request_axis_len
        address = dut.laser_read_request_axis_addr

    await FallingEdge(dut.clk)
    valid.value = 1
    length.value = len
    address.value = addr

    while True:
        await RisingEdge(dut.clk)

        if int(ready.value) == 1:
            break

    await FallingEdge(dut.clk)
    valid.value = 0

async def read_response_helper(dut, stakeholder, ledger):
    """ helper func that writtes down every response coming from
     reading stakeholders, display renderer or laser in the ledger"""

    if stakeholder == "display":
        data = dut.display_out_axis_data
        tlast = dut.display_out_axis_tlast
        valid = dut.display_out_axis_valid
    elif stakeholder == "renderer":
        data = dut.renderer_read_response_axis_data
        tlast = dut.renderer_read_response_axis_tlast
        valid = dut.renderer_read_response_axis_valid
    elif stakeholder == "laser":
        data = dut.laser_read_response_axis_data
        tlast = dut.laser_read_response_axis_tlast
        valid = dut.laser_read_response_axis_valid

    while True:
        await RisingEdge(dut.clk)
        if int(valid.value) == 1:
            ledger.append((int(data.value), int(tlast.value)))



@cocotb.test()
async def test_a(dut):
    """cocotb test for memory arbiter"""

    #startt clock and mem sim should run for whole test
    cocotb.start_soon(Clock(dut.clk, 12, unit="ns").start())
    await reset(dut)
    cocotb.start_soon(fake_memory(dut))

    #test reset
    await ClockCycles(dut.clk, 10)
    assert len(log) == 0, "Log should be empty after reset"


    #test points write
    await reset(dut)
    await send_word_helper(dut, "points", 0xA1)
    await send_word_helper(dut, "points", 0xA2)
    await send_word_helper(dut, "points", 0xA3, last=1)
    await send_word_helper(dut, "points", 0xB1) # after a last we are back at the start of the block
    await send_word_helper(dut, "points", 0xB2)
    await ClockCycles(dut.clk, 20)

    for i in range(3):
        assert log[i] == (P_block + i, 1, 0xA1 + i), f"points went to the wrong addr, {log}"

    for i in range(2):
        assert log[i+3] == (P_block + i, 1, 0xB1 + i), f"did not start after last flag was turned on, {log}"

    #test renderer write
    await reset(dut)
    #set up addrs for write
    addrs = [(4 << 17) + 60, (4 << 17) + 8, (5 << 17) + 1000, (5 << 17) + 1 ]

    for i in range(4):
        await send_word_helper(dut, "renderer",0xF0 + i , last= (i == 3), addr=addrs[i])

    assert int(dut.renderer_write_finished.value) == 0, "flag flipped too early"
    await ClockCycles(dut.clk, 15)

    assert int(dut.renderer_write_finished.value) == 1, "flag did nott flip when last word was detected"

    for i in range(4):
        assert memory[addrs[i]] == 0xF0 + i, f"wrong data written to memory, {memory}"



    #test renderer read

    await reset(dut)
    start = (5 << 17) + 100
    for i in range(3):
        memory[start + i] = 2000 + i

    ledger = []
    cocotb.start_soon(read_response_helper(dut, "renderer", ledger))

    await send_request_helper(dut, "renderer", 3, start)
    await ClockCycles(dut.clk, 60)

    assert ledger == [(2000, 0), (2001, 0), (2002, 1)], "renderer should get its 3 words, the third with last flag"
    assert len(log) == 3, "renderer asked for 3 words so the memory should see 3 reads"

    for i in range(3):
        assert log[i] == (start + i, 0, 0), f"renderer read {i} went to the wrong address"


    #test laser read
    laser_block_offset = 2

    await reset(dut)

    for i in range(3):
        memory[L_block+ laser_block_offset + i] = 3000 + i
    ledger = []
    cocotb.start_soon(read_response_helper(dut, "laser", ledger))

    await send_request_helper(dut, "laser", 3, laser_block_offset)
    await ClockCycles(dut.clk, 60)

    assert ledger == [(3000, 0), (3001, 0), (3002, 1)], "laser should get  3 words with last flag on last one"

    assert len(log) == 3, "laser asked for 3 words so the memory should see 3 reads"

    for i in range(3):
        #we add 2 here as the laser read indexes into the laser block by 2 and nott through an addr
        assert log[i] == (L_block + laser_block_offset + i, 0, 0), f"laser read {i} went to the wrong address"


    #test display read
    await reset(dut)
    ledger = []


    cocotb.start_soon(read_response_helper(dut, "display", ledger))

    for i in range(MAX_ADDRESS):
        memory[D_block + i] = 100 + i

    await FallingEdge(dut.clk)
    dut.display_out_axis_af.value = 0 # fifo not full so we can read
    await ClockCycles(dut.clk, 120) # long enough for all reads in pic, maxaddr is small

    await FallingEdge(dut.clk)
    dut.display_out_axis_af.value = 1 # fifo full so we cant read
    await ClockCycles(dut.clk, 10) #enough time for mem to answer

    assert len(ledger) == len(log), "wrong num,every read should one response"

    for i in range(MAX_ADDRESS -1):
        assert log[i] == (D_block + i, 0, 0), f"read {i} went to the wrong address"

        assert ledger[i] == (100 + i, 0), f"word {i} response is wrong"

    assert ledger[MAX_ADDRESS -1] == (100 + MAX_ADDRESS -1, 1), "last word should be marked last"

    assert log[MAX_ADDRESS] == (D_block, 0, 0), "after the last word the display should start the picture again"


    #test points count and finished flags for the renderer to know how much to read
    await reset(dut)
    await send_word_helper(dut, "points", 0x01)
    await send_word_helper(dut, "points", 0x02)
    await send_word_helper(dut, "points", 0x03, last=1)

    assert int(dut.points_words_written_count.value) == 3, "3 words were written"
    assert int(dut.points_write_finished.value) == 0, "flag flipped before the last word was stored"

    await ClockCycles(dut.clk, 15)
    assert int(dut.points_write_finished.value) == 1, "flag did not flip after the last word was stored"



def memory_arbiter_runner():
    """simulate memory arbiter using the Python runner"""

    hdl_toplevel_lang = os.getenv("HDL_TOPLEVEL_LANG", "verilog")
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent
    sys.path.append(str(proj_path / "sim" / "model"))
    sources = [proj_path / "hdl" / "issa" / "memory_arbiter.sv",proj_path / "hdl" / "common" / "evt_counter.sv", proj_path / "hdl" / "common" / "command_fifo.sv"]
    build_test_args = ["-Wall"]
    parameters = {"MAX_ADDRESS": MAX_ADDRESS, "POINT_WRITE_BLOCK": POINT_WRITE_BLOCK, "DISPLAY_READ_BLOCK": DISPLAY_READ_BLOCK, "LASER_ON_BLOCK": LASER_ON_BLOCK}
    sys.path.append(str(proj_path / "sim"))
    hdl_toplevel = "memory_arbiter"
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
    memory_arbiter_runner()
