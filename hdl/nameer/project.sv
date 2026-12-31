`timescale 1ns / 1ps
`default_nettype none
module project #(
    parameter int SCREEN_W       = 1280,
    parameter int SCREEN_H       = 720,
    parameter int VIEW_DIST      = 6400, // eye to turntable axis, Q12.4 units (6400 = 400 mm)
    parameter int DIST_IDX_SHIFT = 4, 
    parameter int RECIP_SHIFT    = 16,     
    parameter int RECIP_DEPTH    = 1024,
    parameter     RECIP_FILE     = "recip.mem"
) (
    input  wire clk,
    input  wire rst,

    // point stream in, {rgb, z, y, x}
    input  wire  [63:0] in_data,
    input  wire  in_valid,
    input  wire  in_last,

    // screen point out
    output logic signed [12:0] sx,
    output logic signed [12:0] sy,
    output logic signed [15:0] depth,
    output logic [15:0] rgb,
    output logic out_valid,
    output logic out_last
);
    localparam int ROM_LATENCY = 2;
    localparam int IDX_W = $clog2(RECIP_DEPTH);
    localparam int SCREEN_MAX = 4095 - SCREEN_W / 2; // largest offset whose centred sx/sy still fits in 13 signed bits
    localparam int POINT_W = 2 + 16 * 4;

    logic signed [15:0] x, y, z;
    logic [15:0] in_rgb;
    assign x = in_data[15:0];
    assign y = in_data[31:16];
    assign z = in_data[47:32];
    assign in_rgb = in_data[63:48];

    logic signed [16:0] eye_dist; // one bit wider so z + VIEW_DIST can't overflow
    logic signed [16:0] eye_dist_index;
    logic eye_dist_in_table; // in front of the eye and not past the end of the table

    assign eye_dist = z + 17'(VIEW_DIST);
    assign eye_dist_index = eye_dist >>> DIST_IDX_SHIFT;
    assign eye_dist_in_table = (eye_dist_index >= 1) && (eye_dist_index < RECIP_DEPTH);

    logic [15:0] recip;

    xilinx_single_port_ram_read_first #(
        .RAM_WIDTH(16), .RAM_DEPTH(RECIP_DEPTH),
        .RAM_PERFORMANCE("HIGH_PERFORMANCE"), .INIT_FILE(RECIP_FILE)
    ) recip_rom (
        .addra(IDX_W'(eye_dist_index)), .dina(16'd0), .clka(clk), .wea(1'b0),
        .ena(1'b1), .rsta(rst), .regcea(1'b1), .douta(recip)
    );

    logic valid_s2, last_s2;
    logic signed [15:0] x_s2, y_s2, z_s2;
    logic [15:0] rgb_s2;

    pipe #(.WIDTH(POINT_W), .STAGES(ROM_LATENCY)) rom_delay (
        .clk(clk), .rst(rst),
        .d_in ({in_valid && eye_dist_in_table, in_last, x, y, z, in_rgb}),
        .d_out({valid_s2, last_s2, x_s2, y_s2, z_s2, rgb_s2})
    );

    logic signed [32:0] x_mul, y_mul;
    logic valid_s3, last_s3;
    logic signed [15:0] z_s3;
    logic [15:0] rgb_s3;

    logic signed [32:0] x_offset, y_offset;
    logic  offset_fits;  
    assign x_offset = x_mul >>> RECIP_SHIFT;
    assign y_offset = y_mul >>> RECIP_SHIFT;
    assign offset_fits = (x_offset >= -SCREEN_MAX) && (x_offset <= SCREEN_MAX) &&
                         (y_offset >= -SCREEN_MAX) && (y_offset <= SCREEN_MAX);

    always_ff @(posedge clk) begin
        if (rst) begin
            valid_s3 <= 0;
            last_s3 <= 0;
            out_valid <= 0;
            out_last  <= 0;
        end else begin
            x_mul <= x_s2 * $signed({1'b0, recip});
            y_mul <= y_s2 * $signed({1'b0, recip});
            valid_s3 <= valid_s2 && (recip != 0);
            last_s3 <= last_s2;
            z_s3 <= z_s2;
            rgb_s3 <= rgb_s2;

            sx <= 13'(SCREEN_W / 2 + x_offset);
            sy <= 13'(SCREEN_H / 2 + y_offset);
            depth <= z_s3;
            rgb <= rgb_s3;
            out_valid <= valid_s3 && offset_fits;
            out_last <= last_s3;
        end
    end
endmodule
`default_nettype wire