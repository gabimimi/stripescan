`timescale 1ns/1ps
`default_nettype none
module point_reader #(
    parameter bit         FIRST_POINT_LOW = 1'b1    // first point of each word is in [63:0] (need to check with gabi)
) (
    input  wire          clk,          
    input  wire          rst,

    input  wire          start,
    input  wire          hold, // downstream FIFO almost full: stop handing out points
    input  wire  [23:0]  read_addr, // where to read from, sampled at start
    input  wire  [16:0]  num_words, // from the arbiter, sampled at start. includes the closing word
    output logic         busy,

    // to memory_arbiter 
    output logic [23:0]  req_addr,
    output logic [15:0]  req_len, // 128-bit words
    output logic         req_valid,
    input  wire          req_ready,

    // from the response FIFO (first-word-fall-through)
    input  wire  [127:0] resp_data,
    input  wire          resp_valid,
    output logic         resp_ready,

    // to rotate_y, out_last may come on a cycle with out_valid = 0 (empty closing slot)
    output logic [63:0]  out_data,  // {rgb, z, y, x}
    output logic         out_valid,
    output logic         out_last
);
    logic [16:0]  words_this_frame;
    logic [16:0]  words_done; // words fully sent
    logic [127:0] word_held;
    logic         word_held_valid;
    logic         sending_second; // 0 = first point of word_held, 1 = second

    logic [63:0]  current_point;
    logic         last_word;

    logic [23:0] addr_this_frame;
    assign req_addr = addr_this_frame;
    assign req_len = words_this_frame[15:0];

    assign resp_ready = busy && !word_held_valid;

    assign out_data = (sending_second == FIRST_POINT_LOW) ? word_held[127:64] : word_held[63:0];
    logic advance; // a point goes out this cycle (held while downstream is almost full)
    assign advance = word_held_valid && !hold;
    assign out_valid = advance && (out_data != 0);
    assign out_last = advance && sending_second && last_word;

    assign last_word = (words_done == words_this_frame - 1);

    always_ff @(posedge clk) begin
        if (rst) begin
            words_done <= 0;
            busy <= 0;
            req_valid <= 0;
            word_held_valid <= 0;
            sending_second <= 0;
        end else begin

            if (start && !busy && num_words != 0) begin
                words_this_frame <= num_words;
                addr_this_frame  <= read_addr;
                busy <= 1;
                req_valid <= 1;
            end

            if (req_valid && req_ready) req_valid <= 0;

            if (resp_ready && resp_valid) begin
                word_held <= resp_data;
                word_held_valid <= 1;
                sending_second <= 0;
            end

            if (advance && !sending_second) begin        
                sending_second <= 1;
            end

            if (advance && sending_second) begin         
                word_held_valid <= 0;
                sending_second  <= 0;
                words_done      <= words_done + 1;
                if (last_word) begin
                    busy <= 0; 
                    words_done <= 0;
                end
            end
        end
    end
endmodule
`default_nettype wire