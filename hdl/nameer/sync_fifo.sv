`timescale 1ns / 1ps
`default_nettype none
// Single-clock first-word-fall-through FIFO: dout shows the oldest word whenever valid is high,
// rd_en pops it. almost_full rises with AF_SLACK free slots left, so a writer with no
// back-pressure of its own (memory_arbiter's read responses) can stop issuing in time.
module sync_fifo #(
    parameter int WIDTH    = 128,
    parameter int DEPTH    = 64,           // power of two
    parameter int AF_SLACK = 16
) (
    input  wire              clk,
    input  wire              rst,
    input  wire  [WIDTH-1:0] din,
    input  wire              wr_en,
    output logic [WIDTH-1:0] dout,
    output logic             valid,        // not empty
    input  wire              rd_en,
    output logic             almost_full
);
    localparam int AW = $clog2(DEPTH);

    logic [WIDTH-1:0] mem [DEPTH];
    logic [AW:0]      wr_ptr, rd_ptr;      // one extra bit tells full from empty
    logic [AW:0]      count;

    assign count       = wr_ptr - rd_ptr;
    assign valid       = (count != 0);
    assign almost_full = (count >= DEPTH - AF_SLACK);
    assign dout        = mem[rd_ptr[AW-1:0]];

    always_ff @(posedge clk) begin
        if (rst) begin
            wr_ptr <= 0;
            rd_ptr <= 0;
        end else begin
            if (wr_en && count != DEPTH) begin
                mem[wr_ptr[AW-1:0]] <= din;
                wr_ptr <= wr_ptr + 1;
            end
            if (rd_en && valid) rd_ptr <= rd_ptr + 1;
        end
    end
endmodule
`default_nettype wire