`timescale 1ns / 1ps
`default_nettype none
module bin_assign #(
    parameter int SCREEN_W     = 1280,
    parameter int SCREEN_H     = 720,
    parameter int STRIP_ROWS   = 30,
    parameter int SPLAT_RADIUS = 1
) (
    input  wire                clk,
    input  wire                rst,
    input  wire                binning, // high during pass 1; nothing is pushed otherwise

    // screen point in (from project)
    input  wire  signed [12:0] sx,
    input  wire  signed [12:0] sy,
    input  wire  signed [15:0] depth,
    input  wire         [15:0] rgb,
    input  wire                in_valid,
    input  wire                in_last,

    // bin entry out (to bin_writer)
    output logic        [63:0] entry_point, // {rgb, depth, sy, sx}
    output logic        [4:0]  bin_lo,
    output logic        [4:0]  bin_hi,
    output logic               entry_is_point,
    output logic               entry_is_last,
    output logic               push
);
    // row / STRIP_ROWS as a multiply: (row * BIN_MUL) >> BIN_SHIFT.
    localparam int BIN_SHIFT = 16;
    localparam int BIN_MUL = ((1 << BIN_SHIFT) + STRIP_ROWS - 1) / STRIP_ROWS; 

    logic signed [13:0] top_row, bottom_row; // first and last row the splat square covers
    logic [9:0] top_row_clamped, bottom_row_clamped;
    logic touches_screen;
    logic [4:0] top_bin, bottom_bin;

    logic signed [13:0] left_col, right_col; // first and last column the splat square covers
    logic [21:0] top_product, bottom_product;

    assign top_row = sy - SPLAT_RADIUS;
    assign bottom_row = sy + SPLAT_RADIUS;
    assign left_col = sx - SPLAT_RADIUS;
    assign right_col = sx + SPLAT_RADIUS;

    assign touches_screen = (bottom_row >= 0) && (top_row < SCREEN_H) &&
                            (right_col >= 0) && (left_col < SCREEN_W);

    // clamp to the screen so a square hanging off the top or bottom still gets a valid bin
    assign top_row_clamped = (top_row < 0) ? 10'd0 : 10'(top_row);
    assign bottom_row_clamped = (bottom_row > SCREEN_H - 1) ? 10'(SCREEN_H - 1) : 10'(bottom_row);

    assign top_product = top_row_clamped * 22'(BIN_MUL);
    assign bottom_product = bottom_row_clamped * 22'(BIN_MUL);
    assign top_bin = top_product[BIN_SHIFT +: 5];
    assign bottom_bin = bottom_product[BIN_SHIFT +: 5];

    always_ff @(posedge clk) begin
        if (rst) begin
            push <= 0;
            entry_is_point <= 0;
            entry_is_last <= 0;
        end else begin
            entry_is_point <= in_valid && touches_screen;
            entry_is_last <= in_last;
            // the last marker always goes in, even with no point, so bin_writer knows to flush
            push <= binning && ((in_valid && touches_screen) || in_last);
            entry_point <= {rgb, depth, 16'(sy), 16'(sx)};
            bin_lo <= top_bin;
            bin_hi <= bottom_bin;
        end
    end
endmodule
`default_nettype wire