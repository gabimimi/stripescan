`timescale 1ns / 1ps
`default_nettype none

module scan_pipeline #(
    parameter H_RES       = 1280,
    parameter V_RES       = 720,
    parameter FRAC        = 8,
    parameter ROW_STRIDE  = 3,
    parameter SKIP_FRAMES = 1,
    parameter COLOR       = 1, 
    parameter DIFF        = 0
)(

    input wire              clk_cam,
    input wire              rst_cam,

    input wire              pixel_valid,
    input wire [10:0]       pixel_h_count,
    input wire [9:0]        pixel_v_count,
    input wire [15:0]       pixel_data,

    input wire [7:0]        threshold,

    //calibration from the python file 
    input wire [18:0]        cal_cx,
    input wire [18:0]        cal_cy,
    input wire signed [24:0] cal_a,
    input wire signed [24:0] cal_b,
    input wire signed [24:0] cal_nz,
    input wire signed [24:0] cal_kx,
    input wire signed [24:0] cal_ky,
    input wire [31:0]        cal_dq,
    input wire signed [15:0] cal_ax,
    input wire signed [15:0] cal_az,

    //debug
    output logic            row_valid,
    output logic [9:0]      row_index,
    output logic [10+FRAC:0] col_q,
    output logic            found,
    output logic            capturing,
    output logic            fifo_overflow,

    //output clock domain (Issa)
    input wire              clk_out,
    input wire              rst_out,
    input wire              arm_valid,
    input wire [6:0]        arm_profile_id,
    input wire              arm_laser_on,
    output logic            arm_ready,

    input wire              pt_ready,
    output logic            pt_valid,
    output logic [63:0]     pt_data,
    output logic            pt_is_end,
    output logic            capture_done,
    output logic            capture_ok, 

    //these all come from on-off through the mem arbiter
    input wire              laser_wr_ready,
    input wire              laser_rd_req_ready,
    input wire [127:0]      laser_rd_data,
    input wire              laser_rd_valid,
    input wire              laser_rd_last,
    output logic            laser_rd_almost_full,
    output logic [127:0]    laser_wr_data,
    output logic            laser_wr_valid,
    output logic            laser_wr_last,
    output logic [16:0]     laser_rd_addr,
    output logic [15:0]     laser_rd_len,
    output logic            laser_rd_req_valid
);


    // ticket: clk_out becomes clk_cam
    logic tk_valid, tk_ready;
    logic [127:0] tk_data;

    clockdomain_fifo #(.DEPTH(16), .PROGFULL_DEPTH(6)) ticket_fifo (
        .sender_rst(rst_out),
        .sender_clk(clk_out),
        .sender_axis_tvalid(arm_valid),
        .sender_axis_tready(arm_ready),
        .sender_axis_tdata({120'b0, arm_laser_on, arm_profile_id}),
        .sender_axis_tlast(1'b0),
        .sender_axis_prog_full(),
        .receiver_clk(clk_cam),
        .receiver_axis_tvalid(tk_valid),
        .receiver_axis_tready(tk_ready),
        .receiver_axis_tdata(tk_data),
        .receiver_axis_tlast(),
        .receiver_axis_prog_empty()
    );


    // capture control, decide which frame and rows to take
    logic frame_done;
    logic cap_row_valid, cap_frame_end, cap_ok;
    logic [9:0]   cap_row_index;
    logic [18:0]  cap_col_q;
    logic [6:0]   profile_id;
    logic         laser_on;

    capture_ctrl #(.ROW_STRIDE(ROW_STRIDE), .SKIP_FRAMES(SKIP_FRAMES)) cap (
        .clk(clk_cam), 
        .rst(rst_cam),
        .arm_valid(tk_valid), 
        .arm_ready(tk_ready),
        .arm_profile_id(tk_data[6:0]),
        .arm_laser_on(tk_data[7]),
        .pixel_valid(pixel_valid),
        .pixel_h_count(pixel_h_count),
        .pixel_v_count(pixel_v_count),
        .row_valid(row_valid), 
        .row_index(row_index),
        .col_q(col_q), 
        .found(found), 
        .frame_done(frame_done),
        .cap_row_valid(cap_row_valid), 
        .cap_row_index(cap_row_index),
        .cap_col_q(cap_col_q),
        .cap_frame_end(cap_frame_end), 
        .cap_ok(cap_ok),
        .profile_id(profile_id), 
        .laser_on(laser_on),
        .capturing(capturing)
    );

    //now we do stripe detection. 
    //      in DIFF mode the detector sees the pixel two clocks late 
    //      together with the off-frame red of the same pixel
    logic        det_valid;
    logic [10:0] det_h;
    logic [9:0]  det_v;
    logic [15:0] det_data;
    logic [4:0]  r_off;
    logic        r_off_valid;
    logic [15:0] rgb_off; 
    logic [9:0]  geo_row; 
    logic [10+FRAC:0] geo_col;

    generate if (DIFF) begin : g_diff
        //this is the DIFF mode
        logic d_valid;
        logic [10:0] d_h;
        logic [9:0]  d_v;
        logic [15:0] d_data;
        //pipeline two cycles
        always_ff @(posedge clk_cam) begin
            d_valid <= pixel_valid;  
            det_valid <= d_valid;
            d_h <= pixel_h_count; 
            det_h <= d_h;
            d_v <= pixel_v_count; 
            det_v <= d_v;
            d_data <= pixel_data;    
            det_data <= d_data;
        end

        off_frame_diff #(.H_RES(H_RES), .V_RES(V_RES), .ROW_STRIDE(ROW_STRIDE)) ofd (
            .clk(clk_cam), 
            .rst(rst_cam),
            .laser_on(laser_on), 
            .capturing(capturing),
            .pixel_valid(pixel_valid), 
            .pixel_h(pixel_h_count),
            .pixel_v(pixel_v_count), 
            .pixel_rgb(pixel_data),
            .wr_data(laser_wr_data), 
            .wr_valid(laser_wr_valid),
            .wr_last(laser_wr_last), 
            .wr_ready(laser_wr_ready),
            .rd_addr(laser_rd_addr), 
            .rd_len(laser_rd_len),
            .rd_req_valid(laser_rd_req_valid), 
            .rd_req_ready(laser_rd_req_ready),
            .rd_data(laser_rd_data), 
            .rd_valid(laser_rd_valid), 
            .rd_last(laser_rd_last),
            .rd_almost_full(laser_rd_almost_full),
            .r_off(r_off), 
            .r_off_valid(r_off_valid),
            .col_lookup(geo_col[10+FRAC:FRAC]), 
            .rgb_off(rgb_off)
        );
    end else begin : g_nodiff
        assign det_valid = pixel_valid;
        assign det_h = pixel_h_count;
        assign det_v = pixel_v_count;
        assign det_data = pixel_data;
        assign r_off = 5'd0;
        assign r_off_valid = 1'b0;
        assign rgb_off = 16'h0000;
        assign laser_wr_data = '0;
        assign laser_wr_valid = 1'b0;
        assign laser_wr_last = 1'b0;
        assign laser_rd_addr = '0;
        assign laser_rd_len = '0;
        assign laser_rd_req_valid = 1'b0;
        assign laser_rd_almost_full = 1'b1;
    end endgenerate

    stripe_detect #(.H_RES(H_RES), .V_RES(V_RES), .FRAC(FRAC)) det (
        .clk(clk_cam),
        .rst(rst_cam),
        .pixel_valid(det_valid),
        .pixel_h_count(det_h),
        .pixel_v_count(det_v),
        .pixel_data(det_data),
        .threshold(threshold),
        .row_valid(row_valid), 
        .row_index(row_index),
        .col_q(col_q), 
        .found(found), 
        .frame_done(frame_done),
        .r_off(r_off), 
        .r_off_valid(r_off_valid)
    );


    // geometry: triangulate (pixel to camera frame)
    //           rotate (camera frame to table frame)
    logic        tri_ready, tri_out_valid, tri_out_ok;
    logic signed [15:0] tri_x, tri_y, tri_z;
    logic        rot_ready, rot_out_valid, rot_out_ok;
    logic signed [15:0] rot_x, rot_y, rot_z;

    triangulate triang (
        .clk(clk_cam), 
        .rst(rst_cam),
        .cx(cal_cx), 
        .cy(cal_cy),
        .plane_a(cal_a), 
        .plane_b(cal_b), 
        .plane_nz(cal_nz), 
        .inv_fx(cal_kx), 
        .inv_fy(cal_ky),
        .plane_d(cal_dq),
        .in_valid(cap_row_valid), 
        .in_ready(tri_ready),
        .col_q(cap_col_q), 
        .row(cap_row_index),
        .out_valid(tri_out_valid), 
        .out_ok(tri_out_ok),
        .x(tri_x), 
        .y(tri_y), 
        .z(tri_z)
    );

    rotate_object rot (
        .clk(clk_cam), 
        .rst(rst_cam),
        .ax(cal_ax), 
        .az(cal_az),
        .in_valid(tri_out_valid), 
        .in_ready(rot_ready), 
        .in_ok(tri_out_ok),
        .x(tri_x), 
        .y(tri_y), 
        .z(tri_z),
        .profile_id(profile_id),
        .out_valid(rot_out_valid), 
        .out_ok(rot_out_ok),
        .xo(rot_x), 
        .yo(rot_y), 
        .zo(rot_z)
    );


    //remember which row&col the point in flight came from and
    //frame END until the geometry has finished its last point 
    //so END is always after the points
    logic end_pending, end_ok, end_fire, geometry_idle;
    assign geometry_idle = tri_ready && rot_ready && !tri_out_valid && !rot_out_valid;

    always_ff @(posedge clk_cam) begin
        if (cap_row_valid && tri_ready) begin 
            geo_row <= cap_row_index; 
            geo_col <= cap_col_q;
        end
        if (rst_cam) begin
            end_pending <= 1'b0; end_ok <= 1'b0; end_fire <= 1'b0;
        end else begin
            end_fire <= 1'b0;
            if (cap_frame_end) begin
                end_pending <= 1'b1; end_ok <= cap_ok;
            end else if (end_pending && geometry_idle) begin
                end_pending <= 1'b0; end_fire <= 1'b1;
            end
        end
    end

    //handle color
    logic point_valid, point_ok, point_end, point_end_ok; 
    logic [15:0] point_rgb; 
    logic signed [15:0] point_x, point_y, point_z; 

    generate if (COLOR && !DIFF) begin : g_color
        // point wait in color_sample until the laser-off frame gives a color
        color_sample #(.H_RES(H_RES), .ROW_STRIDE(ROW_STRIDE),
                       .MAX_PTS((V_RES + ROW_STRIDE - 1) / ROW_STRIDE), .FRAC(FRAC)) col (
            .clk(clk_cam), 
            .rst(rst_cam),
            .laser_on(laser_on), 
            .capturing(capturing),
            .point_valid(rot_out_valid), 
            .point_usable_now(rot_out_ok),
            .x(rot_x), 
            .y(rot_y), 
            .z(rot_z),
            .row_in(geo_row), 
            .col_in(geo_col),
            .pixel_valid(pixel_valid), 
            .pixel_h(pixel_h_count),
            .pixel_rgb(pixel_data),
            .frame_end(end_fire), 
            .frame_ok(end_ok),
            .out_valid(point_valid), 
            .rgb_out(point_rgb),
            .x_out(point_x), 
            .y_out(point_y), 
            .z_out(point_z),
            .out_end(point_end), 
            .end_word_value(point_end_ok)
        );
        assign point_ok = 1'b1;
    end else begin : g_direct
        // in DIFF mode color comes from the off-frame line buffer
        // if no color: points go straight through with rgb=0
        assign point_valid = DIFF ? (rot_out_valid && laser_on) : rot_out_valid;
        assign point_ok = rot_out_ok;
        assign point_x = rot_x;
        assign point_y = rot_y;
        assign point_z = rot_z;
        assign point_rgb = rgb_off;
        assign point_end = end_fire;
        assign point_end_ok = end_ok;
    end endgenerate


    //format points {rgb, z, y, x} and END word {profile_id, ok} into the FIFO
    logic fmt_valid, fmt_last, fmt_ready;
    logic [127:0] fmt_data;

    always_ff @(posedge clk_cam) begin
        if (rst_cam) begin
            fmt_valid <= 1'b0; 
            fmt_last <= 1'b0; 
            fmt_data <= '0;
            fifo_overflow <= 1'b0;
        end else begin
            fmt_valid <= 1'b0;
            fmt_last  <= 1'b0;
            if (point_valid && point_ok) begin
                fmt_valid <= 1'b1;
                fmt_data  <= {64'b0, point_rgb, point_z, point_y, point_x};
            end else if (point_end) begin
                fmt_valid <= 1'b1;
                fmt_last  <= 1'b1;
                fmt_data  <= {56'b0, profile_id, point_end_ok, 64'b0};
            end
            if (fmt_valid && !fmt_ready) fifo_overflow <= 1'b1;
        end
    end

    logic out_valid, out_last;
    logic [127:0] out_data;

    clockdomain_fifo #(.DEPTH(512), .PROGFULL_DEPTH(16)) point_fifo (
        .sender_rst(rst_cam),
        .sender_clk(clk_cam),
        .sender_axis_tvalid(fmt_valid),
        .sender_axis_tready(fmt_ready),
        .sender_axis_tdata(fmt_data),
        .sender_axis_tlast(fmt_last),
        .sender_axis_prog_full(),
        .receiver_clk(clk_out),
        .receiver_axis_tvalid(out_valid),
        .receiver_axis_tready(pt_ready),
        .receiver_axis_tdata(out_data),
        .receiver_axis_tlast(out_last),
        .receiver_axis_prog_empty()
    );

    assign pt_valid     = out_valid;
    assign pt_data      = out_data[63:0];
    assign pt_is_end    = out_last;
    assign capture_done = out_valid && pt_ready && out_last;
    assign capture_ok   = out_data[64];

endmodule

`default_nettype wire
