import math
 
FRAC_PIX = 7 
FRAC_K = 21
FRAC_RAY = 16   
FRAC_OUT = 4      
DQ_SHIFT = 25      
 
 
def to_fixed(val, frac, bits):

    q = int(round(val * (1 << frac)))
    lim = 1 << (bits - 1)
    assert -lim <= q < lim, f"{val} does not fit Q{bits-frac}.{frac}"
    return q
 
 
def make_constants(fx, fy, cx, cy, n, d0):

    nx, ny, nz = n
    return {
        "CX": to_fixed(cx, FRAC_PIX, 19),
        "CY": to_fixed(cy, FRAC_PIX, 19),
        "A":  to_fixed(nx / fx, FRAC_K, 25),
        "B":  to_fixed(ny / fy, FRAC_K, 25),
        "NZ": to_fixed(nz,      FRAC_K, 25),
        "KX": to_fixed(1 / fx,  FRAC_K, 25),
        "KY": to_fixed(1 / fy,  FRAC_K, 25),
        "DQ": int(round(d0 * (1 << DQ_SHIFT))),
    }
 
 
def laser_plane_from_baseline(baseline_mm, angle_deg):
    a = math.radians(angle_deg)
    n = (math.cos(a), 0.0, math.sin(a))
    d0 = baseline_mm * math.cos(a)
    return n, d0
 
 
def triangulate_fixed(u_q7, v_q7, c):
    du = u_q7 - c["CX"]
    dv = v_q7 - c["CY"]
 
    den = (c["A"] * du >> FRAC_PIX) + (c["B"] * dv >> FRAC_PIX) + c["NZ"]
    if den <= 0:
        return (0, 0, 0, 0)
 
    t = c["DQ"] // den                  
    if t >= (1 << 15):
        return (0, 0, 0, 0)
 
    rx = (du * c["KX"]) >> 12
    ry = (dv * c["KY"]) >> 12
 
    x = (t * rx) >> FRAC_RAY
    y = (t * ry) >> FRAC_RAY
    return (1, x, y, t)
 
 
def triangulate_float(u, v, fx, fy, cx, cy, n, d0):
    dx = (u - cx) / fx
    dy = (v - cy) / fy
    nd = n[0] * dx + n[1] * dy + n[2]
    if nd <= 0:
        return None
    t = d0 / nd
    return (t * dx, t * dy, t)
 
 
if __name__ == "__main__":
    fx = fy = 1100.0
    cx, cy = 640.0, 360.0
    n, d0 = laser_plane_from_baseline(100.0, 30.0)
    c = make_constants(fx, fy, cx, cy, n, d0)
    print("constants:", c)
 
    worst = 0.0
    for u in range(0, 1280, 40):
        for v in range(0, 720, 60):
            ok, x, y, z = triangulate_fixed(u << FRAC_PIX, v << FRAC_PIX, c)
            ref = triangulate_float(u, v, fx, fy, cx, cy, n, d0)
            if ok and ref:
                err = max(abs(x / 16 - ref[0]), abs(y / 16 - ref[1]), abs(z / 16 - ref[2]))
                worst = max(worst, err)
            elif ok != (ref is not None and ref[2] < 2048):
                print("validity mismatch at", u, v, ok, ref)
    print(f"worst fixed-point error vs float: {worst:.3f} mm")
    ok, x, y, z = triangulate_fixed(640 << 7, 360 << 7, c)
    print(f"image centre -> x={x/16:.2f} y={y/16:.2f} z={z/16:.2f} mm  (expect z = {100*math.sqrt(3):.2f})")
