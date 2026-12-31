`timescale 1ns / 1ps
`default_nettype none

module command_fifo #(parameter DEPTH=16, parameter WIDTH=16)(
        input wire clk,
        input wire rst,
        input wire write,
        input wire [WIDTH-1:0] command_in,
        output logic full,

        output logic [WIDTH-1:0] command_out,
        input wire read,
        output logic empty
    );

    localparam ptr_bits_needed = $clog2(DEPTH);

    logic [ptr_bits_needed-1:0]   write_pointer;
    logic [ptr_bits_needed-1:0]   read_pointer;
     ////makes BRAM with one unpacked and one packed dimension
    logic [WIDTH-1:0] fifo [DEPTH-1:0];
    // declare size so it can wrap around when adding
    logic [ptr_bits_needed-1:0] next_write_pointer;



    always_comb begin
        full =0;
        empty =0;

        command_out = fifo[read_pointer];
        next_write_pointer = write_pointer +1;

        if(next_write_pointer == read_pointer)begin
            full = 1;
        end else if (write_pointer == read_pointer)begin
            empty =1;
        end
    end


    always_ff @(posedge clk)begin
        if (rst)begin
            write_pointer <= 0;
            read_pointer <= 0;
        end else begin
            if ((write) && (!full))begin
                fifo[write_pointer] <= command_in;
                write_pointer <= write_pointer +1; // here its fine i think because its assigend to a val with fixed size so no wrap arounfd issues
            end

            if ((read) && (!empty)) begin
                read_pointer <= read_pointer +1;
            end
        end
    end

endmodule
`default_nettype wire
