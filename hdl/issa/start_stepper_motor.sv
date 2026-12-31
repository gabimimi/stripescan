`timescale 1ns / 1ps
`default_nettype none

module start_stepper_motor #(parameter WAIT_CYCLES =100000)
    (input wire clk,
    input wire rst,
    output logic standby_out,// high driver is on, low is off
    output logic ready

    );

    logic [31:0] count = 0;

    initial standby_out = 0;
    initial ready = 0;

    always_ff @(posedge clk)begin

        if (rst)begin
            count <= 0;
            standby_out <= 0;
            ready <= 0;

        end else if (!ready)begin
            count <= count + 1;
            if (count == WAIT_CYCLES - 1)begin
                standby_out <= 1; // wake it up while  still holding mode pins
            end
            if (count == 2*WAIT_CYCLES - 1)begin
                ready <= 1; // mode is locked in so step and dir are ready to use
            end
        end
    end



endmodule
`default_nettype wire
