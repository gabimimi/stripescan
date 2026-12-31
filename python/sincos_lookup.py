import math

N = 80            
STEP_DEG = 4.5    
FRAC = 14         

def q(v):
    return int(round(v * (1 << FRAC))) & 0xFFFF   # two's complement, 16 bits

print("function automatic logic signed [31:0] trig_lut(input logic [6:0] k);")
print("        case (k)")
for k in range(N):
    th = math.radians(k * STEP_DEG)
    print(f"            7'd{k}: trig_lut = {{16'sh{q(math.cos(th)):04x}, 16'sh{q(math.sin(th)):04x}}};")
print("            default: trig_lut = {16'sd16384, 16'sd0};")
print("        endcase")
print("    endfunction")