module capture_ctrl #(
    parameter ROW_STRIDE    = 3,
    parameter SKIP_FRAMES   = 1
) (
    input wire              clk,
    input wire              rst,

    input wire              arm_valid,
    output logic            arm_ready,
    input wire [6:0]        arm_profile_id,
    input wire              arm_laser_on,

    input wire              pixel_valid,
    input wire [10:0]       pixel_h_count,
    input wire [9:0]        pixel_v_count,

    input wire              row_valid,
    input wire [9:0]        row_index,
    input wire [18:0]       col_q,
    input wire              found,
    input wire              frame_done,

    output logic            cap_row_valid, //found kept row with a stripe
    output logic [9:0]      cap_row_index,
    output logic [18:0]     cap_col_q,
    output logic            cap_frame_end,
    output logic            cap_ok,
    output logic [6:0]      profile_id,
    output logic            laser_on,
    output logic            capturing
);
    typedef enum logic [1:0] {IDLE, SKIP, CAPTURE} state_t;
    state_t state;

    logic [3:0] skip_left;
    logic [9:0] next_keep;   
    logic frame_start;

    assign frame_start = pixel_valid && (pixel_h_count == 0) && (pixel_v_count == 0);
    assign arm_ready = (state == IDLE);
    assign capturing = (state == CAPTURE);


    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            skip_left <= 0; 
            next_keep <= 0;
            profile_id <= 0; 
            laser_on <= 0;
            cap_row_valid <= 0; 
            cap_row_index <= 0; 
            cap_col_q <= 0;
            cap_frame_end <= 0; 
            cap_ok <= 0;
        end else begin
            cap_row_valid <= 1'b0;
            cap_frame_end <= 1'b0;

            case (state)

                IDLE: begin
                    if (arm_valid) begin
                        profile_id <= arm_profile_id;
                        laser_on <= arm_laser_on;
                        skip_left <= SKIP_FRAMES;
                        state <= SKIP;
                    end
                end

                SKIP: begin
                    if (frame_start) begin
                        if (skip_left == 0) begin
                            next_keep <= 0;
                            state <= CAPTURE;
                        end else begin
                            skip_left <= skip_left - 1;
                        end
                    end
                end

                CAPTURE: begin
                    if (frame_start) begin
                        // if we get here it means next frame started before we finished
                        cap_frame_end <= 1'b1; 
                        cap_ok <= 1'b0;
                        state <= IDLE;
                    end else begin
                        if (row_valid) begin
                            if (row_index == next_keep) begin
                                cap_row_valid <= found;
                                cap_row_index <= row_index;
                                cap_col_q <= col_q;
                                next_keep <= next_keep + ROW_STRIDE;
                            end
                            if (frame_done) begin
                                cap_frame_end <= 1'b1; 
                                cap_ok <= 1'b1;
                                state <= IDLE;
                            end
                        end 
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
