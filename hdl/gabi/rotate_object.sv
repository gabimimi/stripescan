`timescale 1ns / 1ps
`default_nettype none

module rotate_object (
    input wire                clk,
    input wire                rst,

    input wire signed [15:0]  ax,
    input wire signed [15:0]  az,

    input wire                in_valid,
    output logic              in_ready,
    input wire                in_ok,        
    input wire signed [15:0]  x,
    input wire signed [15:0]  y,
    input wire signed [15:0]  z,
    input wire [6:0]          profile_id,  

    output logic              out_valid,
    output logic              out_ok,
    output logic signed [15:0] xo,
    output logic signed [15:0] yo,
    output logic signed [15:0] zo
);

    //python generated cos/sin table
    function automatic logic signed [31:0] cos_sin_table(input logic [6:0] k);
        case (k)
            7'd0: cos_sin_table = {16'sh4000, 16'sh0000};
            7'd1: cos_sin_table = {16'sh3fcd, 16'sh0505};
            7'd2: cos_sin_table = {16'sh3f36, 16'sh0a03};
            7'd3: cos_sin_table = {16'sh3e3b, 16'sh0ef1};
            7'd4: cos_sin_table = {16'sh3cde, 16'sh13c7};
            7'd5: cos_sin_table = {16'sh3b21, 16'sh187e};
            7'd6: cos_sin_table = {16'sh3906, 16'sh1d0e};
            7'd7: cos_sin_table = {16'sh3692, 16'sh2171};
            7'd8: cos_sin_table = {16'sh33c7, 16'sh259e};
            7'd9: cos_sin_table = {16'sh30aa, 16'sh2991};
            7'd10: cos_sin_table = {16'sh2d41, 16'sh2d41};
            7'd11: cos_sin_table = {16'sh2991, 16'sh30aa};
            7'd12: cos_sin_table = {16'sh259e, 16'sh33c7};
            7'd13: cos_sin_table = {16'sh2171, 16'sh3692};
            7'd14: cos_sin_table = {16'sh1d0e, 16'sh3906};
            7'd15: cos_sin_table = {16'sh187e, 16'sh3b21};
            7'd16: cos_sin_table = {16'sh13c7, 16'sh3cde};
            7'd17: cos_sin_table = {16'sh0ef1, 16'sh3e3b};
            7'd18: cos_sin_table = {16'sh0a03, 16'sh3f36};
            7'd19: cos_sin_table = {16'sh0505, 16'sh3fcd};
            7'd20: cos_sin_table = {16'sh0000, 16'sh4000};
            7'd21: cos_sin_table = {16'shfafb, 16'sh3fcd};
            7'd22: cos_sin_table = {16'shf5fd, 16'sh3f36};
            7'd23: cos_sin_table = {16'shf10f, 16'sh3e3b};
            7'd24: cos_sin_table = {16'shec39, 16'sh3cde};
            7'd25: cos_sin_table = {16'she782, 16'sh3b21};
            7'd26: cos_sin_table = {16'she2f2, 16'sh3906};
            7'd27: cos_sin_table = {16'shde8f, 16'sh3692};
            7'd28: cos_sin_table = {16'shda62, 16'sh33c7};
            7'd29: cos_sin_table = {16'shd66f, 16'sh30aa};
            7'd30: cos_sin_table = {16'shd2bf, 16'sh2d41};
            7'd31: cos_sin_table = {16'shcf56, 16'sh2991};
            7'd32: cos_sin_table = {16'shcc39, 16'sh259e};
            7'd33: cos_sin_table = {16'shc96e, 16'sh2171};
            7'd34: cos_sin_table = {16'shc6fa, 16'sh1d0e};
            7'd35: cos_sin_table = {16'shc4df, 16'sh187e};
            7'd36: cos_sin_table = {16'shc322, 16'sh13c7};
            7'd37: cos_sin_table = {16'shc1c5, 16'sh0ef1};
            7'd38: cos_sin_table = {16'shc0ca, 16'sh0a03};
            7'd39: cos_sin_table = {16'shc033, 16'sh0505};
            7'd40: cos_sin_table = {16'shc000, 16'sh0000};
            7'd41: cos_sin_table = {16'shc033, 16'shfafb};
            7'd42: cos_sin_table = {16'shc0ca, 16'shf5fd};
            7'd43: cos_sin_table = {16'shc1c5, 16'shf10f};
            7'd44: cos_sin_table = {16'shc322, 16'shec39};
            7'd45: cos_sin_table = {16'shc4df, 16'she782};
            7'd46: cos_sin_table = {16'shc6fa, 16'she2f2};
            7'd47: cos_sin_table = {16'shc96e, 16'shde8f};
            7'd48: cos_sin_table = {16'shcc39, 16'shda62};
            7'd49: cos_sin_table = {16'shcf56, 16'shd66f};
            7'd50: cos_sin_table = {16'shd2bf, 16'shd2bf};
            7'd51: cos_sin_table = {16'shd66f, 16'shcf56};
            7'd52: cos_sin_table = {16'shda62, 16'shcc39};
            7'd53: cos_sin_table = {16'shde8f, 16'shc96e};
            7'd54: cos_sin_table = {16'she2f2, 16'shc6fa};
            7'd55: cos_sin_table = {16'she782, 16'shc4df};
            7'd56: cos_sin_table = {16'shec39, 16'shc322};
            7'd57: cos_sin_table = {16'shf10f, 16'shc1c5};
            7'd58: cos_sin_table = {16'shf5fd, 16'shc0ca};
            7'd59: cos_sin_table = {16'shfafb, 16'shc033};
            7'd60: cos_sin_table = {16'sh0000, 16'shc000};
            7'd61: cos_sin_table = {16'sh0505, 16'shc033};
            7'd62: cos_sin_table = {16'sh0a03, 16'shc0ca};
            7'd63: cos_sin_table = {16'sh0ef1, 16'shc1c5};
            7'd64: cos_sin_table = {16'sh13c7, 16'shc322};
            7'd65: cos_sin_table = {16'sh187e, 16'shc4df};
            7'd66: cos_sin_table = {16'sh1d0e, 16'shc6fa};
            7'd67: cos_sin_table = {16'sh2171, 16'shc96e};
            7'd68: cos_sin_table = {16'sh259e, 16'shcc39};
            7'd69: cos_sin_table = {16'sh2991, 16'shcf56};
            7'd70: cos_sin_table = {16'sh2d41, 16'shd2bf};
            7'd71: cos_sin_table = {16'sh30aa, 16'shd66f};
            7'd72: cos_sin_table = {16'sh33c7, 16'shda62};
            7'd73: cos_sin_table = {16'sh3692, 16'shde8f};
            7'd74: cos_sin_table = {16'sh3906, 16'she2f2};
            7'd75: cos_sin_table = {16'sh3b21, 16'she782};
            7'd76: cos_sin_table = {16'sh3cde, 16'shec39};
            7'd77: cos_sin_table = {16'sh3e3b, 16'shf10f};
            7'd78: cos_sin_table = {16'sh3f36, 16'shf5fd};
            7'd79: cos_sin_table = {16'sh3fcd, 16'shfafb};
            default: cos_sin_table = {16'sd16384, 16'sd0};
        endcase
    endfunction

    typedef enum logic [1:0] {IDLE, MUL, ADD, OUT} state_t; 
    state_t state;

    logic signed [16:0] x_relative, z_relative; 
    logic signed [15:0] cos_q, sin_q;
    logic signed [15:0] y_hold; 
    logic               ok_hold; 
    logic signed [32:0] x_cos, z_sin, x_sin, z_cos;
    logic signed [33:0] sum_x, sum_z;

    assign in_ready = (state == IDLE);

    function automatic logic signed [15:0] clamp16(input logic signed [18:0] v);
        if (v > 19'sd32767) begin 
            clamp16 = 16'sd32767;
        end
        else if (v < -19'sd32768) begin 
            clamp16 = -16'sd32768;
        end
        else begin 
            clamp16 = v[15:0];
        end
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            out_valid <= 1'b0; out_ok <= 1'b0;
            xo <= 0; yo <= 0; zo <= 0;
        end else begin
            out_valid <= 1'b0;
            case (state)
                IDLE: if (in_valid) begin
                    x_relative <= $signed({x[15], x}) - $signed({ax[15], ax});
                    z_relative <= $signed({z[15], z}) - $signed({az[15], az});
                    {cos_q,sin_q} <= cos_sin_table(profile_id);
                    y_hold <= y;
                    ok_hold <= in_ok;
                    state <= MUL;
                end
 
                MUL: begin
                    x_cos <= x_relative * cos_q;
                    z_sin <= z_relative * sin_q;
                    x_sin <= x_relative * sin_q;
                    z_cos <= z_relative * cos_q;
                    state <= ADD;
                end

                ADD: begin 
                    sum_x = x_cos + z_sin;
                    sum_z = z_cos - x_sin;
                    state <= OUT;
                end 
 
                OUT: begin
                    xo <= clamp16(sum_x >>> 14);
                    zo <= clamp16(sum_z >>> 14);
                    yo <= y_hold;
                    out_ok <= ok_hold;
                    out_valid <= 1'b1;
                    state <= IDLE;
                end
 
                default: state <= IDLE;
            endcase
        end
    end

endmodule 

`default_nettype wire 

