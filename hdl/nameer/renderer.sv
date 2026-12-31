`timescale 1ns / 1ps
`default_nettype none
module renderer #(
    parameter int    SCREEN_W        = 1280,
    parameter int    SCREEN_H        = 720,
    parameter int    STRIP_ROWS      = 24,
    parameter int    VIEW_DIST       = 6400,
    parameter int    SPLAT_RADIUS    = 1,              
    parameter logic [6:0]  BIN_BLOCK_BASE = 7'd8,      
    parameter bit    NEAR_IS_LARGER  = 1'b0,
    parameter logic [15:0] BG_COLOR  = 16'h0000,
    parameter logic [6:0]  POINT_BLOCK = 7'd0,
    parameter int    CLK_FREQ_HZ     = 83_333_333,
    parameter int    STEP_TIME_MS    = 20,
    parameter        SINCOS_FILE     = "sincos.mem",
    parameter        RECIP_FILE      = "recip.mem",
    parameter        STRIP_INIT_FILE = "strip_clear.mem"
) (
    input  wire          clk, // memory clock to avoid cdc
    input  wire          rst,

    input  wire          btn_cw,
    input  wire          btn_ccw,

    // point counts from memory_arbiter, in 128-bit words
    input  wire  [16:0]  running_count, // words written so far by the scan in progress
    input  wire  [16:0]  final_count, // length of the last complete scan

    // memory_arbiter renderer read port
    output logic [23:0]  rd_req_addr,
    output logic [15:0]  rd_req_len, // one request covers at most 65,535 words
    output logic         rd_req_valid,
    input  wire          rd_req_ready,
    input  wire  [127:0] rd_resp_data,
    input  wire          rd_resp_valid,
    output logic         rd_resp_af,

    // memory_arbiter renderer write port
    output logic [127:0] wr_data,
    output logic [23:0]  wr_addr,
    output logic         wr_last,
    output logic         wr_valid,
    input  wire          wr_ready,
    input  wire          write_finished, // toggles when the last write of a strip has landed

    // double buffering with memory_arbiter
    input  wire  [6:0]   back_block, // DDR3 block to draw the next frame into
    output logic         swap // 1-cycle pulse: back buffer complete, show it
);
    localparam logic signed [15:0] DEPTH_FAR = NEAR_IS_LARGER ? 16'sh8000 : 16'sh7FFF;
    localparam int STRIP_PIXELS = SCREEN_W * STRIP_ROWS;
    localparam int STRIP_AW = $clog2(STRIP_PIXELS);
    localparam int NUM_BINS = SCREEN_H / STRIP_ROWS; // one bin per strip

    // control
    logic read_start, write_start, frame_start, strip_port_sel, ctrl_busy;
    logic [23:0] read_addr;
    logic [16:0] read_words;
    logic [9:0] strip_top;
    logic draw_done, write_done;
    logic [16:0] num_words;
    logic bin_start, bin_done, binning;
    logic [4:0] strip_index;
    logic [16:0] bin_words;

    // during a scan draw what has been written so far; between scans draw the whole last scan
    assign num_words = (running_count != 0) ? running_count : final_count;

    render_ctrl #(
        .SCREEN_H(SCREEN_H), .STRIP_ROWS(STRIP_ROWS), .POINT_BLOCK(POINT_BLOCK), .BIN_BLOCK_BASE(BIN_BLOCK_BASE)
    ) ctrl (
        .clk(clk), .rst(rst),
        .trigger(!ctrl_busy), // redraw continuously
        .num_words(num_words),
        .read_start(read_start), .read_addr(read_addr), .read_words(read_words),
        .draw_done(draw_done),
        .bin_start(bin_start), .bin_done(bin_done), .binning(binning),
        .strip_index(strip_index), .bin_words(bin_words),
        .strip_top(strip_top),
        .write_start(write_start), .write_done(write_done),
        .strip_port_sel(strip_port_sel),
        .frame_start(frame_start),
        .swap(swap),
        .busy(ctrl_busy)
    );

    logic signed [15:0] sin_a, cos_a;

    view_ctrl #(
        .CLK_FREQ_HZ(CLK_FREQ_HZ), .STEP_TIME_MS(STEP_TIME_MS), .SINCOS_FILE(SINCOS_FILE)
    ) view (
        .clk(clk), .rst(rst),
        .btn_ccw(btn_ccw), .btn_cw(btn_cw),
        .frame_start(frame_start),
        .sin_a(sin_a), .cos_a(cos_a)
    );

    // point list in
    logic [127:0] resp_word;
    logic resp_word_valid, resp_word_pop;

    sync_fifo #(.WIDTH(128), .DEPTH(64), .AF_SLACK(16)) read_response_fifo (
        .clk(clk), .rst(rst),
        .din(rd_resp_data), .wr_en(rd_resp_valid),
        .dout(resp_word), .valid(resp_word_valid), .rd_en(resp_word_pop),
        .almost_full(rd_resp_af)
    );

    logic [63:0] point;
    logic point_valid, point_last;
    logic reader_busy;
    logic reader_hold, bin_almost_full, splat_almost_full;

    // hold the reader while whichever FIFO it is feeding fills up
    assign reader_hold = binning ? bin_almost_full : splat_almost_full;

    point_reader reader (
        .clk(clk), .rst(rst),
        .start(read_start), .hold(reader_hold), .read_addr(read_addr), .num_words(read_words), .busy(reader_busy),
        .req_addr(rd_req_addr), .req_len(rd_req_len), .req_valid(rd_req_valid), .req_ready(rd_req_ready),
        .resp_data(resp_word), .resp_valid(resp_word_valid), .resp_ready(resp_word_pop),
        .out_data(point), .out_valid(point_valid), .out_last(point_last)
    );

    // geometry
    logic [63:0] rotated_point;
    logic rotated_valid, rotated_last;

    rotate_y rotate (
        .clk(clk), .rst(rst),
        .sin_a(sin_a), .cos_a(cos_a),
        .in_data(point), .in_valid(point_valid), .in_last(point_last),
        .out_data(rotated_point), .out_valid(rotated_valid), .out_last(rotated_last)
    );

    logic signed [12:0] sx, sy;
    logic signed [15:0] depth;
    logic [15:0] rgb;
    logic screen_valid, screen_last;

    project #(
        .SCREEN_W(SCREEN_W), .SCREEN_H(SCREEN_H), .VIEW_DIST(VIEW_DIST), .RECIP_FILE(RECIP_FILE)
    ) proj (
        .clk(clk), .rst(rst),
        .in_data(rotated_point), .in_valid(rotated_valid), .in_last(rotated_last),
        .sx(sx), .sy(sy), .depth(depth), .rgb(rgb),
        .out_valid(screen_valid), .out_last(screen_last)
    );

    // pass 1: sort projected points into one bin per strip
    logic [63:0] bin_entry_point;
    logic [4:0] bin_lo, bin_hi;
    logic bin_entry_is_point, bin_entry_is_last, bin_push;

    bin_assign #(
        .SCREEN_W(SCREEN_W), .SCREEN_H(SCREEN_H), .STRIP_ROWS(STRIP_ROWS), .SPLAT_RADIUS(SPLAT_RADIUS)
    ) assign_bins (
        .clk(clk), .rst(rst), .binning(binning),
        .sx(sx), .sy(sy), .depth(depth), .rgb(rgb),
        .in_valid(screen_valid), .in_last(screen_last),
        .entry_point(bin_entry_point), .bin_lo(bin_lo), .bin_hi(bin_hi),
        .entry_is_point(bin_entry_is_point), .entry_is_last(bin_entry_is_last), .push(bin_push)
    );

    logic [127:0] bw_wr_data, sw_wr_data;
    logic [23:0] bw_wr_addr, sw_wr_addr;
    logic bw_wr_last, bw_wr_valid, sw_wr_last, sw_wr_valid;

    bin_writer #(
        .NUM_BINS(NUM_BINS), .BIN_BLOCK_BASE(BIN_BLOCK_BASE)
    ) write_bins (
        .clk(clk), .rst(rst), .start(bin_start),
        .entry_point(bin_entry_point), .bin_lo(bin_lo), .bin_hi(bin_hi),
        .entry_is_point(bin_entry_is_point), .entry_is_last(bin_entry_is_last), .push(bin_push),
        .almost_full(bin_almost_full),
        .wr_data(bw_wr_data), .wr_addr(bw_wr_addr), .wr_last(bw_wr_last), .wr_valid(bw_wr_valid),
        .wr_ready(wr_ready && binning), .write_finished(write_finished),
        .done(bin_done),
        .strip_index(strip_index), .bin_words(bin_words)
    );

    // pass 2: bin entries are screen points {rgb, depth, sy, sx}
    logic signed [12:0] bin_sx, bin_sy;
    logic signed [15:0] bin_depth;
    logic [15:0] bin_rgb;
    logic bin_point_valid, bin_point_last;
    assign bin_sx = point[12:0];
    assign bin_sy = point[28:16];
    assign bin_depth = point[47:32];
    assign bin_rgb = point[63:48];
    assign bin_point_valid = point_valid && !binning;
    assign bin_point_last = point_last && !binning;


    // draw each bin point as a square
    logic signed [12:0] splat_sx, splat_sy;
    logic signed [15:0] splat_depth;
    logic [15:0] splat_rgb;
    logic splat_valid, splat_last;

    splat #(
        .STRIP_ROWS(STRIP_ROWS), .SPLAT_RADIUS(SPLAT_RADIUS)
    ) draw_squares (
        .clk(clk), .rst(rst), .strip_top(strip_top),
        .in_sx(bin_sx), .in_sy(bin_sy), .in_depth(bin_depth), .in_rgb(bin_rgb),
        .in_valid(bin_point_valid), .in_last(bin_point_last),
        .almost_full(splat_almost_full),
        .out_sx(splat_sx), .out_sy(splat_sy), .out_depth(splat_depth), .out_rgb(splat_rgb),
        .out_valid(splat_valid), .out_last(splat_last)
    );

    // depth test into the strip buffer
    logic [STRIP_AW-1:0] dt_rd_addr, dt_wr_addr;
    logic signed [15:0] dt_rd_depth, dt_wr_depth;
    logic [15:0] dt_wr_color;
    logic dt_wr_en;

    depth_test #(
        .FB_W(SCREEN_W), .STRIP_ROWS(STRIP_ROWS), .NEAR_IS_LARGER(NEAR_IS_LARGER)
    ) dtest (
        .clk(clk), .rst(rst),
        .sx(splat_sx), .sy(splat_sy), .depth(splat_depth), .rgb(splat_rgb),
        .in_valid(splat_valid), .in_last(splat_last),
        .strip_top(strip_top),
        .depth_rd_addr(dt_rd_addr), .depth_rd_data(dt_rd_depth),
        .wr_addr(dt_wr_addr), .color_wr_data(dt_wr_color), .depth_wr_data(dt_wr_depth), .wr_en(dt_wr_en),
        .done(draw_done)
    );

    // strip buffer: {depth, colour} per pixel. Port A: depth_test writes.
    // Port B: depth_test reads while drawing. strip_writer reads and
    // clears each pixel while writing the strip out
    logic [STRIP_AW-1:0] sw_addr, strip_b_addr;
    logic sw_clear_en;
    logic [15:0] sw_clear_color;
    logic signed [15:0] sw_clear_depth;
    logic [31:0] strip_b_dout;

    assign strip_b_addr = strip_port_sel ? sw_addr : dt_rd_addr;

    xilinx_true_dual_port_read_first_2_clock_ram #(
        .RAM_WIDTH(32), .RAM_DEPTH(STRIP_PIXELS),
        .RAM_PERFORMANCE("HIGH_PERFORMANCE"),
        .INIT_FILE(STRIP_INIT_FILE)
    ) strip_buffer (
        .clka(clk), .addra(dt_wr_addr), .dina({dt_wr_depth, dt_wr_color}), .wea(dt_wr_en),
        .ena(1'b1), .rsta(rst), .regcea(1'b1), .douta(),
        .clkb(clk), .addrb(strip_b_addr), .dinb({sw_clear_depth, sw_clear_color}), .web(sw_clear_en),
        .enb(1'b1), .rstb(rst), .regceb(1'b1), .doutb(strip_b_dout)
    );

    assign dt_rd_depth = strip_b_dout[31:16];

    // strip out to the framebuffer
    logic writer_busy;

    strip_writer #(
        .SCREEN_W(SCREEN_W), .STRIP_ROWS(STRIP_ROWS), .BG_COLOR(BG_COLOR), .DEPTH_FAR(DEPTH_FAR)
    ) writer (
        .clk(clk), .rst(rst),
        .start(write_start), .strip_top(strip_top), .fb_block(back_block),
        .busy(writer_busy), .done(write_done),
        .strip_addr(sw_addr), .strip_color(strip_b_dout[15:0]),
        .strip_clear_en(sw_clear_en), .strip_clear_color(sw_clear_color), .strip_clear_depth(sw_clear_depth),
        .wr_data(sw_wr_data), .wr_addr(sw_wr_addr), .wr_last(sw_wr_last), .wr_valid(sw_wr_valid),
        .wr_ready(wr_ready && !binning),
        .write_finished(write_finished)
    );

    // one write port to the arbiter. bin_writer in pass 1, strip_writer in pass 2
    assign wr_data = binning ? bw_wr_data : sw_wr_data;
    assign wr_addr = binning ? bw_wr_addr : sw_wr_addr;
    assign wr_last = binning ? bw_wr_last : sw_wr_last;
    assign wr_valid = binning ? bw_wr_valid : sw_wr_valid;

endmodule
`default_nettype wire