`timescale 1ns / 1ps
`default_nettype none
module bin_writer #(
    parameter int         NUM_BINS       = 24,
    parameter logic [6:0] BIN_BLOCK_BASE = 7'd8,
    parameter int         FIFO_DEPTH     = 64,
    parameter int         AF_SLACK       = 16     
) (
    input  wire          clk,
    input  wire          rst,
    input  wire          start, // 1-cycle pulse at the start of pass 1: empty every bin

    // bin entries in (from bin_assign)
    input  wire  [63:0]  entry_point,
    input  wire  [4:0]   bin_lo,
    input  wire  [4:0]   bin_hi,
    input  wire          entry_is_point,
    input  wire          entry_is_last,
    input  wire          push,
    output logic         almost_full,    // to point_reader hold during pass 1

    // writes to the arbiter (renderer write port, shared with strip_writer)
    output logic [127:0] wr_data,
    output logic [23:0]  wr_addr,
    output logic         wr_last,
    output logic         wr_valid,
    input  wire          wr_ready,
    input  wire          write_finished, // toggles when a write with wr_last lands

    output logic         done, // 1-cycle pulse: every bin is in DDR3

    // bin length lookup for pass 2
    input  wire  [4:0]   strip_index,
    output logic [16:0]  bin_words // words in bin strip_index, flush word included
);
    localparam int ENTRY_W = 2 + 5 + 5 + 64; // {is_point, is_last, bin_lo, bin_hi, point}

    logic [ENTRY_W-1:0] entry;
    logic entry_valid, pop;
    logic e_is_point, e_is_last;
    logic [4:0] e_bin_lo, e_bin_hi;
    logic [63:0] e_point;

    sync_fifo #(.WIDTH(ENTRY_W), .DEPTH(FIFO_DEPTH), .AF_SLACK(AF_SLACK)) entry_fifo (
        .clk(clk), .rst(rst),
        .din({entry_is_point, entry_is_last, bin_lo, bin_hi, entry_point}),
        .wr_en(push),
        .dout(entry), .valid(entry_valid), .rd_en(pop),
        .almost_full(almost_full)
    );

    assign {e_is_point, e_is_last, e_bin_lo, e_bin_hi, e_point} = entry;


    logic [63:0] half_point [NUM_BINS]; // first point of a word not yet written
    logic half_full [NUM_BINS];
    logic [16:0] word_count [NUM_BINS]; // words written to this bin so far

    logic [4:0] target_bin; // bin the current point is going into
    logic [63:0] target_half_point;
    logic target_half_full;
    logic [16:0] target_word_count;

    always_comb begin
        target_half_point = '0;
        target_half_full = 0;
        target_word_count = '0;
        bin_words = '0;
        for (int b = 0; b < NUM_BINS; b++) begin
            if (target_bin == b) begin
                target_half_point = half_point[b];
                target_half_full = half_full[b];
                target_word_count = word_count[b];
            end
            if (strip_index == b) bin_words = word_count[b];
        end
    end

    typedef enum logic [2:0] {IDLE, PLACE_LO, PLACE_HI, SEND, FLUSH, WAIT_FINISH} state_t;
    state_t state;

    logic needs_hi; // the point's square crosses a strip edge, so it also goes in bin_hi
    logic [4:0] flush_bin;
    logic [4:0] send_bin; // bin the word in SEND belongs to
    logic send_is_flush;
    logic send_ends_entry; // the entry is fully placed once this word is accepted
    logic finished_seen; // write_finished before the flush, to spot its toggle

    assign needs_hi = (e_bin_hi != e_bin_lo);

    always_comb begin
        if (state == FLUSH) target_bin = flush_bin;
        else if (state == PLACE_HI) target_bin = e_bin_hi;
        else target_bin = e_bin_lo;
    end

    always_comb begin
        pop = 0;
        if (entry_valid) begin
            case (state)
                PLACE_LO: pop = !e_is_point || (!target_half_full && !needs_hi);
                PLACE_HI: pop = !target_half_full;
                SEND: pop = wr_ready && !send_is_flush && send_ends_entry;
                default: pop = 0;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            wr_valid <= 0;
            wr_last <= 0;
            done <= 0;
            for (int b = 0; b < NUM_BINS; b++) begin
                half_full[b] <= 0;
                word_count[b] <= 0;
            end
        end else begin
            done <= 0;
            if (start) begin
                for (int b = 0; b < NUM_BINS; b++) begin
                    half_full[b] <= 0;
                    word_count[b] <= 0;
                end
                wr_valid <= 0;
                state <= PLACE_LO;
            end else begin
                case (state)
                    IDLE: ;

                    PLACE_LO, PLACE_HI: begin
                        if (entry_valid) begin
                            if (!e_is_point) begin // last marker only
                                finished_seen <= write_finished;
                                flush_bin <= 0;
                                state <= FLUSH;
                            end else if (target_half_full) begin // second point completes a word
                                wr_data <= {e_point, target_half_point}; // first point low
                                wr_addr <= {BIN_BLOCK_BASE + 7'(target_bin), target_word_count};
                                wr_last <= 0;
                                wr_valid <= 1;
                                send_bin <= target_bin;
                                send_is_flush <= 0;
                                send_ends_entry <= (state == PLACE_HI) || !needs_hi;
                                state <= SEND;
                            end else begin // first point of a word: hold it
                                for (int b = 0; b < NUM_BINS; b++) begin
                                    if (target_bin == b) begin
                                        half_point[b] <= e_point;
                                        half_full[b] <= 1;
                                    end
                                end
                                if (state == PLACE_LO && needs_hi) begin
                                    state <= PLACE_HI;
                                end else if (e_is_last) begin
                                    finished_seen <= write_finished;
                                    flush_bin <= 0;
                                    state <= FLUSH;
                                end else begin
                                    state <= PLACE_LO;
                                end
                            end
                        end
                    end

                    SEND: begin
                        if (wr_ready) begin
                            wr_valid <= 0;
                            for (int b = 0; b < NUM_BINS; b++) begin
                                if (send_bin == b) begin
                                    word_count[b] <= word_count[b] + 1;
                                    half_full[b] <= 0;
                                end
                            end
                            if (send_is_flush) begin
                                if (flush_bin == NUM_BINS - 1) begin
                                    state <= WAIT_FINISH;
                                end else begin
                                    flush_bin <= flush_bin + 1;
                                    state <= FLUSH;
                                end
                            end else if (!send_ends_entry) begin
                                state <= PLACE_HI;
                            end else if (e_is_last) begin
                                finished_seen <= write_finished;
                                flush_bin <= 0;
                                state <= FLUSH;
                            end else begin
                                state <= PLACE_LO;
                            end
                        end
                    end

                    FLUSH: begin // every bin gets one word: its leftover point, or zeros
                        wr_data <= {64'b0, target_half_full ? target_half_point : 64'b0};
                        wr_addr <= {BIN_BLOCK_BASE + 7'(target_bin), target_word_count};
                        wr_last <= (flush_bin == NUM_BINS - 1);
                        wr_valid <= 1;
                        send_bin <= target_bin;
                        send_is_flush <= 1;
                        state <= SEND;
                    end

                    WAIT_FINISH: begin
                        if (write_finished != finished_seen) begin
                            done <= 1;
                            state <= IDLE;
                        end
                    end

                    default: state <= IDLE;
                endcase
            end
        end
    end
endmodule
`default_nettype wire