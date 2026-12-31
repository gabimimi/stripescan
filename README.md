# StripeScan — a color 3D laser scanner on a Spartan-7 FPGA

A full 3D scanner in hardware: red laser line, stepper turntable, OV5640 camera, and a Spartan-7 doing **everything** — sub-pixel stripe detection, fixed-point triangulation, color recovery, DDR3 point storage, and a live, rotatable HDMI render of the object *while it's still being scanned*. No CPU, no soft core, no host PC in the loop.

> Final project for MIT 6.205 (Digital Systems Laboratory), Fall 2026.
> Nameer Jabara · Gabriela Miranda · Issa Odeh

<p align="center">
  <img src="docs/stripescan-render.gif" width="560" alt="Live HDMI render of a scanned rubber duck, rotated with the board buttons">
  <br>
  <em>A rubber duck, scanned and rendered entirely on the FPGA — rotated live with the board's buttons.</em>
</p>

## Numbers

| | |
|---|---|
| Points per scan | up to **57,600** (720 rows × 80 turntable positions) |
| Full scan time | **34.7 s** (19.2 s of that is turntable settle + move) |
| Angular step | 4.5° (NEMA 17 at 1/16 microstepping, 40 pulses per position) |
| Stripe localization | sub-pixel centroid, **1/256 px** resolution (Q11.8) |
| Depth sensitivity | ~1.5 mm per pixel of stripe error at working distance |
| Camera pipeline rate | 1 pixel / clock at **200 MHz** (5 ns period) |
| Render | 1280×720 @ 60 Hz HDMI, interactive rotation, hidden-point removal |
| Clock domains | 4 — 200 MHz camera, 100 MHz scan control, 83.33 MHz DDR3 + renderer, 74.25 MHz display |
| Resources | 21 DSP · 74.5 BRAM (99 %) · 31.7 % LUTs · timing met on all four clocks |

