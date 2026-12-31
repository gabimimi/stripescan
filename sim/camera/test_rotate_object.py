import cocotb
import os
import sys
import math
import random
from pathlib import Path
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, ClockCycles, Timer
from cocotb_tools.runner import get_runner
 
test_file = Path(__file__).stem
sys.path.append(str(Path(__file__).resolve().parent.parent.parent / "python"))
import rotate_ref as ref
 
AX, AZ = 10 * 16, 173 * 16
 
 
def to_signed(val, bits):
    val &= (1 << bits) - 1
    return val - (1 << bits) if val & (1 << (bits - 1)) else val
 
 
async def point(dut, x, y, z, profile, ok=1):
    await FallingEdge(dut.clk)
    assert int(dut.in_ready.value) == 1
    dut.in_valid.value = 1
    dut.in_ok.value = ok
    dut.x.value = x & 0xFFFF
    dut.y.value = y & 0xFFFF
    dut.z.value = z & 0xFFFF
    dut.profile_id.value = profile
    await FallingEdge(dut.clk)
    dut.in_valid.value = 0
    for _ in range(20):
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        if int(dut.out_valid.value) == 1:
            return (int(dut.out_ok.value),
                    to_signed(int(dut.xo.value), 16),
                    to_signed(int(dut.yo.value), 16),
                    to_signed(int(dut.zo.value), 16))
    assert False, "timeout waiting for out_valid"
 
 
@cocotb.test()
async def test_rotate(dut):
    dut._log.info("Starting rotate_object test...")
    random.seed(3)
 
    dut.rst.value = 1
    dut.in_valid.value = 0
    dut.in_ok.value = 0
    dut.x.value = 0; dut.y.value = 0; dut.z.value = 0
    dut.profile_id.value = 0
    dut.ax.value = AX & 0xFFFF
    dut.az.value = AZ & 0xFFFF
 
    cocotb.start_soon(Clock(dut.clk, 5, unit="ns").start())
    await ClockCycles(dut.clk, 5)
    await FallingEdge(dut.clk)
    dut.rst.value = 0
 
    # 1. profile 0: only the axis offset is removed
    got = await point(dut, AX + 100 * 16, 7 * 16, AZ + 50 * 16, 0)
    dut._log.info(f"profile 0: {got}")
    assert got == (1, 100 * 16, 7 * 16, 50 * 16), got
 
    # 2. profile 40 = 180 deg: x and z flip (cos = -1 exactly in the table)
    got = await point(dut, AX + 100 * 16, 7 * 16, AZ + 50 * 16, 40)
    dut._log.info(f"profile 40: {got}")
    assert got[1] == -100 * 16 and got[3] == -50 * 16, got
 
    # 3. random points, bit-exact vs the python model
    n = 0
    for _ in range(300):
        x = random.randrange(-2000 * 16, 2000 * 16)
        y = random.randrange(-2000 * 16, 2000 * 16)
        z = random.randrange(-2000 * 16, 2000 * 16)
        k = random.randrange(80)
        ok = random.randrange(2)
        got = await point(dut, x, y, z, k, ok)
        exp = (ok,) + ref.rotate_fixed(x, y, z, k, AX, AZ)
        assert got == exp, f"x={x} y={y} z={z} k={k}: hw {got} != ref {exp}"
        n += 1
    dut._log.info(f"{n} random points bit-exact")
 
    # 4. cube round trip: points placed on a cube in the table frame, seen by the camera at angle k, must come back to the cube
    corners = [(sx * 25, sy * 40, sz * 25) for sx in (-1, 1) for sy in (0, 1) for sz in (-1, 1)]
    worst = 0.0
    for k in range(0, 80, 8):
        th = math.radians(k * 4.5)
        for (px, py, pz) in corners:
            cx = px * math.cos(th) - pz * math.sin(th) + AX / 16
            cz = px * math.sin(th) + pz * math.cos(th) + AZ / 16
            got = await point(dut, int(round(cx * 16)), py * 16, int(round(cz * 16)), k)
            err = max(abs(got[1] / 16 - px), abs(got[3] / 16 - pz))
            worst = max(worst, err)
    dut._log.info(f"cube round trip worst error {worst:.3f} mm")
    assert worst <= 0.07
 
    # 5. clamp: a far point must saturate, not wrap
    got = await point(dut, 32767, 0, 32767, 10)
    dut._log.info(f"clamp: {got}")
    exp = (1,) + ref.rotate_fixed(32767, 0, 32767, 10, AX, AZ)
    assert got == exp and abs(got[1]) <= 32767
 
    dut._log.info("ROTATE OBJECT TEST PASSED!")
 
 
def is_runner():
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent.parent
    sys.path.append(str(proj_path / "sim" / "camera"))
    sources = [proj_path / "hdl" / "gabi" / "rotate_object.sv"]
    runner = get_runner(sim)
    runner.build(sources=sources, hdl_toplevel="rotate_object", always=True,
                 build_args=["-Wall", "-g2012"], timescale=("1ns", "1ps"),
                 build_dir=proj_path / "sim" / "sim_build" / "rotate_object", waves=True)
    runner.test(hdl_toplevel="rotate_object", test_module=test_file, waves=True)
 
 
if __name__ == "__main__":
    is_runner()