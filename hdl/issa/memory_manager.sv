`timescale 1ns / 1ps
`default_nettype none
/*

 This module connects the points, laser and rendering pipelines to the ddr3 memory controller through memory arbiter.

 this module is inspired by/ ported from the high_definition_frame_buffer.sv module in lab 7 hd
 */
module memory_manager  #(parameter POINT_IN_LENGTH = 64)(

    // points in, data from points pipeline
    input wire           clk_100,
    input wire            sys_rst_100,
    input wire           scan_point_axis_valid,
    output logic         scan_point_axis_ready,
    input wire [POINT_IN_LENGTH-1:0]    scan_point_axis_data,
    input wire scan_point_axis_capture_end, // marks the end of a capture
    input wire scan_done, // marks the end of a scan

    //point write status
    output logic [16:0] points_words_written_count, // number of words written to memory for renderer to retrieve
    output logic        points_write_finished,
    output logic [16:0] points_live_point_count,

    // renderer write, words coming in from the renderer each with address to write to.
    //Memory clock domain
    input wire [127:0] renderer_write_axis_data,
    input wire [23:0] renderer_write_axis_addr,
    input wire        renderer_write_axis_tlast,
    input wire        renderer_write_axis_valid,
    output logic      renderer_write_axis_ready,
    output logic      renderer_write_finished, // toggle when write is done

    // renderer read  requests coming in from the renderer
    input wire [23:0] renderer_read_request_axis_addr,
    input wire [15:0] renderer_read_request_axis_len,
    input wire        renderer_read_request_axis_valid,
    output logic      renderer_read_request_axis_ready,

    // renderer read, responses going back out to the renderer
    output logic[127:0] renderer_read_response_axis_data,
    output logic        renderer_read_response_axis_tlast,
    output logic        renderer_read_response_axis_valid,
    input wire          renderer_read_response_axis_af, // almost full signal to check for space for read response


    // display out, data to HDMI display pipeline
    input wire          clk_pixel,
    input wire          sys_rst_pixel,
    input wire          active_draw_hdmi,
    input wire [10:0]   h_count_hdmi,
    input wire [9:0]   v_count_hdmi,
    output logic [15:0] frame_buff_dram,

    // camera clock and reset
    input wire          clk_camera,
    input wire          sys_rst_camera,

    // laser write,
    // laser on rows coming in from scanning pipeline
    input wire [127:0] laser_write_axis_data,
    input wire         laser_write_axis_tlast,
    input wire         laser_write_axis_valid,
    output logic       laser_write_axis_ready,

    // laser read, requests coming in from scanning pipeline
    input wire [16:0] laser_read_request_axis_addr,
    input wire [15:0] laser_read_request_axis_len,
    input wire        laser_read_request_axis_valid,
    output logic      laser_read_request_axis_ready,

    //laser request going back out to scaniing pipeline
    output logic [127:0]   laser_read_response_axis_data,
    output logic           laser_read_response_axis_tlast,
    output logic           laser_read_response_axis_valid,
    input wire             laser_read_response_axis_ready,

    // Clock/reset signals for UberDDR controller
    input wire          clk_controller,
    input wire          clk_ddr3,
    input wire          clk_ddr3_90,
    input wire          i_ref_clk,
    input wire          i_rst,
    input wire          ddr3_clk_locked,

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

    logic [127:0] points_axis_tdata;
    logic         points_axis_tlast;
    logic         points_axis_tready;
    logic         points_axis_tvalid;

    // takes our 64 bit points and stacks them into 128 bit messages to write to DRAM
    point_stacker #(.POINT_IN_LENGTH(POINT_IN_LENGTH)) point_stacker_inst(
        .clk(clk_100),
        .rst(sys_rst_100),
        .scan_point_axis_valid(scan_point_axis_valid),
        .scan_point_axis_ready(scan_point_axis_ready),
        .scan_point_axis_data(scan_point_axis_data),
        .scan_point_axis_capture_end(scan_point_axis_capture_end),
        .scan_done(scan_done),
        .points_axis_valid(points_axis_tvalid),
        .points_axis_ready(points_axis_tready),
        .points_axis_data(points_axis_tdata),
        .points_axis_tlast(points_axis_tlast)
    );


    /// points fifo

    logic [127:0] points_memclk_axis_tdata;
    logic         points_memclk_axis_tlast;
    logic         points_memclk_axis_tready;
    logic         points_memclk_axis_tvalid;

    // queue of 128 bit words, crosses clock domains from scan clock to memory clock of 83.333MHz
    clockdomain_fifo points_fifo(
        .sender_rst(sys_rst_100),

        .sender_clk(clk_100),
        .sender_axis_tvalid(points_axis_tvalid),
        .sender_axis_tready(points_axis_tready),
        .sender_axis_tdata(points_axis_tdata),
        .sender_axis_tlast(points_axis_tlast),

        .receiver_clk(clk_controller),
        .receiver_axis_tvalid(points_memclk_axis_tvalid),
        .receiver_axis_tready(points_memclk_axis_tready),
        .receiver_axis_tdata(points_memclk_axis_tdata),
        .receiver_axis_tlast(points_memclk_axis_tlast),
        .receiver_axis_prog_empty()
    );

    ///s
    // laser write fifo

    logic [127:0] laser_write_memclk_axis_tdata;
    logic         laser_write_memclk_axis_tlast;
    logic         laser_write_memclk_axis_tready;
    logic         laser_write_memclk_axis_tvalid;


    clockdomain_fifo laser_write_fifo(
        .sender_rst(sys_rst_camera),

        .sender_clk(clk_camera),
        .sender_axis_tvalid(laser_write_axis_valid),
        .sender_axis_tready(laser_write_axis_ready),
        .sender_axis_tdata(laser_write_axis_data),
        .sender_axis_tlast(laser_write_axis_tlast),

        .receiver_clk(clk_controller),
        .receiver_axis_tvalid(laser_write_memclk_axis_tvalid),
        .receiver_axis_tready(laser_write_memclk_axis_tready),
        .receiver_axis_tdata(laser_write_memclk_axis_tdata),
        .receiver_axis_tlast(laser_write_memclk_axis_tlast),
        .receiver_axis_prog_empty()
    );

    ///

    // laser read request fifo


    logic [127:0] laser_read_request_memclk_axis_tdata;
    logic laser_read_request_memclk_axis_tready;
    logic laser_read_request_memclk_axis_tvalid;

    clockdomain_fifo laser_read_request_fifo(
        .sender_rst(sys_rst_camera),

        .sender_clk(clk_camera),
        .sender_axis_tvalid(laser_read_request_axis_valid),
        .sender_axis_tready(laser_read_request_axis_ready),
        .sender_axis_tdata({95'b0, laser_read_request_axis_addr, laser_read_request_axis_len}),
        .sender_axis_tlast(0),

        .receiver_clk(clk_controller),
        .receiver_axis_tvalid(laser_read_request_memclk_axis_tvalid),
        .receiver_axis_tready(laser_read_request_memclk_axis_tready),
        .receiver_axis_tdata(laser_read_request_memclk_axis_tdata),
        .receiver_axis_tlast(),
        .receiver_axis_prog_empty()
    );

    // display and laser response declerations

    logic [127:0] display_memclk_axis_tdata;
    logic         display_memclk_axis_tlast;
    logic         display_memclk_axis_tready;
    logic         display_memclk_axis_tvalid;
    logic         display_memclk_axis_prog_full;

    logic [127:0] laser_read_response_memclk_axis_tdata;
    logic         laser_read_response_memclk_axis_tlast;
    logic         laser_read_response_memclk_axis_tvalid;
    logic         laser_read_response_memclk_axis_prog_full;

    // Input/Output signals to drive the UberDDR3 memory controller
    // the arbiter uses a state machine and the FIFOs to determine these signals
    logic [23:0]  memrequest_addr;
    logic         memrequest_en;
    logic [127:0] memrequest_write_data;
    logic         memrequest_write_enable;
    logic [127:0] memrequest_resp_data;
    logic         memrequest_complete;
    logic	      memrequest_busy;

    // memory arbiter shares ddr3 memory between stakeholders and builds requests for uberddr3 controller
    memory_arbiter memory_arbiter_inst(
        .memrequest_addr         (memrequest_addr),
        .memrequest_en           (memrequest_en),
        .memrequest_write_data   (memrequest_write_data[127:0]),
        .memrequest_write_enable (memrequest_write_enable),

        .clk                     (clk_controller),
        .rst                     (i_rst),
        .memrequest_resp_data    (memrequest_resp_data[127:0]),
        .memrequest_busy         (memrequest_busy),
        .memrequest_complete     (memrequest_complete),

        .points_axis_data        (points_memclk_axis_tdata),
        .points_axis_tlast       (points_memclk_axis_tlast),
        .points_axis_valid       (points_memclk_axis_tvalid),
        .points_axis_ready       (points_memclk_axis_tready),
        .points_words_written_count(points_words_written_count),
        .points_write_finished(points_write_finished),
        .points_live_point_count(points_live_point_count),

        .display_read_axis_data         (display_memclk_axis_tdata),
        .display_read_axis_tlast        (display_memclk_axis_tlast),
        .display_read_axis_valid        (display_memclk_axis_tvalid),
        .display_read_axis_af           (display_memclk_axis_prog_full),

        .renderer_write_axis_data(renderer_write_axis_data),
        .renderer_write_axis_addr(renderer_write_axis_addr),
        .renderer_write_axis_tlast(renderer_write_axis_tlast),
        .renderer_write_axis_valid(renderer_write_axis_valid),
        .renderer_write_axis_ready(renderer_write_axis_ready),
        .renderer_write_finished(renderer_write_finished),

        .renderer_read_request_axis_addr(renderer_read_request_axis_addr),
        .renderer_read_request_axis_len(renderer_read_request_axis_len),
        .renderer_read_request_axis_valid(renderer_read_request_axis_valid),
        .renderer_read_request_axis_ready(renderer_read_request_axis_ready),

        .renderer_read_response_axis_data(renderer_read_response_axis_data),
        .renderer_read_response_axis_tlast(renderer_read_response_axis_tlast),
        .renderer_read_response_axis_valid(renderer_read_response_axis_valid),
        .renderer_read_response_axis_af(renderer_read_response_axis_af),

        .laser_write_axis_data(laser_write_memclk_axis_tdata),
        .laser_write_axis_tlast(laser_write_memclk_axis_tlast),
        .laser_write_axis_valid(laser_write_memclk_axis_tvalid),
        .laser_write_axis_ready(laser_write_memclk_axis_tready),

        .laser_read_request_axis_addr(laser_read_request_memclk_axis_tdata[32:16]),
        .laser_read_request_axis_len(laser_read_request_memclk_axis_tdata[15:0]),
        .laser_read_request_axis_valid(laser_read_request_memclk_axis_tvalid),
        .laser_read_request_axis_ready(laser_read_request_memclk_axis_tready),

        .laser_read_response_axis_af(laser_read_response_memclk_axis_prog_full),
        .laser_read_response_axis_data(laser_read_response_memclk_axis_tdata),
        .laser_read_response_axis_tlast(laser_read_response_memclk_axis_tlast),
        .laser_read_response_axis_valid(laser_read_response_memclk_axis_tvalid)

    );

    ddr3_top #(
        .CONTROLLER_CLK_PERIOD(12_000), //ps, clock period of the controller interface
        .DDR3_CLK_PERIOD(3_000), //ps, clock period of the DDR3 RAM device (must be 1/4 of the CONTROLLER_CLK_PERIOD)
        .ROW_BITS(14), //width of row address
        .COL_BITS(10), //width of column address
        .BA_BITS(3), //width of bank address
        .BYTE_LANES(2), //number of DDR3 modules to be controlled
        .AUX_WIDTH(16), //width of aux line (must be >= 4)
        .WB2_ADDR_BITS(32), //width of 2nd wishbone address bus
        .WB2_DATA_BITS(32), //width of 2nd wishbone data bus
        .MICRON_SIM(0), //enable faster simulation for micron ddr3 model (shorten POWER_ON_RESET_HIGH and INITIAL_CKE_LOW)
        .ODELAY_SUPPORTED(0), //set to 1 when ODELAYE2 is supported
        .SECOND_WISHBONE(0), //set to 1 if 2nd wishbone is needed
        .ECC_ENABLE(0), // set to 1 or 2 to add ECC (1 = Side-band ECC per burst, 2 = Side-band ECC per 8 bursts , 3 = Inline ECC )
        .WB_ERROR(0) // set to 1 to support Wishbone error (asserts at ECC double bit error)
      ) ddr3_top
      (
        //clock and reset
        .i_controller_clk(clk_controller),
        .i_ddr3_clk(clk_ddr3), //i_controller_clk has period of CONTROLLER_CLK_PERIOD, i_ddr3_clk has period of DDR3_CLK_PERIOD
        .i_ref_clk(i_ref_clk),
        .i_ddr3_clk_90(clk_ddr3_90),
        .i_rst_n(!i_rst && ddr3_clk_locked),

        // Inputs
        .i_wb_cyc(1), //bus cycle active (1 = normal operation, 0 = all ongoing transaction are to be cancelled)
        .i_wb_stb(memrequest_en), //request a transfer
        .i_wb_we(memrequest_write_enable), //write-enable (1 = write, 0 = read)
        .i_wb_addr(memrequest_addr), //burst-addressable {row,bank,col}
        .i_wb_data(memrequest_write_data), //write data, for a 4:1 controller data width is 8 times the number of pins on the device
        .i_wb_sel(16'hffff), //byte strobe for write (1 = write the byte)
        .i_aux(memrequest_write_enable), //for AXI-interface compatibility (given upon strobe)

        // Outputs
        .o_wb_stall(memrequest_busy), //1 = busy, cannot accept requests
        .o_wb_ack(memrequest_complete), //1 = read/write request has completed
        .o_wb_err(), //1 = Error due to ECC double bit error (fixed to 0 if WB_ERROR = 0)
        .o_wb_data(memrequest_resp_data), //read data, for a 4:1 controller data width is 8 times the number of pins on the device
        .o_aux(),

        // DDR3 I/O Interface
        .o_ddr3_clk_p(ddr3_clk_p),
        .o_ddr3_clk_n(ddr3_clk_n),
        .o_ddr3_reset_n(ddr3_reset_n),
        .o_ddr3_cke(ddr3_clke), // CKE
        .o_ddr3_cs_n(), // chip select signal (controls rank 1 only) tied to 0 on this board by default.
        .o_ddr3_ras_n(ddr3_ras_n), // RAS#
        .o_ddr3_cas_n(ddr3_cas_n), // CAS#
        .o_ddr3_we_n(ddr3_we_n), // WE#
        .o_ddr3_addr(ddr3_addr),
        .o_ddr3_ba_addr(ddr3_ba),
        .io_ddr3_dq(ddr3_dq),
        .io_ddr3_dqs(ddr3_dqs_p),
        .io_ddr3_dqs_n(ddr3_dqs_n),
        .o_ddr3_dm(ddr3_dm),
        .o_ddr3_odt(ddr3_odt), // on-die termination
        .o_debug1()
        //.o_debug1(o_debug1)
      );


    logic [127:0] display_axis_tdata;
    logic         display_axis_tlast;
    logic         display_axis_tready;
    logic         display_axis_tvalid;

    clockdomain_fifo display_fifo(
        .sender_rst(i_rst),
        .sender_clk(clk_controller),
        .sender_axis_tvalid(display_memclk_axis_tvalid),
        .sender_axis_tready(display_memclk_axis_tready),
        .sender_axis_tdata(display_memclk_axis_tdata),
        .sender_axis_tlast(display_memclk_axis_tlast),
        .sender_axis_prog_full(display_memclk_axis_prog_full),

        .receiver_clk(clk_pixel),
        .receiver_axis_tvalid(display_axis_tvalid),
        .receiver_axis_tready(display_axis_tready),
        .receiver_axis_tdata(display_axis_tdata),
        .receiver_axis_tlast(display_axis_tlast),
        .receiver_axis_prog_empty()
    );


    clockdomain_fifo laser_read_response_fifo(
        .sender_rst(i_rst),
        .sender_clk(clk_controller),
        .sender_axis_tvalid(laser_read_response_memclk_axis_tvalid),
        .sender_axis_tready(),
        .sender_axis_tdata(laser_read_response_memclk_axis_tdata),
        .sender_axis_tlast(laser_read_response_memclk_axis_tlast),
        .sender_axis_prog_full(laser_read_response_memclk_axis_prog_full),

        .receiver_clk(clk_camera),
        .receiver_axis_tvalid(laser_read_response_axis_valid),
        .receiver_axis_tready(laser_read_response_axis_ready),
        .receiver_axis_tdata(laser_read_response_axis_data),
        .receiver_axis_tlast(laser_read_response_axis_tlast),
        .receiver_axis_prog_empty()
    );

    logic frame_buff_tvalid;
    logic frame_buff_tready;
    logic [15:0] frame_buff_tdata;
    logic        frame_buff_tlast;

    unstacker unstacker_inst(
        .clk(clk_pixel),
        .rst(sys_rst_pixel),
        .chunk_tvalid(display_axis_tvalid),
        .chunk_tready(display_axis_tready),
        .chunk_tdata(display_axis_tdata),
        .chunk_tlast(display_axis_tlast),
        .pixel_tvalid(frame_buff_tvalid),
        .pixel_tready(frame_buff_tready),
        .pixel_tdata(frame_buff_tdata),
        .pixel_tlast(frame_buff_tlast)
    );

    always_comb begin
        frame_buff_tready = active_draw_hdmi && ((!frame_buff_tlast) || ((h_count_hdmi == 1279) && (v_count_hdmi == 719))); //
    end

    assign frame_buff_dram = frame_buff_tvalid ? frame_buff_tdata : 16'h2277;

endmodule

`default_nettype wire