Board: Real Digital **Urbana** (Spartan-7 XC7S50), 128 MiB DDR3 via [UberDDR3](https://github.com/AngeloJacobo/UberDDR3).

## How it works

A laser projects a thin plane of light. Each lit pixel is the intersection of a known camera ray with that known plane, so it maps to exactly one 3D point. Spin the object 80 times, stack the profiles, and you have a point cloud.

```
OV5640 ──► camera pipeline ──► points ──► DDR3 ◄──► renderer ──► HDMI
 200 MHz    (stripe → 3D)      64-bit    arbiter     (strips)     74.25 MHz
                 ▲                          ▲
                 │ ticket                   │
            scan control ──► stepper + laser
              100 MHz
```

The design is split along three ownership lines that meet at two interfaces: a **ticket** (scan control → camera, "capture position N, laser off/on") and a **point stream** (camera → memory), both crossing clock domains through async FIFOs, plus the shared DDR3 arbiter.

### 1. Camera pipeline — `off_frame_diff → stripe_detect → capture_ctrl → triangulate → rotate_object`

Runs at one pixel per clock at 200 MHz. The geometry stages only need one *point per row*, which leaves hundreds of cycles to hide the divisions.

- **Background subtraction, not red-minus-green.** Each position is captured twice, laser off then laser on. Score = `max(R_on − R_off, 0)`. This killed the false stripes we got on reddish objects with the original `8R − 4G` detector. The laser-off frame lives in DDR3 and is read back one row ahead through ping-pong line buffers — **81,920 bits** of BRAM instead of 1.76 MiB for the whole frame (180× less).
- **Sub-pixel centroid.** The stripe is 2–4 px wide, so integer columns aren't good enough. A 3-tap window tracks the peak and its neighbors; during horizontal blanking a restoring divider refines it: `col = c + (r − l)/(r + l + m)`. Threshold is on the board switches.
- **Rolling-shutter aware capture.** `capture_ctrl` always skips one full frame after a ticket so no captured row straddles a laser/turntable change. It never stalls the pixel stream.
- **Fixed-point triangulation.** Ray-plane intersection `t = d / (A(u−cx) + B(v−cy) + n_z)` in five pipeline stages: Q3.21 calibration multiplies, a 34-bit restoring divide to Q12.4 mm, then `x = t·r_x`, `y = t·r_y`. Points behind the plane are dropped.
- **Rotation into the table frame.** 80-entry Q2.14 sin/cos ROM (320 bytes, Python-generated), four multiplies, saturate to int16. Accumulate and saturate had to be split into separate stages to close timing at 200 MHz.
- **Color** is sampled from the laser-off frame so the red stripe never contaminates it.

Every module was written against a Python reference model and verified in **cocotb** before touching hardware.

### 2. Scan control + memory system — `scan_fsm`, `step_move`, `point_stacker`, `memory_manager`, `memory_arbiter`

- `scan_fsm` sequences the whole scan: `IDLE → SETTLE (100 ms) → ARM → CAPTURE (off) → CAPTURE (on) → MOVE (40 pulses) → …` ×80. A failed capture abandons the scan instead of retrying — simple and predictable.
- STSPIN220 driver in 1/16 microstepping; laser switched through a transistor so the FPGA pin never carries laser current. Four PMOD pins total.
- **DDR3 layout:** 128-bit words (8 pixels or 2 points). Everything is allocated in 2¹⁷-word blocks so every address is `{block[6:0], offset[16:0]}` — a constant plus a counter. 33 of 64 blocks used.
- **Five async FIFOs** stitch the four clock domains to the memory clock; the renderer shares the memory clock and needs none.
- **Round-robin arbiter** over six request streams (display read, point write, renderer read/write, laser-off read/write), one turn per clock. A 5-bit **tag FIFO** remembers who asked so out-of-turn replies go to the right client. It also exposes a live count of written point words — that's what makes rendering-during-scan possible with zero handshaking.
- Display needs 6.9 M words/s; the arbiter offers each client ~13.9 M slots/s at 83.33 MHz.
- A UART `image_sender` (grayscale, 115,200 baud) ships frames to a laptop for offline OpenCV calibration.

### 3. Renderer — `point_reader → rotate_y → project → bin_assign → bin_writer │ splat → depth_test → strip_writer`

A 1280×720 depth buffer is 1.76 MiB — 5× the FPGA's BRAM. So:

- **Strip rendering.** The screen is 30 strips of 24 rows. One strip's depth+color buffer (120 KiB) lives in BRAM at a time, then gets flushed to the DDR3 framebuffer. Double-buffered so the display never shows a half frame.
- **Two-pass binning.** Pass 1 reads every point once, rotates/projects it, and writes it into its strip's own DDR3 bin. Pass 2 draws each strip from its bin. Cuts renderer DDR3 traffic **4.9×** (point traffic 10×) versus re-reading the cloud per strip.
- **No dividers.** Perspective `u = cu + F·x'/(z'+D)` uses a 1024-entry reciprocal ROM; view rotation uses a Q1.14 sin/cos table.
- **3×3 splat** so the object looks solid instead of like scattered dots.
- **Exact depth test at 1 px/clock.** BRAM read latency is 3 cycles, so a splat can re-hit a pixel before the previous write lands. `depth_test` keeps a short write history and forwards from it — no stalls, no stale reads.
- **Single backpressure signal.** `splat` can emit 9 pixels per point; when its FIFO is almost full it raises `hold` to `point_reader`. Everything downstream never stalls, so the pipeline cannot deadlock.
- `strip_writer` writes the far depth back as it reads, so the strip buffer is pre-cleared for the next strip for free.

## Repo layout

<!-- TODO: adjust to match the actual tree -->
```
hdl/
  scan_pipeline/   off_frame_diff, stripe_detect, capture_ctrl, triangulate, rotate_object
  scan_control/    scan_fsm, step_move, start_stepper_motor
  memory/          point_stacker, memory_manager, memory_arbiter, unstacker
  renderer/        render_ctrl, point_reader, rotate_y, project, bin_*, splat, depth_test, strip_writer
  hdmi/            tmds_encoder, tmds_serializer
  top_level.sv
sim/               cocotb testbenches + Python reference models
scripts/           LUT generators (sincos.mem, recip.mem, strip_clear.mem), UART image receiver, calibration
docs/              paper (StripeScan.pdf), block diagrams
```

## What we'd do differently

- **Build the shared memory path first.** Scan control worked almost immediately after simulation; the arbiter's real bugs only showed up with all six clients hammering real DDR3.
- **Python model → cocotb → pipeline → re-test, every module.** Integration was far less painful than expected because of this. The hard part was timing closure at 200 MHz, not correctness.
- **Count resources before writing RTL.** The depth buffer not fitting is what produced the strip renderer; DDR3 traffic is what produced binning. The nastiest bugs were races (reading the live point count mid-scan, the same pixel hitting the depth test twice) that only targeted testbenches caught.
- Scan time missed the 30 s goal by 4.7 s; nearly all of it is the conservative 100 ms settle waits. Easy win next time.

## Who did what

- **Gabriela Miranda** — camera pipeline: capture control, stripe detection (laser-on minus laser-off through DDR3, sub-pixel centroid), fixed-point triangulation, rotation into the turntable frame, color sampling, camera debug overlay.
- **Issa Odeh** — scan control and the memory system (DDR3 block layout, `point_stacker`, `memory_manager` + its five CDC FIFOs, `memory_arbiter`), UART image sender, top-level integration.
- **Nameer Jabara** — renderer (point reading, rotation/projection, two-pass binning, splatting, strip buffer + depth test, frame sequencing), camera calibration and tuning, mechanical mounts, laser and driver circuits.

## References

- Naidu & Fisher, *A comparative analysis of algorithms for determining the peak position of a stripe to sub-pixel accuracy*, BMVC 1991.
- Molnar, Cox, Ellsworth & Fuchs, *A sorting classification of parallel rendering*, IEEE CG&A 1994.
- A. Jacobo, [UberDDR3](https://github.com/AngeloJacobo/UberDDR3).
- STMicroelectronics, STSPIN220 datasheet.
