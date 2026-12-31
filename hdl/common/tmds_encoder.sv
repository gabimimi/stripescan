`timescale 1ns / 1ps
`default_nettype none

module tmds_encoder(
    input wire clk,
    input wire rst,
    input wire [7:0] video_data,
    input wire [1:0] control,
    input wire video_enable,
    output logic [9:0] tmds
);

    logic [8:0] q_m;
    logic [4:0] tally;
    logic [3:0] ones_qm;
    logic [3:0] zeros_qm;

    tm_choice mtm(
        .d(video_data),
        .q_m(q_m)
    );


    always_comb begin
        ones_qm =
            q_m[0] + q_m[1] + q_m[2] + q_m[3] +
            q_m[4] + q_m[5] + q_m[6] + q_m[7];

        zeros_qm = 8 - ones_qm;
    end


    always_ff @(posedge clk) begin
        if (rst) begin
            tally <= 5'b0;
            tmds <= 10'b0;
        end

        else if (!video_enable) begin
            tally <= 5'b0;
            case (control)
                2'b00: tmds <= 10'b1101010100;
                2'b01: tmds <= 10'b0010101011;
                2'b10: tmds <= 10'b0101010100;
                2'b11: tmds <= 10'b1010101011;
            endcase
        end

        else begin
            if ((tally == 0) || (ones_qm == 4)) begin
                if (q_m[8] == 1'b0) begin
                    tmds <= {1'b1, q_m[8], ~q_m[7:0]};
                    tally <= tally + {1'b0, zeros_qm} - {1'b0, ones_qm};
                end

                else begin
                    tmds <= {1'b0, q_m[8], q_m[7:0]};
                    tally <= tally + {1'b0, ones_qm} - {1'b0, zeros_qm};
                end

            end

            else if (((!tally[4]) && (ones_qm > zeros_qm)) || (( tally[4]) && (zeros_qm > ones_qm))) begin
                tmds <= {1'b1, q_m[8], ~q_m[7:0]};

                if (q_m[8]) begin
                    tally <= tally + 5'd2 + {1'b0, zeros_qm} - {1'b0, ones_qm};
                end
                else begin
                    tally <= tally + {1'b0, zeros_qm} - {1'b0, ones_qm};
                end

            end

            else begin
                tmds <= {1'b0, q_m[8], q_m[7:0]};

                if (q_m[8] == 1'b0) begin
                    tally <= tally - 5'd2 + {1'b0, ones_qm} - {1'b0, zeros_qm};
                end
                else begin
                    tally <= tally + {1'b0, ones_qm} - {1'b0, zeros_qm};
                end

            end

        end
    end

endmodule

`default_nettype wire