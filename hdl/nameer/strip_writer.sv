`timescale 1ns / 1ps
`default_nettype none
module strip_writer #(
    parameter int SCREEN_W     = 1280,
    parameter int STRIP_ROWS   = 30,
    parameter int STRIP_AW     = $clog2(SCREEN_W * STRIP_ROWS),
    parameter logic        [15:0] BG_COLOR     = 16'h0000,
    parameter logic signed [15:0] DEPTH_FAR    = 16'sh8000 // must match depth_test
) (
    input  wire clk,
    input  wire rst,

    // control (from render_ctrl)
    input  wire start,
    input  wire  [9:0] strip_top,  // first screen row of this strip
    input  wire  [6:0] fb_block,   // DDR3 block of the back framebuffer
    output logic busy,
    output logic done,  // 1-cycle pulse once the strip is in DDR3

    // strip buffer port B (2-cycle read latency, read-first)
    output logic [STRIP_AW-1:0] strip_addr,
    input  wire [15:0] strip_color, // colour at strip_addr, 2 cycles later
    output logic strip_clear_en, // write the cleared value at strip_addr this cycle
    output logic [15:0] strip_clear_color,
    output logic signed [15:0] strip_clear_depth,

    // to memory_arbiter renderer write
    output logic [127:0] wr_data,
    output logic [23:0] wr_addr,
    output logic wr_last,
    output logic wr_valid,
    input  wire  wr_ready,
    input  wire  write_finished // toggle: flips when the last write has landed
);
    localparam int PIXELS_PER_WORD = 8;
    localparam int WORDS_PER_ROW = SCREEN_W / PIXELS_PER_WORD; 
    localparam int READ_LATENCY = 2;

    typedef enum logic [2:0] {IDLE, READ, COLLECT, SEND, WAIT_FINISH} state_t;
    state_t state;

    logic [$clog2(STRIP_ROWS)-1:0] row; // row within the strip of the next pixel to read
    logic [$clog2(SCREEN_W)-1:0]  col; // column of the next pixel to read
    logic [2:0] reads_issued; // pixels of this word requested 
    logic [2:0] pixels_in;    // pixels of this word received 
    logic read_valid_s2; // a read issued 2 cycles ago is arriving now
    logic finished_seen; // value of write_finished when the strip started

    // position of the word being assembled/sent; row/col have moved on by the time it is sent
    logic [$clog2(STRIP_ROWS)-1:0]    word_row;
    logic [$clog2(WORDS_PER_ROW)-1:0] word_col; // word index within the row (col / 8)

    assign strip_clear_color = BG_COLOR;
    assign strip_clear_depth = DEPTH_FAR;
    assign strip_addr = STRIP_AW'(row) * SCREEN_W + STRIP_AW'(col);
    assign strip_clear_en = (state == READ); // each read also clears that pixel (read-first port)

    assign busy = (state != IDLE);
    assign wr_valid = (state == SEND);
    assign wr_last = (word_row == STRIP_ROWS - 1) && (word_col == WORDS_PER_ROW - 1);
    assign wr_addr = {fb_block, 17'((strip_top + word_row) * WORDS_PER_ROW + word_col)};

    pipe #(.WIDTH(1), .STAGES(READ_LATENCY)) read_delay (
        .clk(clk), .rst(rst),
        .d_in (state == READ),
        .d_out(read_valid_s2)
    );

    // pack arriving pixels: each new one enters at the top, so the first ends up in [15:0]
    always_ff @(posedge clk) begin
        if (rst) begin
            pixels_in <= 0;
        end else if (read_valid_s2) begin
            wr_data   <= {strip_color, wr_data[127:16]};
            pixels_in <= pixels_in + 1; 
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            done  <= 0;
            reads_issued <= 0;
            row <= 0;
            col <= 0;
        end else begin
            done <= 0;
            case (state)
                IDLE: begin
                    if (start) begin
                        finished_seen <= write_finished;
                        row <= 0;
                        col <= 0;
                        reads_issued  <= 0;
                        state <= READ;
                    end
                end

                READ: begin
                    if (reads_issued == 0) begin
                        word_row <= row;
                        word_col <= col[$clog2(SCREEN_W)-1:3];
                    end
                    if (col == SCREEN_W - 1) begin
                        col <= 0;
                        row <= row + 1;
                    end else begin
                        col <= col + 1;
                    end
                    reads_issued <= reads_issued + 1;
                    if (reads_issued == PIXELS_PER_WORD - 1) state <= COLLECT;
                end

                COLLECT: begin
                    if (read_valid_s2 && pixels_in == PIXELS_PER_WORD - 1) state <= SEND;
                end

                SEND: begin
                    if (wr_ready) begin
                        if (wr_last) state <= WAIT_FINISH;
                        else state <= READ;
                    end
                end

                WAIT_FINISH: begin
                    if (write_finished != finished_seen) begin
                        done  <= 1;
                        state <= IDLE;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire