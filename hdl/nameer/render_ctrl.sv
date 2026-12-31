`timescale 1ns/1ps
`default_nettype none
module render_ctrl #(
    parameter int SCREEN_H   = 720,
    parameter int STRIP_ROWS = 30,
    parameter logic [6:0] POINT_BLOCK = 7'd0, // DDR3 block of the point list
    parameter logic [6:0] BIN_BLOCK_BASE = 7'd8 // bin b is in DDR3 block BIN_BLOCK_BASE + b
) (
    input  wire clk,
    input  wire rst,

    input  wire trigger, // 1-cycle pulse: draw a new frame
    input  wire  [16:0] num_words, // point-list length in 128-bit words (live count)

    // to point_reader
    output logic read_start, // 1-cycle pulse
    output logic [23:0] read_addr, // where this pass reads from
    output logic [16:0] read_words,// how many words

    input  wire draw_done, // depth_test finished

    // to bin_writer
    output logic bin_start, // 1-cycle pulse: empty every bin
    input  wire bin_done, // every bin is in DDR3
    output logic binning, // high during pass 1
    output logic [4:0] strip_index, // which bin's length bin_words gives
    input  wire [16:0] bin_words, // words in bin strip_index

    // to depth_test + strip_writer
    output logic [9:0]   strip_top, // first screen row of the current strip

    // to strip_writer
    output logic         write_start, // 1-cycle pulse
    input  wire          write_done,  // (strip landed in DDR3)

    output logic         strip_port_sel, // strip buffer port B: 0 = depth_test reads, 1 = strip_writer
    output logic         frame_start, // 1-cycle pulse when a frame begins 
    output logic         swap, // 1-cycle pulse: frame finished
    output logic         busy
);
    localparam int NUM_STRIPS = SCREEN_H / STRIP_ROWS; // 24

    typedef enum logic [2:0] {IDLE, BIN_POINTS, START_STRIP, DRAW, WRITE_OUT} state_t;
    state_t state;

    logic [$clog2(NUM_STRIPS)-1:0] strip; 
    logic [16:0] words_this_frame; // one count for the whole frame, so every strip draws the same list

    assign binning = (state == BIN_POINTS);
    assign strip_index = 5'(strip);
    // pass 1 reads the whole point list, pass 2 reads one bin per strip
    assign read_addr = binning ? {POINT_BLOCK, 17'd0} : {BIN_BLOCK_BASE + 7'(strip), 17'd0};
    assign read_words = binning ? words_this_frame : bin_words;
    assign strip_port_sel = (state == WRITE_OUT);
    assign busy = (state != IDLE);

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            read_start  <= 0;
            write_start <= 0;
            bin_start <= 0;
            frame_start <= 0;
            swap <= 0;
            strip <= 0;
            strip_top <= 0;
        end else begin
            read_start <= 0;
            write_start <= 0;
            bin_start <= 0;
            frame_start <= 0;
            swap <= 0;
            case (state)
                IDLE: begin
                    if (trigger) begin
                        words_this_frame <= num_words;
                        strip <= 0;
                        strip_top <= 0;
                        frame_start <= 1;
                        if (num_words != 0) begin
                            bin_start <= 1;
                            read_start <= 1;
                            state <= BIN_POINTS;
                        end else begin // nothing to draw so skip pass 1, every strip is written blank
                            state <= START_STRIP;
                        end
                    end
                end
                BIN_POINTS: begin
                    if (bin_done) state <= START_STRIP;
                end
                START_STRIP: begin  // snapshot is valid from here on
                    if (words_this_frame != 0) begin
                        read_start <= 1;
                        state <= DRAW;
                    end else begin  // nothing to draw. still write the cleared strip
                        write_start <= 1;
                        state <= WRITE_OUT;
                    end
                end
                DRAW: begin
                    if (draw_done) begin
                        write_start <= 1;
                        state <= WRITE_OUT;
                    end
                end
                WRITE_OUT: begin
                    if (write_done) begin
                        if (strip == NUM_STRIPS - 1) begin
                            swap <= 1;
                            state <= IDLE;
                        end else begin
                            strip <= strip + 1;
                            strip_top <= strip_top + STRIP_ROWS;
                            state <= START_STRIP;
                        end
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end

endmodule
`default_nettype wire