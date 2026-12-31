`timescale 1ns / 1ps
`default_nettype none
module splat #(
    parameter int STRIP_ROWS   = 30,
    parameter int SPLAT_RADIUS = 1,
    parameter int FIFO_DEPTH   = 64,
    parameter int AF_SLACK     = 16    
) (
    input  wire                clk,
    input  wire                rst,
    input  wire  [9:0]         strip_top,

    // screen point in (from project)
    input  wire  signed [12:0] in_sx,
    input  wire  signed [12:0] in_sy,
    input  wire  signed [15:0] in_depth,
    input  wire         [15:0] in_rgb,
    input  wire                in_valid,
    input  wire                in_last,
    output logic               almost_full,   // to point reader hold

    // one pixel per cycle out (to depth_test)
    output logic signed [12:0] out_sx,
    output logic signed [12:0] out_sy,
    output logic signed [15:0] out_depth,
    output logic        [15:0] out_rgb,
    output logic               out_valid,
    output logic               out_last
);
    localparam int ENTRY_W = 2 + 13 + 13 + 16 + 16; // {is_point, is_last, sx, sy, depth, rgb}

    // keep only points whose square can reach this strip
    logic signed [13:0] local_y; // in_sy relative to the strip
    logic touches_strip;
    logic push;

    assign local_y = in_sy - $signed({1'b0, strip_top});
    assign touches_strip = (local_y >= -SPLAT_RADIUS) && (local_y < STRIP_ROWS + SPLAT_RADIUS);
    assign push = (in_valid && touches_strip) || in_last;

    logic [ENTRY_W-1:0] entry;
    logic entry_valid, pop;
    logic e_is_point, e_is_last;
    logic signed [12:0] e_sx, e_sy;
    logic signed [15:0] e_depth;
    logic [15:0] e_rgb;

    sync_fifo #(.WIDTH(ENTRY_W), .DEPTH(FIFO_DEPTH), .AF_SLACK(AF_SLACK)) point_fifo (
        .clk(clk), .rst(rst),
        .din({in_valid && touches_strip, in_last, in_sx, in_sy, in_depth, in_rgb}),
        .wr_en(push),
        .dout(entry), .valid(entry_valid), .rd_en(pop),
        .almost_full(almost_full)
    );

    assign {e_is_point, e_is_last, e_sx, e_sy, e_depth, e_rgb} = entry;

    logic signed [3:0] dx, dy; // -SPLAT_RADIUS .. SPLAT_RADIUS (4 bits: radius up to 7)
    logic last_offset; // dx and dy are both at +SPLAT_RADIUS

    assign last_offset = (dx == SPLAT_RADIUS) && (dy == SPLAT_RADIUS);
    // a point leaves after its last pixel; a last marker with no point leaves at once
    assign pop = entry_valid && (!e_is_point || last_offset);

    always_ff @(posedge clk) begin
        if (rst) begin
            dx <= -SPLAT_RADIUS;
            dy <= -SPLAT_RADIUS;
            out_valid <= 0;
            out_last <= 0;
        end else begin
            // one pixel per cycle; out_last rides on the final pixel, or alone if the last entry has no point
            out_valid <= entry_valid && e_is_point;
            out_last <= entry_valid && e_is_last && (!e_is_point || last_offset);
            out_sx <= e_sx + dx;
            out_sy <= e_sy + dy;
            out_depth <= e_depth;
            out_rgb <= e_rgb;
            // step through the square row by row
            if (entry_valid && e_is_point) begin
                if (last_offset) begin
                    dx <= -SPLAT_RADIUS;
                    dy <= -SPLAT_RADIUS;
                end else if (dx == SPLAT_RADIUS) begin
                    dx <= -SPLAT_RADIUS;
                    dy <= dy + 1;
                end else begin
                    dx <= dx + 1;
                end
            end
        end
    end
endmodule
`default_nettype wire