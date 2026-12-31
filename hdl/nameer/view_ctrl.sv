`timescale 1ns / 1ps
`default_nettype none
module view_ctrl #(
    parameter int    ANGLE_BITS   = 8,              // steps per turn = 2^ANGLE_BITS
    parameter int    CLK_FREQ_HZ  = 83_333_333,
    parameter int    STEP_TIME_MS = 20,             // time per angle step while a button is held
    parameter string SINCOS_FILE  = "sincos.mem"    // {sin, cos} per angle, Q1.14
) (
    input  wire                clk,
    input  wire                rst,

    input  wire                btn_ccw,             
    input  wire                btn_cw,
    input  wire                frame_start,         // from render_ctrl

    output logic signed [15:0] sin_a,               // Q1.14
    output logic signed [15:0] cos_a
);


    localparam int NUM_ANGLES  = 1 << ANGLE_BITS;
    localparam int STEP_CYCLES = CLK_FREQ_HZ / 1000 * STEP_TIME_MS;

    logic [$clog2(STEP_CYCLES)-1:0] step_count;
    logic                           step_tick;

    logic [ANGLE_BITS-1:0] angle;
    logic [ANGLE_BITS-1:0] angle_this_frame;        // fixed for a whole frame so every point gets the same rotation

    logic [31:0] sincos_rom [NUM_ANGLES];
    initial $readmemh(SINCOS_FILE, sincos_rom);

    // step timer logic
    always_ff @(posedge clk) begin 
        if (rst) begin
            step_tick <= 0;
            step_count <= 0;
        end else begin
            step_tick <= 0;
            if (step_count < STEP_CYCLES - 1)  begin
                step_count <= step_count + 1;
            end else begin
                step_count <= 0;
                step_tick <= 1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            angle <= 0;
            angle_this_frame <= 0;
        end else begin
            if (step_tick && (btn_cw != btn_ccw)) begin
                angle <= btn_cw ? angle + 1 : angle - 1;
            end
            if (frame_start) angle_this_frame <= angle;
        end
    end

    always_ff @(posedge clk) begin
        {sin_a, cos_a} <= sincos_rom[angle_this_frame];
    end

endmodule
`default_nettype wire