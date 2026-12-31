`timescale 1ns / 1ps
`default_nettype none

module top_level(
        input wire          clk_100mhz,
        output logic [15:0] led,
        // camera bus
        input wire [7:0]    camera_d, // 8 parallel data wires
        output logic        cam_xclk, // XC driving camera
        input wire          cam_h_sync, // camera h_sync wire
        input wire          cam_v_sync, // camera v_sync wire
        input wire          cam_pclk, // camera pixel clock
        inout wire          i2c_scl, // i2c inout clock
        inout wire          i2c_sda, // i2c inout data
        input wire [15:0]   sw,
        input wire [3:0]    btn,
        output logic [2:0]  rgb0,
        output logic [2:0]  rgb1,
        // seven segment
        output logic [3:0]  ss0_an,//anode control for upper four digits of seven-seg display
        output logic [3:0]  ss1_an,//anode control for lower four digits of seven-seg display
        output logic [6:0]  ss0_c, //cathode controls for the segments of upper four digits
        output logic [6:0]  ss1_c, //cathod controls for the segments of lower four digits
        // hdmi port
        output logic [2:0]  hdmi_tx_p, //hdmi output signals (positives) (blue, green, red)
        output logic [2:0]  hdmi_tx_n, //hdmi output signals (negatives) (blue, green, red)
        output logic        hdmi_clk_p, hdmi_clk_n, //differential hdmi clock

        output logic [3:0] pmodb,
        // output logic [2:0] driver,
        // output logic [3:0] laser,

        // Bus wires to connect FPGA to SDRAM chip
        inout wire [15:0]   ddr3_dq,      //data input/output
        inout wire [1:0]    ddr3_dqs_n,   //data input/output differential strobe (negative)
        inout wire [1:0]    ddr3_dqs_p,   //data input/output differential strobe (positive)
        output wire [13:0]  ddr3_addr,    //address
        output wire [2:0]   ddr3_ba,      //bank address
        output wire         ddr3_ras_n,   //row active strobe
        output wire         ddr3_cas_n,   //column active strobe
        output wire         ddr3_we_n,    //write enable
        output wire         ddr3_reset_n, //reset (active low!!!)
        output wire         ddr3_clk_p,   //general differential clock (p)
        output wire         ddr3_clk_n,   //general differential clock (n)
        output wire         ddr3_clke,    //clock enable
        output wire [1:0]   ddr3_dm,      //data mask
        output wire         ddr3_odt     //on-die termination (helps impedance match)
    );

    // make seven segment display turn off
    assign ss0_an = 1111;
    assign ss1_an = 1111;
    assign ss0_c = 1111111;
    assign ss1_c = 1111111;

    // shut up those RGBs
    assign rgb1 = 0; //rgb0 used for camera status


    ////// constant vals for project

    localparam FRAC = 8;

    // calibration values
    localparam [18:0] CAL_CX = 80289;
    localparam [18:0] CAL_CY = 42874;
    localparam signed [24:0] CAL_A = 1308;
    localparam signed [24:0] CAL_B = -84;
    localparam signed [24:0] CAL_NZ = 1048576;
    localparam signed [24:0] CAL_KX = 1724;
    localparam signed [24:0] CAL_KY = 1718;
    localparam [31:0] CAL_DQ = 32'd3733809498;
    localparam signed [15:0] CAL_AX = -29;
    localparam signed [15:0] CAL_AZ = 3497;

    /////
    // Clock and Reset Signals
    logic          sys_rst_camera;
    logic          sys_rst_pixel;
    logic          sys_rst_100;

    logic          clk_camera;
    logic          clk_pixel;
    logic          clk_5x;
    logic          clk_xc;

    logic clk_camera_locked;
    logic clk_pixel_locked;

    logic          clk_100_passthrough;

    // clocking wizards to generate the clock speeds we need for our different domains
    // clk_camera: 200MHz, fast enough to comfortably sample the cameera's PCLK (50MHz)
    cw_hdmi_clk_wiz wizard_hdmi(
        .sysclk(clk_100_passthrough),
        .clk_pixel(clk_pixel),
        .clk_tmds(clk_5x),
        .reset(0),
        .locked()
    );

    logic clk_controller;
    logic clk_ddr3;
    logic i_ref_clk;
    logic clk_ddr3_90;

    logic lab06_clk_locked;

    lab06_clk_wiz lcw(
        .reset(btn[0]),
        .clk_in1(clk_100mhz),
        .clk_camera(clk_camera),
        .clk_xc(clk_xc),
        .clk_passthrough(clk_100_passthrough),
        .clk_controller(clk_controller),
        .clk_ddr3(clk_ddr3),
        .clk_ddr3_90(clk_ddr3_90),
        .locked(lab06_clk_locked)
    );

    assign i_ref_clk = clk_camera;

    (* mark_debug = "true" *) wire ddr3_clk_locked;

    assign ddr3_clk_locked = lab06_clk_locked;
    assign clk_camera_locked = lab06_clk_locked;

    logic clk_100;
    assign clk_100 = clk_100_passthrough;

    // assign camera's xclk to pmod port: drive the operating clock of the camera!
    // this port also is specifically set to high drive by the XDC file.
    assign cam_xclk = clk_xc;

    // video signal generator signals
    logic           h_sync_hdmi;
    logic           v_sync_hdmi;
    logic [10:0]    h_count_hdmi;
    logic [9:0]     v_count_hdmi;
    logic           active_draw_hdmi;
    logic           new_frame_hdmi;
    logic [5:0]     frame_count_hdmi;

    // rgb output values
    logic [7:0]     red,green,blue;


    // // Center of Mass variables, just defined higher up now
    // logic [10:0] x_com, x_com_calc; //long term x_com and output from module, resp
    // logic [9:0]  y_com, y_com_calc; //long term y_com and output from module, resp
    // logic        new_com; //used to know when to update x_com and y_com ...

    // ** Handling input from the camera **

    // synchronizers to prevent metastability
    logic [7:0]     camera_d_buf [1:0];
    logic           cam_h_sync_buf [1:0];
    logic           cam_v_sync_buf [1:0];
    logic           cam_pclk_buf [1:0];

    logic           sys_rst_camera_buf [1:0];
    logic           sys_rst_pixel_buf [1:0];
    logic           sys_rst_100_buf [1:0]; // changed from sys_rst_controller_buf to sys_rst_100_buf
    logic           sys_rst_controller_buf [1:0];
    logic           sys_rst_controller;

    // syncs for rest accross the differnt clock domains that we have
    always_ff @(posedge clk_pixel ) begin
        sys_rst_pixel_buf[1] <= btn[0];
        sys_rst_pixel_buf[0] <= sys_rst_pixel_buf[1];
    end

    assign sys_rst_pixel = sys_rst_pixel_buf[0];

    // for point store and renderer
    always_ff @(posedge clk_100 ) begin
        sys_rst_100_buf[1] <= btn[0];
        sys_rst_100_buf[0] <= sys_rst_100_buf[1];
    end

    //hold rreset while clock is still starting
    assign sys_rst_100 = sys_rst_100_buf[0] || !clk_camera_locked;

    always_ff @(posedge clk_controller) begin
        sys_rst_controller_buf[1] <= btn[0];
        sys_rst_controller_buf[0] <= sys_rst_controller_buf[1];
    end
    assign sys_rst_controller = sys_rst_controller_buf[0];

    always_ff @(posedge clk_camera) begin
        camera_d_buf[1] <= camera_d;
        camera_d_buf[0] <= camera_d_buf[1];

        cam_pclk_buf[1] <= cam_pclk;
        cam_pclk_buf[0] <= cam_pclk_buf[1];

        cam_h_sync_buf[1] <= cam_h_sync;
        cam_h_sync_buf[0] <= cam_h_sync_buf[1];

        cam_v_sync_buf[1] <= cam_v_sync;
        cam_v_sync_buf[0] <= cam_v_sync_buf[1];

       sys_rst_camera_buf[1] <= btn[0];
       sys_rst_camera_buf[0] <= sys_rst_camera_buf[1];
    end

    assign sys_rst_camera = sys_rst_camera_buf[0] || !clk_camera_locked;

    logic [10:0]    camera_h_count;
    logic [9:0]     camera_v_count;
    logic [15:0]    camera_pixel;
    logic           camera_valid;

    pixel_reconstruct(
        .clk(clk_camera),
        .rst(sys_rst_camera),
        .camera_pclk(cam_pclk_buf[0]),
        .camera_h_sync(cam_h_sync_buf[0]),
        .camera_v_sync(cam_v_sync_buf[0]),
        .camera_data(camera_d_buf[0]),
        .pixel_valid(camera_valid),
        .pixel_h_count(camera_h_count),
        .pixel_v_count(camera_v_count),
        .pixel_data(camera_pixel)
    );


    // stripe threshold from switches
    logic [7:0] threshold_buffer [1:0];

    always_ff @(posedge clk_camera) begin
        threshold_buffer[1] <= sw[15:8];
        threshold_buffer[0] <= threshold_buffer[1];
    end


    logic ready, standby_pin;

    start_stepper_motor starting(.clk(clk_100),
        .rst(sys_rst_100),
        .standby_out(standby_pin),
        .ready(ready));


    // starting button

    logic clean, old, press;


    debouncer start_db(.clk(clk_100), .rst(sys_rst_100), .dirty(btn[1]), .clean(clean));

    always_ff @(posedge clk_100) begin
        old <= clean;
    end

    assign press = clean && !old;


    // logic for scan fsm

    logic scanning, scan_done, laser_on;
    logic start_scan;
    assign start_scan = press && ready && !scanning;

    logic move_trigger, move_done;
    logic [15:0] move_steps;
    logic arm_valid, arm_ready, arm_laser_on;
    logic [6:0] arm_profile_id;
    logic capture_done, capture_ok;

    scan_fsm scanner(
        .clk(clk_100),
        .rst(sys_rst_100),
        .start(start_scan),
        .move_trigger(move_trigger),
        .move_steps(move_steps),
        .move_done(move_done),
        .arm_valid(arm_valid),
        .arm_ready(arm_ready),
        .arm_profile_id(arm_profile_id),
        .arm_laser_on(arm_laser_on),
        .capture_done(capture_done),
        .capture_ok(capture_ok),
        .laser_on(laser_on),
        .scanning(scanning),
        .scan_done(scan_done)
    );


    // set up tyhe 1/16 microstepping for driver
    logic step_out, dir_out;
    step_move mover(
        .clk(clk_100),
        .rst(sys_rst_100),
        .trigger(move_trigger),
        .num_steps(move_steps),
        .dir(0),
        .step_out(step_out),
        .dir_out(dir_out),
        .step_event(),
        .busy(),
        .done(move_done)
    );



    // till  the driver is ready both pins are held high that is what selects 1/16 step
    assign pmodb[0] = ready ? step_out : 1;
    assign pmodb[1] = ready ? dir_out :1;
    assign pmodb[2] = standby_pin;
    assign pmodb[3] = laser_on;


    // camera pipeline, pixels in and points out
    logic capturing;
    logic pt_valid, pt_ready, pt_is_end;
    logic [63:0] pt_data;



    /// instantiate scan pipeline things
    logic [127:0] laser_write_axis_data;
    logic laser_write_axis_valid;
    logic laser_write_axis_ready;
    logic laser_write_axis_tlast;

    logic [16:0]laser_read_request_axis_addr;
    logic [15:0] laser_read_request_axis_len;
    logic laser_read_request_axis_valid;
    logic laser_read_request_axis_ready;

    logic [127:0] laser_read_response_axis_data;
    logic laser_read_response_axis_tlast;
    logic laser_read_response_axis_valid;
    logic laser_read_response_axis_ready;

    logic laser_rd_almost_full;
    assign laser_read_response_axis_ready = !laser_rd_almost_full;

    logic             row_valid, found;
    logic [9:0]       row_index;
    logic [10+FRAC:0] col_q;

    scan_pipeline #(.H_RES(1280), .V_RES(720), .FRAC(FRAC), .ROW_STRIDE(3), .SKIP_FRAMES(1), .COLOR(0), .DIFF(1)) scan_pipeline_instance (
        .clk_cam(clk_camera), .rst_cam(sys_rst_camera),
        .pixel_valid(camera_valid), .pixel_h_count(camera_h_count),
        .pixel_v_count(camera_v_count), .pixel_data(camera_pixel),
        .threshold(threshold_buffer[0]),
        .cal_cx(CAL_CX), .cal_cy(CAL_CY),
        .cal_a(CAL_A), .cal_b(CAL_B), .cal_nz(CAL_NZ),
        .cal_kx(CAL_KX), .cal_ky(CAL_KY), .cal_dq(CAL_DQ),
        .cal_ax(CAL_AX), .cal_az(CAL_AZ),
        .row_valid(row_valid), .row_index(row_index), .col_q(col_q), .found(found),
        .capturing(capturing), .fifo_overflow(),


        // my side
        .clk_out(clk_100), .rst_out(sys_rst_100),
        .arm_valid(arm_valid), .arm_ready(arm_ready),
        .arm_profile_id(arm_profile_id), .arm_laser_on(arm_laser_on),
        .pt_valid(pt_valid), .pt_ready(pt_ready),
        .pt_data(pt_data), .pt_is_end(pt_is_end),
        .capture_done(capture_done), .capture_ok(capture_ok),

        .laser_wr_data(laser_write_axis_data),
        .laser_wr_valid(laser_write_axis_valid),
        .laser_wr_last(laser_write_axis_tlast),
        .laser_wr_ready(laser_write_axis_ready),

        .laser_rd_addr(laser_read_request_axis_addr),
        .laser_rd_len(laser_read_request_axis_len),
        .laser_rd_req_valid(laser_read_request_axis_valid),
        .laser_rd_req_ready(laser_read_request_axis_ready),

        .laser_rd_data(laser_read_response_axis_data),
        .laser_rd_valid(laser_read_response_axis_valid),
        .laser_rd_last(laser_read_response_axis_tlast),
        .laser_rd_almost_full(laser_rd_almost_full)
    );

    // camera view with detected strip with sw[1]

    localparam FB_DEPTH = 320*180; 
    localparam FB_SIZE = $clog2(FB_DEPTH);
    logic [FB_SIZE-1:0] cam_addra, cam_addrb; 
    logic cam_we, cam_in_frame; 
    logic [15:0] cam_mem, cam_fb_raw; 

    always_ff @(posedge clk_camera) begin 
        if (camera_valid && camera_h_count[1:0] == 0 && camera_v_count[1:0] == 0) begin 
            cam_addra <= (camera_h_count >> 2) + 320*(camera_v_count >> 2); 
            cam_mem <= camera_pixel; 
            cam_we <= 1'b1; 
        end else begin 
            cam_we <= 1'b0; 
        end
    end

    always_ff @(posedge clk_pixel) begin
        cam_addrb <= (h_count_hdmi >> 2) + 320*(v_count_hdmi >> 2);
        cam_in_frame <= (h_count_hdmi < 1280 && v_count_hdmi < 720);
    end

    xilinx_true_dual_port_read_first_2_clock_ram #(.RAM_WIDTH(16), .RAM_DEPTH(FB_DEPTH)) cam_frame_buffer (
        .addra(cam_addra), 
        .clka(clk_camera),
        .wea(cam_we), 
        .dina(cam_mem),
        .ena(1'b1), 
        .regcea(1'b1), 
        .rsta(sys_rst_camera), 
        .douta(), 
        .addrb(cam_addrb), 
        .clkb(clk_pixel), 
        .web(1'b0), 
        .dinb(16'b0), 
        .enb(1'b1), 
        .regceb(1'b1), 
        .rstb(sys_rst_pixel), 
        .doutb(cam_fb_raw)
    );

    logic on_stripe; 
    stripe_overlay #(.V_RES(720), .FRAC(FRAC), .HALF_W(1), .LATENCY(4)) overlay (
        .clk_cam(clk_camera), 
        .rst_cam(sys_rst_camera), 
        .row_valid(row_valid && capturing && laser_on), 
        .row_index(row_index), 
        .col_q(col_q), 
        .found(found), 
        .clk_pix(clk_pixel), 
        .rst_pix(sys_rst_pixel), 
        .enable(1'b1), 
        .h_count(h_count_hdmi), 
        .v_count(v_count_hdmi), 
        .in_frame(cam_in_frame), 
        .on_stripe(on_stripe)
    );
    // renderer declerations

    logic [127:0] renderer_write_axis_data;
    logic [23:0] renderer_write_axis_addr;
    logic renderer_write_axis_tlast;
    logic renderer_write_axis_valid;
    logic renderer_write_axis_ready;
    logic renderer_write_finished;

    logic [23:0] renderer_read_request_axis_addr;
    logic [15:0] renderer_read_request_axis_len;
    logic renderer_read_request_axis_valid;
    logic renderer_read_request_axis_ready;

    logic [127:0] renderer_read_response_axis_data;
    logic renderer_read_response_axis_tlast;
    logic renderer_read_response_axis_valid;
    logic renderer_read_response_axis_af;

    logic [15:0] frame_buff_dram;
    logic [16:0] points_words_written_count;
    logic points_write_finished;
    logic [16:0] points_live_point_count;


    memory_manager memory_manager_inst(

        // point write stuff, from scan pipeline
        .clk_100(clk_100),
        .sys_rst_100(sys_rst_100),
        .scan_point_axis_valid(pt_valid),
        .scan_point_axis_ready(pt_ready),
        .scan_point_axis_data(pt_data),
        .scan_point_axis_capture_end(pt_is_end),
        .scan_done(scan_done),
        // point write status
        .points_words_written_count(points_words_written_count),
        .points_write_finished(points_write_finished),
        .points_live_point_count(points_live_point_count),

        // display out stuff, to HDMI display pipeline
        .clk_pixel(clk_pixel),
        .sys_rst_pixel(sys_rst_pixel),
        .active_draw_hdmi(active_draw_hdmi),
        .h_count_hdmi(h_count_hdmi),
        .v_count_hdmi(v_count_hdmi),
        .frame_buff_dram(frame_buff_dram),

        // camera clock and rst
        .clk_camera(clk_camera),
        .sys_rst_camera(sys_rst_camera),

        // renderer write,
        .renderer_write_axis_data(renderer_write_axis_data),
        .renderer_write_axis_valid(renderer_write_axis_valid),
        .renderer_write_axis_ready(renderer_write_axis_ready),
        .renderer_write_axis_tlast(renderer_write_axis_tlast),
        .renderer_write_axis_addr(renderer_write_axis_addr),
        .renderer_write_finished(renderer_write_finished),

        //renderer read request
        .renderer_read_request_axis_valid(renderer_read_request_axis_valid),
        .renderer_read_request_axis_ready(renderer_read_request_axis_ready),
        .renderer_read_request_axis_addr(renderer_read_request_axis_addr),
        .renderer_read_request_axis_len(renderer_read_request_axis_len),

        // renderer read response
        .renderer_read_response_axis_valid(renderer_read_response_axis_valid),
        .renderer_read_response_axis_tlast(renderer_read_response_axis_tlast),
        .renderer_read_response_axis_data(renderer_read_response_axis_data),
        .renderer_read_response_axis_af(renderer_read_response_axis_af),

        //laser write
        .laser_write_axis_data(laser_write_axis_data),
        .laser_write_axis_tlast(laser_write_axis_tlast),
        .laser_write_axis_ready(laser_write_axis_ready),
        .laser_write_axis_valid(laser_write_axis_valid),

        //laser read request
        .laser_read_request_axis_valid(laser_read_request_axis_valid),
        .laser_read_request_axis_ready(laser_read_request_axis_ready),
        .laser_read_request_axis_addr(laser_read_request_axis_addr),
        .laser_read_request_axis_len(laser_read_request_axis_len),

        // laser read response
        .laser_read_response_axis_valid(laser_read_response_axis_valid),
        .laser_read_response_axis_tlast(laser_read_response_axis_tlast),
        .laser_read_response_axis_data(laser_read_response_axis_data),
        .laser_read_response_axis_ready(laser_read_response_axis_ready),


        // memory clock and rst stuff
        .clk_controller(clk_controller),
        .clk_ddr3(clk_ddr3),
        .clk_ddr3_90(clk_ddr3_90),
        .i_ref_clk(i_ref_clk),
        .i_rst(sys_rst_controller),
        .ddr3_clk_locked(ddr3_clk_locked),

        // ddr3 connections
        .ddr3_dq(ddr3_dq),
        .ddr3_dqs_n(ddr3_dqs_n),
        .ddr3_dqs_p(ddr3_dqs_p),
        .ddr3_addr(ddr3_addr),
        .ddr3_ba(ddr3_ba),
        .ddr3_ras_n(ddr3_ras_n),
        .ddr3_cas_n(ddr3_cas_n),
        .ddr3_we_n(ddr3_we_n),
        .ddr3_reset_n(ddr3_reset_n),
        .ddr3_clk_p(ddr3_clk_p),
        .ddr3_clk_n(ddr3_clk_n),
        .ddr3_clke(ddr3_clke),
        .ddr3_dm(ddr3_dm),
        .ddr3_odt(ddr3_odt)

    );


    /// renderer pipeline

    //view rotation inputs
    logic [1:0] rotate_counter_clockwise_buffer;
    logic [1:0] rotate_clockwise_buffer;

    always_ff @(posedge clk_controller) begin
        rotate_clockwise_buffer  <= {btn[3], rotate_clockwise_buffer[1]};
        rotate_counter_clockwise_buffer  <= {btn[2], rotate_counter_clockwise_buffer[1]};
    end

    // instantiate renderer

    renderer renderer_inst(
        .clk(clk_controller),
        .rst(sys_rst_controller),

        .btn_cw(rotate_clockwise_buffer[0]),
        .btn_ccw(rotate_counter_clockwise_buffer[0]),

        // point counts
        .running_count(points_live_point_count),
        .final_count(points_words_written_count),

        // read points
        .rd_req_addr(renderer_read_request_axis_addr),
        .rd_req_len(renderer_read_request_axis_len),
        .rd_req_valid(renderer_read_request_axis_valid),
        .rd_req_ready(renderer_read_request_axis_ready),
        .rd_resp_data(renderer_read_response_axis_data),
        .rd_resp_valid(renderer_read_response_axis_valid),
        .rd_resp_af(renderer_read_response_axis_af),

        // write points
        .wr_data(renderer_write_axis_data),
        .wr_addr(renderer_write_axis_addr),
        .wr_last(renderer_write_axis_tlast),
        .wr_valid(renderer_write_axis_valid),
        .wr_ready(renderer_write_axis_ready),
        .write_finished(renderer_write_finished),

        .back_block(1),
        .swap()
    );

    //split fame_buff into 3 8 bit color channels (5:6:5 adjusted accordingly)
    //remapped frame_buffer outputs with 8 bits for r, g, b
    logic [7:0] fb_red, fb_green, fb_blue;
    always_ff @(posedge clk_pixel)begin
      fb_red <= {frame_buff_dram[15:11],3'b0};
      fb_green <= {frame_buff_dram[10:5], 2'b0};
      fb_blue <= {frame_buff_dram[4:0],3'b0};
    end


    // HDMI video signal generator
    video_sig_gen vsg(
        .pixel_clk(clk_pixel),
        .rst(sys_rst_pixel),
        .h_count(h_count_hdmi),
        .v_count(v_count_hdmi),
        .v_sync(v_sync_hdmi),
        .h_sync(h_sync_hdmi),
        .new_frame(new_frame_hdmi),
        .active_draw(active_draw_hdmi),
        .frame_count(frame_count_hdmi)
    );

    logic [1:0] view_sw_buf; 
    always_ff @(posedge clk_pixel) begin
        view_sw_buf <= {sw[1], view_sw_buf[1]};
    end

    always_comb begin
        if (!view_sw_buf[0]) begin
            red = fb_red;
            green = fb_green;
            blue = fb_blue;
        end else if (on_stripe) begin 
            red = 8'h00; 
            green = 8'hFF; 
            blue = 8'h00;
        end else if (cam_in_frame) begin
            red = {cam_fb_raw[15:11], 3'b0}; 
            green = {cam_fb_raw[10:5], 2'b0};
            blue = {cam_fb_raw[4:0], 3'b0};
        end else begin 
            red = 0; 
            green = 0; 
            blue = 0;
        end
    end

    // HDMI Output: just like before!

    logic [9:0] tmds_10b [0:2]; //output of each TMDS encoder!
    logic       tmds_signal [2:0]; //output of each TMDS serializer!

    //three tmds_encoders (blue, green, red)
    //note green should have no control signal like red
    //the blue channel DOES carry the two sync signals:
    //  * control[0] = horizontal sync signal
    //  * control[1] = vertical sync signal

    tmds_encoder tmds_red(
        .clk(clk_pixel),
        .rst(sys_rst_pixel),
        .video_data(red),
        .control(2'b0),
        .video_enable(active_draw_hdmi),
        .tmds(tmds_10b[2])
    );
    tmds_encoder tmds_green(
        .clk(clk_pixel),
        .rst(sys_rst_pixel),
        .video_data(green),
        .control(2'b0),
        .video_enable(active_draw_hdmi),
        .tmds(tmds_10b[1])
    );
    tmds_encoder tmds_blue(
        .clk(clk_pixel),
        .rst(sys_rst_pixel),
        .video_data(blue),
        .control({v_sync_hdmi,h_sync_hdmi}),
        .video_enable(active_draw_hdmi),
        .tmds(tmds_10b[0])
    );


    //three tmds_serializers (blue, green, red):
    //MISSING: two more serializers for the green and blue tmds signals.
    tmds_serializer red_ser(
        .clk_pixel(clk_pixel),
        .clk_5x(clk_5x),
        .rst(sys_rst_pixel),
        .tmds_in(tmds_10b[2]),
        .tmds_out(tmds_signal[2])
    );
    tmds_serializer green_ser(
        .clk_pixel(clk_pixel),
        .clk_5x(clk_5x),
        .rst(sys_rst_pixel),
        .tmds_in(tmds_10b[1]),
        .tmds_out(tmds_signal[1])
    );
    tmds_serializer blue_ser(
        .clk_pixel(clk_pixel),
        .clk_5x(clk_5x),
        .rst(sys_rst_pixel),
        .tmds_in(tmds_10b[0]),
        .tmds_out(tmds_signal[0])
    );

    //output buffers generating differential signals:
    //three for the r,g,b signals and one that is at the pixel clock rate
    //the HDMI receivers use recover logic coupled with the control signals asserted
    //during blanking and sync periods to synchronize their faster bit clocks off
    //of the slower pixel clock (so they can recover a clock of about 742.5 MHz from
    //the slower 74.25 MHz clock)
    OBUFDS OBUFDS_blue (.I(tmds_signal[0]), .O(hdmi_tx_p[0]), .OB(hdmi_tx_n[0]));
    OBUFDS OBUFDS_green(.I(tmds_signal[1]), .O(hdmi_tx_p[1]), .OB(hdmi_tx_n[1]));
    OBUFDS OBUFDS_red  (.I(tmds_signal[2]), .O(hdmi_tx_p[2]), .OB(hdmi_tx_n[2]));
    OBUFDS OBUFDS_clock(.I(clk_pixel), .O(hdmi_clk_p), .OB(hdmi_clk_n));


    // Nothing To Touch Down Here:
    // register writes to the camera

    // The OV5640 has an I2C bus connected to the board, which is used
    // for setting all the hardware settings (gain, white balance,
    // compression, image quality, etc) needed to start the camera up.
    // We've taken care of setting these all these values for you:
    // "rom.mem" holds a sequence of bytes to be sent over I2C to get
    // the camera up and running, and we've written a design that sends
    // them just after a reset completes.

    // If the camera is not giving data, press your reset button.

    logic  busy, bus_active;
    logic  cr_init_valid, cr_init_ready;

    logic request_config;

    localparam DELAY_CLOCK_CYCLES = 200_000_000 * 1;
    logic [$clog2(DELAY_CLOCK_CYCLES):0] count_delay;

    logic [1:0] camera_setup_btn_buf;

    always_ff @(posedge clk_camera) begin

        // synchronizer buffers for sw[0]
        camera_setup_btn_buf <= {sw[0], camera_setup_btn_buf[1]};

        // baby state machine; delay 1 second after button press, then inititate I2C command sequence
        if (sys_rst_camera) begin
            request_config <= 1'b0;
            cr_init_valid  <= 1'b0;
            count_delay <= 'b0;
        end else if (camera_setup_btn_buf[0]) begin // when sw[0] gets pressed
            request_config <= 1'b1;
            cr_init_valid  <= 1'b0;
            count_delay <= 'b0;
        end else if (request_config) begin
            if (count_delay >= DELAY_CLOCK_CYCLES) begin
                cr_init_valid  <= 1'b1;
                request_config <= 1'b0;
                count_delay <= 'b0;
            end else begin
                count_delay <= count_delay + 1;
            end
        end else if (cr_init_valid && cr_init_ready) begin
            cr_init_valid <= 1'b0;
            count_delay <= 'b0;
        end
    end

    logic [23:0] bram_dout;
    logic [7:0]  bram_addr;

    // ROM holding pre-built camera settings to send
    // Filename defining the commands we send to the camera on startup
    localparam CAMERA_SETTINGS_FILE = "rom.mem";
    xilinx_single_port_ram_read_first
    #(
        .RAM_WIDTH(24),
        .RAM_DEPTH(256),
        .RAM_PERFORMANCE("HIGH_PERFORMANCE"),
        .INIT_FILE(CAMERA_SETTINGS_FILE)
    ) registers
    (
        .addra(bram_addr),     // Address bus, width determined from RAM_DEPTH
        .dina(24'b0),          // RAM input data, width determined from RAM_WIDTH
        .clka(clk_camera),     // Clock
        .wea(1'b0),            // Write enable
        .ena(1'b1),            // RAM Enable, for additional power savings, disable port when not in use
        .rsta(sys_rst_camera), // Output reset (does not affect memory contents)
        .regcea(1'b1),         // Output register enable
        .douta(bram_dout)      // RAM output data, width determined from RAM_WIDTH
    );

    logic [23:0] registers_dout;
    logic [7:0]  registers_addr;
    assign registers_dout = bram_dout;
    assign bram_addr = registers_addr;

    logic       con_scl_i, con_scl_o, con_scl_t;
    logic       con_sda_i, con_sda_o, con_sda_t;

    // NOTE these also have pullup specified in the xdc file!
    // access our inouts properly as tri-state pins
    IOBUF IOBUF_scl (.I(con_scl_o), .IO(i2c_scl), .O(con_scl_i), .T(con_scl_t) );
    IOBUF IOBUF_sda (.I(con_sda_o), .IO(i2c_sda), .O(con_sda_i), .T(con_sda_t) );

    // provided module to send data BRAM -> I2C
    camera_registers crw
    (   .clk_in(clk_camera),
        .rst_in(sys_rst_camera),
        .init_valid(cr_init_valid),
        .init_ready(cr_init_ready),
        .scl_i(con_scl_i),
        .scl_o(con_scl_o),
        .scl_t(con_scl_t),
        .sda_i(con_sda_i),
        .sda_o(con_sda_o),
        .sda_t(con_sda_t),
        .bram_dout(registers_dout),
        .bram_addr(registers_addr)
    );
    // a handful of debug signals for writing to registers
    assign rgb0[0] = crw.bus_active;
    assign rgb0[2] = ~clk_camera_locked;
    assign rgb0[1] = 0;
    assign led[0] = ready;
    assign led[1] = capturing;
    assign led[2] = scanning;
    assign led[15:3] =  points_words_written_count[12:0];

endmodule // top_level


`default_nettype wire
