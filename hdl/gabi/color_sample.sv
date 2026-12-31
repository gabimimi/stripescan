`timescale 1ns / 1ps
`default_nettype none

module color_sample #(
    parameter H_RES      = 1280,
    parameter ROW_STRIDE = 3,
    parameter MAX_PTS    = 240,
    parameter FRAC       = 8
)(
    input wire                 clk,
    input wire                 rst,

    input wire                 laser_on,
    input wire                 capturing,
    input wire                 point_valid,
    input wire                 point_usable_now,
    input wire signed [15:0]   x, y, z,
    input wire [9:0]           row_in,
    input wire [10+FRAC:0]     col_in,

    input wire                 pixel_valid,
    input wire [10:0]          pixel_h,
    input wire [15:0]          pixel_rgb,

    input wire                 frame_end,
    input wire                 frame_ok,

    output logic               out_valid,
    output logic [15:0]        rgb_out,
    output logic signed [15:0] x_out, y_out, z_out,
    output logic               out_end,
    output logic               end_word_value
);

    localparam ADDRESSWIDTH = $clog2(MAX_PTS);

    typedef enum logic [1:0] {IDLE, STORE, SAMPLE, DRAIN} state_t;
    state_t state;

    // one slot per kept row
    logic [47:0] mem_xyz [0:MAX_PTS-1];
    logic [10:0] mem_col [0:MAX_PTS-1];
    logic [15:0] mem_rgb [0:MAX_PTS-1];
    logic mem_vld [0:MAX_PTS-1];

    logic [ADDRESSWIDTH-1:0] pt_slot; //slot for incoming point
    logic [ADDRESSWIDTH-1:0] row_slot; //slot for row streaming now
    logic [1:0] phase; // rows since the last kept one
    logic row_kept; 
    logic row_armed; // kept row has a point
    logic [10:0] row_col; //column to sample on this row
    logic setup; // read the slot's column next cycle
    logic [ADDRESSWIDTH:0] idx;
    logic drain_ok;
    integer i;

    always_ff @(posedge clk) begin
        out_valid <= 1'b0;
        out_end   <= 1'b0;
        pt_slot <= row_in / ROW_STRIDE;

        if (rst) begin
            state <= IDLE;
            idx <= 0; drain_ok <= 1'b0;
            end_word_value <= 1'b0;
            row_slot <= 0; 
            phase <= 0; 
            row_kept <= 1'b0; 
            row_armed <= 1'b0; 
            setup <= 1'b0;

        end else begin
            case (state)

                IDLE: begin
                    if (capturing) begin
                        if (laser_on) begin
                            for (i = 0; i < MAX_PTS; i = i + 1) begin 
                                mem_vld[i] <= 1'b0;
                            end 
                            state <= STORE;
                        end else begin
                            row_slot <= 0; 
                            phase <= 0; 
                            row_kept <= 1'b1; 
                            setup <= 1'b1;
                            state <= SAMPLE;
                        end
                    end
                end

                STORE: begin
                    if (point_valid) begin
                        mem_xyz[pt_slot] <= {x, y, z};
                        mem_col[pt_slot] <= col_in[10+FRAC:FRAC];
                        mem_vld[pt_slot] <= point_usable_now;
                    end
                    if (frame_end) begin
                        out_end <= 1'b1;
                        end_word_value <= frame_ok;
                        state <= IDLE;
                    end
                end

                SAMPLE: begin
                    // at the end of a row we decide what the next row is 
                    // no divide or memory read sits on the per pixel path
                    if (pixel_valid && pixel_h == H_RES - 1) begin 
                        if (phase == ROW_STRIDE - 1 && row_slot != MAX_PTS - 1) begin
                            phase <= 0; 
                            row_kept <= 1'b1; 
                            row_slot <= row_slot + 1'b1; 
                        end else begin 
                            phase <= phase + 1'b1;
                            row_kept <= 1'b0; 
                        end
                        setup <= 1'b1;
                    end 

                    if (setup) begin 
                        setup <= 1'b0; 
                        row_col <= mem_col[row_slot]; 
                        row_armed <= row_kept && mem_vld[row_slot];
                    end
                    if (pixel_valid && row_armed && (pixel_h == row_col)) begin 
                        mem_rgb[row_slot] <= pixel_rgb; 
                    end 
                    if (frame_end) begin 
                        idx <= 0; 
                        drain_ok <= frame_ok; 
                        state <= DRAIN; 
                    end
                end

                DRAIN: begin
                    if (idx < MAX_PTS) begin
                        out_valid <= mem_vld[idx[ADDRESSWIDTH-1:0]];
                        {x_out, y_out, z_out} <= mem_xyz[idx[ADDRESSWIDTH-1:0]];
                        rgb_out <= mem_rgb[idx[ADDRESSWIDTH-1:0]];
                        idx <= idx + 1'b1;
                    end else begin
                        out_end <= 1'b1;
                        end_word_value <= drain_ok;
                        state <= IDLE;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire