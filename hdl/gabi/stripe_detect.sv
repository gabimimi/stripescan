`timescale 1ns / 1ps
`default_nettype none

module stripe_detect #(
    parameter H_RES = 1280,
    parameter V_RES = 720,
    parameter FRAC = 8
)(
    input wire                  clk,
    input wire                  rst,

    input wire                  pixel_valid,
    input wire [10:0]           pixel_h_count,
    input wire [9:0]            pixel_v_count,
    input wire [15:0]           pixel_data,

    input wire [7:0]            threshold,
    input wire [4:0]            r_off, 
    input wire                  r_off_valid,

    output logic                row_valid,
    output logic [9:0]          row_index,
    output logic [10+FRAC:0]    col_q,
    output logic                found,
    output logic                frame_done
);

    // score for incoming pixel

    logic [7:0] red8, green8, score;
    logic signed [8:0] rg_diff;
    logic signed [5:0] on_off_diff; 

    assign red8 = {pixel_data[15:11], 3'b000};
    assign green8 = {pixel_data[10:5], 2'b00};
    assign rg_diff = $signed({1'b0, red8}) - $signed({1'b0, green8});
    assign on_off_diff = $signed({1'b0, pixel_data[15:11]}) - $signed({1'b0, r_off});
    assign score = r_off_valid? (on_off_diff[5] ? 8'd0 : on_off_diff[4:0] << 3)
                              : (rg_diff[8] ? 8'd0 : rg_diff[7:0]);

    //sliding window

    logic [7:0] s_right, s_centre, s_left;
    logic [10:0] col_right, col_centre;
    logic [9:0] row_centre;
    logic win_valid;

    // checks and registers for timing 

    logic        pk_valid, pk_above_thr, pk_last;
    logic [7:0]  pk_right, pk_centre, pk_left;
    logic [10:0] pk_col;
    logic [9:0]  pk_row;

    // Second part.b: find centroid with sliding window

    logic [7:0]  best_score;
    logic [10:0] best_col;
    logic [7:0]  best_left, best_right;  //neighbors for centroid
    logic best_found;
    logic row_end;

    // Third part: divide for centroid and get output

    logic signed [8:0] offset_num;
    logic offset_neg;
    logic [7:0] offset_abs;
    logic [9:0] offset_den;
    logic pend_neg;
    logic [10:0] pend_col;
    logic [9:0] pend_row;
    logic [15:0] offset_quot;
    logic offset_valid;
    logic [10+FRAC:0] offset_ext;

    assign offset_num = $signed({1'b0, best_right}) - $signed({1'b0, best_left});
    assign offset_neg = offset_num[8];
    assign offset_abs = offset_neg ? (~offset_num[7:0] + 8'd1) : offset_num[7:0];
    assign offset_den = {2'b0, best_left} + {2'b0, best_score} + {2'b0, best_right};
    assign offset_ext = {{(11+FRAC-16){1'b0}}, offset_quot};

    divider #(.WIDTH(16)) centroid_div (
        .clk(clk),
        .rst(rst),
        .dividend({offset_abs, {FRAC{1'b0}}}),
        .divisor({6'b0, offset_den}),
        .data_in_valid(row_end && best_found),
        .quotient(offset_quot),
        .remainder(),
        .data_out_valid(offset_valid),
        .error(), 
        .busy()
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            win_valid <= 1'b0; 
            s_right <= 0; 
            s_centre <= 0; 
            s_left <= 0;
            col_right <= 0; 
            col_centre <= 0; 
            row_centre <= 0; 
            pk_valid <= 1'b0; 
            pk_above_thr <= 1'b0; 
            pk_last <= 1'b0;
            pk_right <= 0; 
            pk_centre <= 0; 
            pk_left <= 0; 
            pk_col <= 0; 
            pk_row <= 0;
            best_found <= 1'b0; 
            row_end <= 1'b0;
            best_score <= 0; 
            best_col <= 0; 
            best_left <= 0; 
            best_right <= 0;
            pend_neg <= 0; 
            pend_col <= 0; 
            pend_row <= 0;
            row_valid <= 1'b0; 
            found <= 1'b0; 
            frame_done <= 1'b0;
            row_index <= 0; 
            col_q <= 0;

        end else begin
            row_valid <= 1'b0;
            frame_done <= 1'b0;
            win_valid <= pixel_valid;

            if (pixel_valid) begin
                s_left <= s_centre; 
                s_centre <= s_right; 
                s_right <= score; //sliiiide
                col_centre <= col_right; 
                col_right <= pixel_h_count;
                row_centre <= pixel_v_count;
            end

            pk_valid <= win_valid && (col_centre >= 11'd1) && (col_right == col_centre + 11'd1);
            pk_above_thr <= (s_centre > threshold);
            pk_last <= (col_centre == H_RES-2);
            pk_right <= s_right; pk_centre <= s_centre; pk_left <= s_left;
            pk_col <= col_centre; pk_row <= row_centre;

            row_end <= pk_valid && pk_last;

            if (row_end) begin
                best_score <= 0; 
                best_found <= 1'b0;
            end else if (pk_valid && pk_above_thr && (pk_centre > best_score)) begin
                best_score <= pk_centre; 
                best_col <= pk_col;
                best_left <= pk_left; 
                best_right <= pk_right;
                best_found <= 1'b1;
            end

            if (row_end && best_found) begin
                pend_neg <= offset_neg;
                pend_col <= best_col;
                pend_row <= pk_row;
            end

            if (row_end && !best_found) begin
                row_valid <= 1'b1;
                found <= 1'b0;
                row_index <= pk_row;
                col_q <= 0;
                frame_done <= (pk_row == V_RES-1);
            end

            if (offset_valid) begin
                row_valid <= 1'b1;
                found <= 1'b1;
                row_index <= pend_row;

                col_q <= pend_neg ? ({pend_col, {FRAC{1'b0}}} - offset_ext)
                                 : ({pend_col, {FRAC{1'b0}}} + offset_ext);
                frame_done <= (pend_row == V_RES-1);
            end
        end
    end

endmodule

`default_nettype wire
