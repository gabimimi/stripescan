import cocotb
import os
import sys
import random
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, ClockCycles, Timer
from cocotb_tools.runner import get_runner
 
test_file = Path(__file__).stem

sys.path.append(str(Path(__file__).resolve().parent.parent.parent / "python"))
import triangulate_ref as ref
 
FX = FY = 1100.0
CX, CY = 640.0, 360.0
N, D0 = ref.laser_plane_from_baseline(100.0, 30.0)
C = ref.make_constants(FX, FY, CX, CY, N, D0)
 
 
def to_signed(val, bits):
    val &= (1 << bits) - 1
    return val - (1 << bits) if val & (1 << (bits - 1)) else val
 
 
async def point(dut, u_q8, v):
    """Push one pixel, wait for the result, return (ok, x, y, z)."""
    await FallingEdge(dut.clk)
    assert int(dut.in_ready.value) == 1
    dut.in_valid.value = 1
    dut.col_q.value = u_q8
    dut.row.value = v
    await FallingEdge(dut.clk)
    dut.in_valid.value = 0
    for _ in range(200):
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        if int(dut.out_valid.value) == 1:
            return (int(dut.out_ok.value),
                    to_signed(int(dut.x.value), 16),
                    to_signed(int(dut.y.value), 16),
                    to_signed(int(dut.z.value), 16))
    assert False, "timeout waiting for out_valid"
 
 
@cocotb.test()
async def test_triangulate(dut):
    dut._log.info("Starting triangulate test...")
    random.seed(2)
 
    dut.rst.value = 1
    dut.in_valid.value = 0
    dut.col_q.value = 0
    dut.row.value = 0
    dut.cx.value = C["CX"]
    dut.cy.value = C["CY"]
    dut.plane_a.value = C["A"]
    dut.plane_b.value = C["B"]
    dut.plane_nz.value = C["NZ"]
    dut.inv_fx.value = C["KX"]
    dut.inv_fy.value = C["KY"]
    dut.plane_d.value = C["DQ"]
 
    cocotb.start_soon(Clock(dut.clk, 5, unit="ns").start())
    await ClockCycles(dut.clk, 5)
    await FallingEdge(dut.clk)
    dut.rst.value = 0
 
    # 1. image centre: z must be baseline * sqrt(3)
    ok, x, y, z = await point(dut, 640 << 8, 360)
    dut._log.info(f"centre: ok={ok} x={x/16:.2f} y={y/16:.2f} z={z/16:.2f} mm")
    assert ok == 1 and abs(z / 16 - 173.2) < 0.2 and x == 0 and y == 0
 
    # 2. grid + random pixels, bit-exact vs the python model
    cases = [(u << 8, v) for u in range(0, 1280, 80) for v in range(0, 720, 90)]
    cases += [(random.randrange(0, 1280 << 8), random.randrange(0, 720)) for _ in range(150)]
    # the sub-pixel part must matter: same column, different fraction
    cases += [(700 << 8, 100), ((700 << 8) + 128, 100), ((700 << 8) + 255, 100)]
 
    worst_mm = 0.0
    n_ok = 0
    for u_q8, v in cases:
        got = await point(dut, u_q8, v)
        exp = ref.triangulate_fixed(u_q8 >> 1, v << 7, C)
        assert got == exp, f"u_q8={u_q8} v={v}: hw {got} != ref {exp}"
        if got[0]:
            n_ok += 1
            fl = ref.triangulate_float(u_q8 / 256, v, FX, FY, CX, CY, N, D0)
            err = max(abs(got[1] / 16 - fl[0]), abs(got[2] / 16 - fl[1]), abs(got[3] / 16 - fl[2]))
            worst_mm = max(worst_mm, err)
 
    dut._log.info(f"{len(cases)} points bit-exact, {n_ok} valid; worst error vs exact geometry {worst_mm:.3f} mm")
    assert worst_mm < 1.0
 
    # 3. a pixel whose ray never hits the plane (far left edge) -> ok = 0
    ok, x, y, z = await point(dut, 0, 360)
    dut._log.info(f"u=0: ok={ok}")
    assert ok == 0 and (x, y, z) == (0, 0, 0)
 
    # 4. back to back: in_ready must be low while busy
    await FallingEdge(dut.clk)
    dut.in_valid.value = 1
    dut.col_q.value = 640 << 8
    dut.row.value = 360
    await FallingEdge(dut.clk)
    dut.in_valid.value = 0
    await ClockCycles(dut.clk, 3)
    assert int(dut.in_ready.value) == 0
    await ClockCycles(dut.clk, 100)
    assert int(dut.in_ready.value) == 1
 
    dut._log.info("TRIANGULATE TEST PASSED!")
 
 
def is_runner():
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent.parent
    sys.path.append(str(proj_path / "sim" / "camera"))
 
    sources = [proj_path / "hdl" / "gabi" / "triangulate.sv"]
 
    runner = get_runner(sim)
    runner.build(
        sources=sources,
        hdl_toplevel="triangulate",
        always=True,
        build_args=["-Wall", "-g2012"],
        timescale=("1ns", "1ps"),
        build_dir=proj_path / "sim" / "sim_build" / "triangulate",
        waves=True
    )
    runner.test(hdl_toplevel="triangulate", test_module=test_file, waves=True)
 
 
if __name__ == "__main__":
    is_runner()
 