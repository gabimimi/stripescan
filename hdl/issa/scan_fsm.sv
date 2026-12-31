`timescale 1ns / 1ps
`default_nettype none

module scan_fsm #(
        parameter NUM_PROFILES = 80,
        parameter STEPS_PER_MOVE = 40,
        parameter SETTLE_CYCLES = 10_000_000 // we will measure this later but this is a good starting point
        )(

        input wire clk,
        input wire rst,
        input wire start,

        output logic move_trigger,
        output logic [15:0] move_steps,
        input wire move_done,

        // for scanning pipeline
        output logic arm_valid,
        input wire arm_ready,
        output logic [6:0] arm_profile_id,
        output logic arm_laser_on,
        input wire capture_done,
        input wire capture_ok,

        // status outs
        output logic laser_on,
        output logic scanning,
        output logic scan_done

        );

    typedef enum { IDLE =0,
    SETTLE =1,
    ARM =2,
    CAPTURE =3,
    MOVE =4
    } scan_state;

    scan_state state;

    logic [31:0] counter; // settling timer

    logic clear;

    logic second_capture;

    logic [16:0] profile;
    evt_counter #(.MAX_COUNT(NUM_PROFILES))
     profile_counter
        (.clk(clk),
        .rst(clear),
        .evt((state == MOVE) && move_done),
        .count(profile)
        );

    always_comb begin
        move_steps = STEPS_PER_MOVE;

        arm_valid = (state == ARM);
        arm_profile_id = profile[6:0];
        arm_laser_on = second_capture; // off frame first

        scanning = (state != IDLE);
        laser_on = scanning && second_capture;
        clear = rst || (state == IDLE && start);
    end




    always_ff @(posedge clk) begin
        if(rst) begin
            state<= IDLE;
            counter<= 0;
            move_trigger<= 0;
            scan_done<= 0;
            second_capture <= 0;
        end else begin

            move_trigger <= 0;
            scan_done <=0;


            case(state)
            IDLE: begin

                if(start)begin
                    counter <= 0;
                    second_capture <= 0;
                    state <= SETTLE;
                end
            end

            SETTLE: begin
                if(counter == SETTLE_CYCLES -1)begin
                    counter <= 0;
                    state <= ARM;
                end else begin
                    counter <= counter +1;
                end
            end
            ARM: begin
                if(arm_ready)begin
                    state <= CAPTURE; // send flag to get profile
                end
            end
            CAPTURE: begin

                if (capture_done)begin
                 if(!second_capture)begin
                    if (!capture_ok)begin
                        state <= IDLE;
                    end else begin
                        state <= SETTLE;
                        second_capture <= 1;
                    end
                 end
                 if (second_capture)begin
                    if (!capture_ok)begin
                        state <= IDLE;
                    end else if (profile == NUM_PROFILES -1)begin
                        scan_done <=1;
                        state <= IDLE;
                        second_capture <= 0;

                    end else begin
                        move_trigger <= 1;
                        state <= MOVE;
                        second_capture <= 0;
                    end
                end
                end
            end
            MOVE: begin

                if(move_done)begin
                    counter <= 0;
                    state <= SETTLE;
                end
            end
            default: begin
                state <= IDLE;
            end
            endcase
        end
    end



endmodule


`default_nettype wire
