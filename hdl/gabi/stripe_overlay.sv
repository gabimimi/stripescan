`timescale 1ns / 1ps
`default_nettype none

module stripe_overlay #(
    parameter V_RES    = 720,
    parameter FRAC     = 8,
    parameter HALF_W   = 1,
    parameter LATENCY  = 4) (

    input wire              clk_cam,
    input wire              rst_cam,
    input wire              row_valid,
    input wire [9:0]        row_index,
    input wire [10+FRAC:0]  col_q,
    input wire              found,


    input wire              clk_pix,
    input wire              rst_pix,
    input wire              enable,
    input wire [10:0]       h_count,
    input wire [9:0]        v_count,
    input wire              in_frame,
    output logic            on_stripe
);

    logic [11:0] entry;
    logic        e_found;
    logic [10:0] e_col;

    localparam ONE_BLOCK_RAM_FIX = 1024;
    xilinx_true_dual_port_read_first_2_clock_ram #(.RAM_WIDTH(12), .RAM_DEPTH(ONE_BLOCK_RAM_FIX)) mem (
        .addra(row_index),
        .clka(clk_cam),
        .wea(row_valid),
        .dina({found, 
        col_q[10+FRAC:FRAC]}),
        .ena(1'b1), 
        .regcea(1'b1), 
        .rsta(rst_cam),
        .douta(),
        .addrb(v_count),
        .clkb(clk_pix),
        .web(1'b0), .dinb(12'b0),
        .enb(1'b1), .regceb(1'b1), .rstb(rst_pix),
        .doutb(entry)
    );
    assign e_found = entry[11];
    assign e_col   = entry[10:0];

    logic hit;
    always_comb begin
        hit = enable && in_frame && e_found &&
              (h_count + HALF_W >= e_col) && (h_count <= e_col + HALF_W);
    end

    generate
        if (LATENCY == 0) begin : g_nodelay
            assign on_stripe = hit;
        end else begin : g_delay
            logic [LATENCY-1:0] pipe;
            always_ff @(posedge clk_pix) begin
                if (rst_pix) begin
                    pipe <= '0;
                end else begin
                    pipe[0] <= hit;
                    for (int i = 1; i < LATENCY; i++) begin 
                        pipe[i] <= pipe[i-1];
                    end
                end
            end
            assign on_stripe = pipe[LATENCY-1];
        end
    endgenerate

endmodule

`default_nettype wire
