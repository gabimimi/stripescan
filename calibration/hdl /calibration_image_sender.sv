`timescale 1ns / 1ps
`default_nettype none

// we use this module to calibrate the camera using openCV on the laptop and using lab7, instead
// of changing main repo to accomodate for the camera and uart.
// sends one still camera picture over uart as grey bytes, row by row, for calibration on the laptop

module image_sender #( parameter INPUT_CLOCK_FREQ = 200000000,
        parameter BAUD_RATE = 115200,
        parameter WIDTH = 1280,
        parameter HEIGHT = 720)
        (
        input wire clk,
        input wire rst,

        input wire start,
        input wire camera_valid,
        input wire [10:0] camera_h_count,
        input wire [9:0] camera_v_count,
        input wire [15:0] camera_pixel,

        output logic dout,
        output logic sending
        );

    // camera pixel to one grey byte
    logic [7:0] red, green, blue, grey;
    assign red = {camera_pixel[15:11], 3'b0};
    assign green = {camera_pixel[10:5],2'b0};
    assign blue = {camera_pixel[4:0], 3'b0};

    // calculate grey value from red green and blue
    assign grey = (red + 2 * green + blue) >> 2;

    typedef enum
    {IDLE = 0,
    WAIT_ROW = 1,
    COPY_ROW = 2,
    SEND_ROW = 3} sender_state;

    sender_state state;

    logic [9:0] row; // row being copied or sent
    logic [10:0] column; // column being sent

    // the camera is giving a pixel of the row we want
    logic in_row;
    assign in_row = camera_valid && (camera_v_count == row);

    // holds one row of grey bytes
    logic [7:0] row_buffer [WIDTH-1:0];
    logic [7:0] send_byte;

    always_ff @(posedge clk) begin
        // copy gray version of pixel to  row buffer
        if (in_row && (state == WAIT_ROW || state == COPY_ROW)) begin
            row_buffer[camera_h_count] <= grey;
        end
        //  send byte to transmmitter
        send_byte <= row_buffer[column];
    end

    logic trigger;
    logic busy;

    uart_transmit #(.INPUT_CLOCK_FREQ(INPUT_CLOCK_FREQ), .BAUD_RATE(BAUD_RATE)) transmitter(
        .clk(clk),
        .rst(rst),
        .din(send_byte),
        .trigger(trigger),
        .busy(busy),
        .dout(dout)
    );

    assign sending = (state != IDLE);

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            row <= 0;
            column <= 0;
            trigger <= 0;
        end else begin
            trigger <= 0;

            case (state)
                IDLE: begin
                    if (start) begin
                        row <= 0;
                        state <= WAIT_ROW;
                    end
                end

                // wait for the firstt pixel of the row
                WAIT_ROW: begin
                    if (in_row && camera_h_count == 0) begin
                        state <= COPY_ROW;
                    end
                end

                // wait for the last pixel of the row
                COPY_ROW: begin
                    if (in_row && camera_h_count == WIDTH - 1) begin
                        column <= 0;
                        state <= SEND_ROW;
                    end
                end

                SEND_ROW: begin
                    if (trigger) begin
                        // the transmitter takes this byte now, move on
                        if (column == WIDTH - 1) begin
                            if (row == HEIGHT - 1) begin
                                state <= IDLE;

                            end else begin

                                row <= row + 1;
                                state <= WAIT_ROW;
                            end
                        end else begin

                            column <= column + 1;
                        end
                    end else if (!busy) begin

                        trigger <= 1;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
