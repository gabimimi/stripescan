`timescale 1ns / 1ps
`default_nettype none

// this module raises the step line for a given number of steps and direction
//to be used by the stepper motor driver


module step_move #(parameter DIR_SETUP_CYCLES = 20,
   parameter STEP_HIGH_CYCLES = 50_000,
    parameter STEP_LOW_CYCLES  = 50_000)

   (input wire clk,
    input wire rst,
    input wire trigger,
    input wire [15:0] num_steps,
    input wire  dir, // direction of the move
    output logic step_out,
    output logic dir_out,
    output logic step_event,
    output logic busy,
    output logic done
    );

    typedef enum {IDLE, SETUP, HIGH,LOW} state;
    state current_state;

    logic [31:0] count;
    logic [15:0] steps_remaining;

    always_ff @(posedge clk) begin
        if (rst)begin
            count <= 0;
            current_state <= IDLE;
            steps_remaining <= 0;
            step_out <= 0;
            dir_out <= 0;
            step_event <= 0;
            busy <= 0;
            done <= 0;
        end else begin
            done <= 0;
            step_event <= 0; // done and stepevent are only high for once cycle so reset them

            case(current_state)
                IDLE:begin
                    if (trigger)begin
                        dir_out <= dir;

                        if (num_steps == 0)begin // if no steps we are done
                            done <= 1;
                        end else begin // else we start the move
                            steps_remaining <= num_steps;
                            count <= 0;
                            busy <= 1;
                            current_state <= SETUP;
                        end
                    end
                end
                SETUP:begin
                    if (count == DIR_SETUP_CYCLES -1)begin // wait for setup time to finish so driver can register direction
                        count <= 0;
                        step_out <= 1; // raise step
                        step_event <= 1;
                        current_state <= HIGH;
                    end else begin
                        count <= count + 1;
                    end
                end
                HIGH:begin
                    if (count == STEP_HIGH_CYCLES -1)begin // wait for high time
                        count <= 0;
                        step_out <= 0;
                        current_state <= LOW;
                        steps_remaining <= steps_remaining -1;
                    end else begin
                        count <= count + 1;
                    end
                end
                LOW:begin
                    if (count == STEP_LOW_CYCLES -1)begin // wait for low time
                        count <= 0;

                        if (steps_remaining == 0)begin
                            done <= 1;
                            busy <= 0;
                            current_state <= IDLE;
                        end else begin
                            step_out <= 1;
                            step_event <= 1;
                            current_state <= HIGH;
                        end
                    end else begin
                        count <= count + 1;
                    end
                end
                default:begin
                    current_state <= IDLE;
                end
            endcase
        end
    end




endmodule
`default_nettype wire
