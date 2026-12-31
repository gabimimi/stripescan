`timescale 1ns / 1ps
`default_nettype none

/*
 * point_stacker, this module will be largely inspired by the stacker module from lab 7 hd cam
 *
 * AXI Stream (approximately) module that takes points from the scanning pipeline
 * and stacks them together into 128 bit words to be sent to Fifo and arbiter to memory. Least significant bytes received first.
 * in our case we are recieving 2, 64 bit points and stacking them into a 128 bit word
 */

module point_stacker #(parameter POINT_IN_LENGTH = 64,
                 parameter POINT_OUT_LENGTH = 128 )(
        input wire           clk,
        input wire           rst,

        // input 64 bit points
        input wire           scan_point_axis_valid,
        output logic         scan_point_axis_ready,
        input wire [POINT_IN_LENGTH-1:0]    scan_point_axis_data,
        input wire scan_point_axis_capture_end, // marks the end of a capture

        // output 128 bit words
        output logic         points_axis_valid,
        input wire           points_axis_ready,
        output logic [POINT_OUT_LENGTH-1:0] points_axis_data,
        output logic         points_axis_tlast,

        // scan done signal from scan_fsm
        input wire scan_done
    );

    localparam POINTS_PER_WORD = POINT_OUT_LENGTH/POINT_IN_LENGTH;


    logic [POINT_OUT_LENGTH-1:0] data_recent;
    logic [$clog2(POINTS_PER_WORD) -1:0]   count; // how many points are already in the word

    // handshake in signal, to take point in
    logic accept_in;
    assign accept_in = scan_point_axis_valid && scan_point_axis_ready && !scan_point_axis_capture_end;

    assign scan_point_axis_ready = (count == POINTS_PER_WORD -1) ? points_axis_ready : 1'b1;

    // handshake out signal to fifo
    logic accept_out;
    assign accept_out = points_axis_ready && points_axis_valid;

    // this is the holding variable, with new point added on top and old one shifted right
    logic [POINT_OUT_LENGTH-1:0] data_shifted;
    assign data_shifted  = {scan_point_axis_data[POINT_IN_LENGTH -1:0], data_recent[POINT_OUT_LENGTH -1:POINT_IN_LENGTH]};


    always_ff @(posedge clk) begin
        if(rst) begin
            data_recent  <= 0;
            count <= 0;
            points_axis_valid <= 0;
        end else begin

            if (accept_out) begin
                points_axis_valid <= 0;
            end

            if (accept_in) begin
                //send point out when full, in our case 2 points
                if (count == POINTS_PER_WORD -1) begin
                    points_axis_data  <= data_shifted;
                    points_axis_tlast <= 0;
                    points_axis_valid <= 1;
                    data_recent <= 0; // clear data holder when word is sent out
                    count <= 0;
                end else begin
                    data_recent <= data_shifted;
                    count <= count +1;
                end

            // scan is done send out last word
            end else if (scan_done) begin
                points_axis_data <= data_recent;
                points_axis_tlast <= 1;
                points_axis_valid <= 1;
                count <= 0;
                data_recent <= 0;
            end
        end
    end
endmodule

`default_nettype wire
