`timescale 1ns / 1ps
`default_nettype none
module pipe #(
    parameter int WIDTH  = 1,
    parameter int STAGES = 2
) (
    input  wire              clk,
    input  wire              rst,
    input  wire  [WIDTH-1:0] d_in,
    output logic [WIDTH-1:0] d_out
);
    logic [WIDTH-1:0] stage [STAGES];

    always_ff @(posedge clk) begin
        if (rst) begin
            for (int k = 0; k < STAGES; k++) stage[k] <= 0;
        end else begin
            stage[0] <= d_in;
            for (int k = 1; k < STAGES; k++) stage[k] <= stage[k-1];
        end
    end

    assign d_out = stage[STAGES-1];
endmodule
`default_nettype wire