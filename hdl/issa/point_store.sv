`timescale 1ns / 1ps
`default_nettype none

// memory module for scans points
module point_store #( parameter MAX_POINTS = 19200)
    (input wire clk,
    input wire rst,
    input wire clear, // new scan forget old stuff

    //points from camera

    input wire pt_valid,
    output logic pt_ready,
    input wire[63:0] pt_data,
    input wire pt_is_end,
    input wire capture_ok,

    output logic [15:0] point_count,

    // reader interface
    input wire [$clog2(MAX_POINTS)-1:0] read_addr,
    output logic [63:0] read_data // two cycles late
    );

    assign pt_ready = 1; // ram can take ponts in always

    logic [16:0] write_addr;
    logic write_point;
    // stop when it is full
    assign write_point = pt_valid && !pt_is_end && (write_addr != MAX_POINTS);


    evt_counter #(.MAX_COUNT(MAX_POINTS +1)) addr_counter
    (.clk(clk),
    .rst(rst || clear),
    .evt(write_point),
    .count(write_addr));


    // side a writes the points, side b is for the renderer to read them
        xilinx_true_dual_port_read_first_1_clock_ram #(
            .RAM_WIDTH(64),
            .RAM_DEPTH(MAX_POINTS))
        point_ram (
            .clka(clk),
            .addra(write_addr[$clog2(MAX_POINTS)-1:0]),
            .dina(pt_data),
            .wea(write_point),
            .ena(1),
            .regcea(1),
            .rsta(rst),
            .douta(),
            .addrb(read_addr),
            .dinb(0),
            .web(0),
            .enb(1),
            .regceb(1),
            .rstb(rst),
            .doutb(read_data)
        );

    // point cloud only changes when a full valid profile arrives
    always_ff @(posedge clk) begin
        if (rst || clear) begin
            point_count <= 0;
        end else if (pt_valid && pt_is_end && capture_ok) begin
            point_count <= write_addr[15:0];
        end
    end



endmodule
`default_nettype wire
