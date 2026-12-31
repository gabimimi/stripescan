`timescale 1ns / 1ps
`default_nettype none
module depth_test #(
    parameter int FB_W           = 1280,
    parameter int STRIP_ROWS     = 30,
    parameter int FB_AW          = $clog2(FB_W * STRIP_ROWS),
    parameter bit NEAR_IS_LARGER = 1'b1        // 1 = larger depth = nearer the viewer (for possible convention mismatches or errors between renderer and camera pipelines)
) (
    input  wire                     clk,
    input  wire                     rst,

    // screen point in (from project)
    input  wire  signed [12:0]      sx,
    input  wire  signed [12:0]      sy,
    input  wire  signed [15:0]      depth,
    input  wire         [15:0]      rgb,
    input  wire                     in_valid,
    input  wire                     in_last,
    input  wire  [9:0]              strip_top, // first screen row of the current strip

    // depth BRAM read port (2-cycle latency)
    output logic [FB_AW-1:0]        depth_rd_addr,
    input  wire  signed [15:0]      depth_rd_data,

    // write to strip buffer (colour + depth)
    output logic [FB_AW-1:0]        wr_addr,
    output logic [15:0]             color_wr_data,
    output logic signed [15:0]      depth_wr_data,
    output logic                    wr_en,

    output logic                    done // 1-cycle pulse after the last point
);
    localparam int READ_LATENCY = 2;
    localparam int HISTORY = READ_LATENCY + 1; // writes the BRAM read can miss
    localparam int ADDR_STAGES = 1; // address registered before the BRAM (trying to meet timing)

    logic on_screen;
    logic [FB_AW-1:0] addr;
    logic [FB_AW-1:0] addr_q;

    logic valid_s2, last_s2;
    logic [FB_AW-1:0] addr_s2;
    logic signed [15:0] depth_s2;
    logic [15:0] rgb_s2;


    logic hist_wrote [HISTORY];
    logic [FB_AW-1:0] hist_addr  [HISTORY];
    logic signed [15:0] hist_depth [HISTORY];

    logic signed [15:0] stored_depth; // BRAM value, or the newest matching forwarded write
    logic is_nearer;


    logic signed [13:0] local_y; // sy relative to the strip. 1 bit wider so the subtract can't overflow
    assign local_y = sy - $signed({1'b0, strip_top});
    assign on_screen = (sx >= 0) && (sx < FB_W) &&
                       (local_y >= 0) && (local_y < STRIP_ROWS);
    assign addr = FB_AW'(local_y) * FB_W + FB_AW'(sx);
    assign depth_rd_addr = addr_q;  

    pipe #(.WIDTH(2 + FB_AW + 32), .STAGES(ADDR_STAGES + READ_LATENCY)) delay (
        .clk(clk), .rst(rst),
        .d_in ({in_valid && on_screen, in_last, addr, depth, rgb}),
        .d_out({valid_s2, last_s2, addr_s2, depth_s2, rgb_s2})
    );

    always_comb begin
        stored_depth = depth_rd_data;
        for (int i = HISTORY - 1; i >= 0; i--) begin
            if (hist_wrote[i] && (hist_addr[i]) == addr_s2) begin
                stored_depth = hist_depth[i];
            end
        end
        is_nearer = NEAR_IS_LARGER ? (depth_s2 > stored_depth) : (depth_s2 < stored_depth);
    end
    
    always_ff @(posedge clk) begin
        if (rst) begin
            wr_en <= 0;
            done  <= 0;
            for (int i = 0; i < HISTORY; i++) hist_wrote[i] <= 0;
        end else begin      
            addr_q <= addr;   
            wr_en <= valid_s2 && is_nearer;
            wr_addr <= addr_s2;
            color_wr_data <= rgb_s2;
            depth_wr_data <= depth_s2;
            done <= last_s2;

            hist_wrote[0] <= valid_s2 && is_nearer; // same condition as wr_en
            hist_addr[0]  <= addr_s2;
            hist_depth[0] <= depth_s2;

            for (int i = 1; i < HISTORY; i++) begin // shift older entries down
                hist_wrote[i] <= hist_wrote[i-1];
                hist_addr[i]  <= hist_addr[i-1];
                hist_depth[i] <= hist_depth[i-1];
            end
        end
    end

endmodule
`default_nettype wire