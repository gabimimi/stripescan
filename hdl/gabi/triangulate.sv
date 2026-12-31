`timescale 1ns / 1ps
`default_nettype none


module triangulate (
    input wire clk, 
    input wire rst, 

    input wire [18:0]           cx, //image center
    input wire [18:0]           cy, //image center
    input wire signed [24:0]    plane_a, // nx/fx
    input wire signed [24:0]    plane_b, //ny/fy
    input wire signed [24:0]    plane_nz, //nz
    input wire signed [24:0]    inv_fx, // 1/fx
    input wire signed [24:0]    inv_fy, // 1/fy
    input wire [31:0]           plane_d, // d0 * 2^25

    input wire                  in_valid, 
    output logic                in_ready, 
    input wire [18:0]           col_q, //stripe column
    input wire [9:0]            row,

    output logic                out_valid, 
    output logic                out_ok, //if this is 0: ray missed the plane or depth oor
    output logic signed [15:0]  x, 
    output logic signed [15:0]  y, 
    output logic signed [15:0]  z
); 

    typedef enum logic [2:0] {IDLE, PROJECT, DEN, DIV, SCALE, OUT} state_t;
    state_t state;

    logic signed [17:0] du, dv; //pixel offset from the centre
    logic signed [42:0] a_du, b_dv; //plane_a*du, plane_b*dv
    logic signed [42:0] kx_du, ky_dv; //du/fx, dv/fy
    logic signed [27:0] den; 
    logic signed [17:0] ray_x, ray_y; 
    logic [33:0]        depth_q; //plane_d / den
    logic signed [33:0] x_full, y_full; //depth * ray, before shifting 
    logic               ray_hits; // den > 0 

    logic div_start, div_done, div_running; 
    logic [33:0] div_quot; 

    assign in_ready = (state == IDLE);
    assign div_start = (state == DIV) && !div_running && (den > 0); 

    restoring_divider #(.N(34)) div (
        .clk(clk), 
        .rst(rst), 
        .start(div_start), 
        .dividend({2'b0, plane_d}), 
        .divisor({6'b0, den[27:0]}), 
        .quotient(div_quot), 
        .done(div_done)
    ); 

    

    always_ff @(posedge clk) begin 
        if (rst) begin 
            state <= IDLE; 
            out_valid <= 1'b0; out_ok <= 1'b0; 
            div_running <= 1'b0;
        end else begin 
            out_valid <= 1'b0; 

            case (state) 
                IDLE: if (in_valid) begin 
                    du <= $signed({1'b0, col_q[18:1]}) - $signed({1'b0, cx});
                    dv <= $signed({1'b0, row, 7'b0})  - $signed({1'b0, cy});
                    state <= PROJECT;
                end

                PROJECT: begin 
                    a_du <= plane_a * du; 
                    b_dv <= plane_b * dv; 
                    kx_du <= inv_fx * du; 
                    ky_dv <= inv_fy * dv; 
                    state <= DEN;
                end

                DEN: begin 
                    den <= (a_du >>> 7) + (b_dv >>> 7) + plane_nz; 
                    ray_x <= kx_du >>> 12; 
                    ray_y <= ky_dv >>> 12;
                    div_running <= 1'b0;
                    state <= DIV; 
                end

                DIV: begin 
                    ray_hits <= (den > 0);
                    if (den <= 0) begin 
                        state <= OUT; // no intersec ifront of camera
                    end else begin 
                        div_running <= 1'b1; 
                        if (div_done && div_running) begin 
                            depth_q <= div_quot; 
                            state <= SCALE; 
                        end
                    end
                end 

                SCALE: begin 
                    x_full <= $signed(depth_q[15:0]) * ray_x;
                    y_full <= $signed(depth_q[15:0]) * ray_y;
                    state <= OUT; 
                end

                OUT: begin 
                    out_valid <= 1'b1; 
                    if (ray_hits && (depth_q < 34'd32768)) begin 
                        out_ok <= 1'b1; 
                        x <= x_full >>> 16; 
                        y <= y_full >>> 16;
                        z <= depth_q[15:0]; 
                    end else begin 
                        out_ok <= 1'b0;
                        x <= 0; y <= 0; z <= 0;
                    end 
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end
endmodule


//restoring_divider helper 

module restoring_divider #(parameter N= 34) (
    input wire              clk,
    input wire              rst, 
    input wire              start, 
    input wire [N-1:0]      dividend, 
    input wire [N-1:0]      divisor, 
    output logic [N-1:0]    quotient,
    output logic            done
);

    logic [N-1:0]           quot; 
    logic [N:0]             rem; 
    logic [N-1:0]           d; 
    logic [$clog2(N+1)-1:0] steps_left; 
    logic                   busy;
    logic [N:0]             trial; 

    assign trial = {rem[N-1:0], quot[N-1]} - {1'b0, d}; 
    assign quotient = quot; 

    always_ff @(posedge clk) begin 
        if (rst) begin 
            busy <= 1'b0; done <= 1'b0; 
            quot <= 0; rem <= 0; d <= 0; steps_left <= 0;
        end else begin 
            done <= 1'b0; 
            if (!busy) begin 
                if (start) begin 
                    busy <= 1'b1; 
                    quot <= dividend; 
                    rem <= 0; 
                    d <= divisor; 
                    steps_left <= N;
                end 
            end else begin 
                if (trial[N]) begin // divisor did not fit
                    rem <= {rem[N-1:0], quot[N-1]}; 
                    quot <= {quot[N-2:0], 1'b0};
                end else begin // it did
                    rem <= trial; 
                    quot <= {quot[N-2:0], 1'b1};
                end
                steps_left <= steps_left - 1; 
                if (steps_left == 1) begin 
                    busy <= 1'b0; 
                    done <= 1'b1;
                end
            end
        end
    end
endmodule 

`default_nettype wire
