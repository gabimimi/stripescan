`timescale 1ns / 1ps
`default_nettype none

module uart_transmit
  #(
    parameter INPUT_CLOCK_FREQ = 100_000_000,
    parameter BAUD_RATE = 9600
    )
   (
    input wire 	     clk,
    input wire 	     rst,
    input wire [7:0] din,
    input wire 	     trigger,
    output logic     busy,
    output logic     dout
    );

    localparam integer clock_cycles_per_bit = INPUT_CLOCK_FREQ / BAUD_RATE;
    logic [31:0] counter = 0; // counter to keep track of clock cycles
    logic [7:0] saved_din = din;
    logic start = 0;
    logic done = 0;
    logic [2:0] bit_index = 0;
    logic stop_started = 0;


    always_ff @(posedge clk)begin
      if(rst)begin
        busy <= 0;
        dout <= 1;
        counter <= 0;
        start <= 0;
        done <= 0;
        saved_din <= 0;
        bit_index <= 0;
        stop_started <= 0;

      end else if(trigger && busy == 0)begin
        saved_din <= din;
        busy <= 1;
        dout <= 0;
        start <= 1;
      end else if(start)begin
        counter <= counter + 1;
        if(counter == clock_cycles_per_bit-1)begin
          counter <= 0;
          dout <= saved_din[0];
          saved_din <= saved_din >> 1;
          bit_index <= bit_index + 1;

          if(bit_index == 7)begin
            bit_index <= 0;
            start <= 0;
            done <= 1;
          end

        end
      end else if(done)begin
        if(counter == clock_cycles_per_bit-1)begin
          counter <= 0;
          if(stop_started == 0)begin
            stop_started <= 1;
            dout <= 1;
          end
          else begin
            done <= 0;
            busy <= 0;
            stop_started <= 0;
          end
        end
        else begin
          counter <= counter + 1;
        end

      end
      else begin
        busy <= 0;
        dout <= 1;
      end
    end


   // TODO: module to transmit on UART

endmodule // uart_transmit

`default_nettype wire
