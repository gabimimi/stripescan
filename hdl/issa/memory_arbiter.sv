`timescale 1ns / 1ps
`default_nettype none


// this module is responsible for arbitrating memory requests from the different stakeholders
//requesting access to DDR3 memory

// This module is largely inspired from lab 7s traffic generator for hd camera
// itarbitrates between the different stakeholders in a round robin fashion
// the stakeholders are display read, point write, renderer write, renderer read, laser write and laser read

module memory_arbiter #(
    parameter MAX_ADDRESS = 115200, // which is size of screen ,1280*720 * 2 bytes per pixel/ 16 bytes
    parameter [6:0] POINT_WRITE_BLOCK = 0,
    parameter [6:0] DISPLAY_READ_BLOCK = 1,
    parameter [6:0] LASER_ON_BLOCK = 2
    )(
        input wire           clk,
        input wire           rst,

        // UberDDR3 Control Signals
        output logic [23:0]  memrequest_addr,
        output logic         memrequest_en,
        output logic [127:0] memrequest_write_data,
        output logic         memrequest_write_enable,
        input wire [127:0]   memrequest_resp_data,
        input wire           memrequest_complete,
        input wire           memrequest_busy,

        // point write, points coming in from scanning pipeline
        input wire [127:0]   points_axis_data,
        input wire           points_axis_tlast,
        input wire           points_axis_valid,
        output logic         points_axis_ready,
        output logic [16:0] points_words_written_count, // number of words written to memory for renderer to retrieve
        output logic  points_write_finished, // flag that toggles on when write is done, avoid pulse due to cdc
        output logic [16:0] points_live_point_count, // count of current points accepted by memory


        // display read, picture to be displayed going out to fifo
        output logic [127:0] display_read_axis_data,
        output logic         display_read_axis_tlast,
        output logic         display_read_axis_valid,
        input wire           display_read_axis_af, // almost full signal

        // renderer write, words coming in from the renderer each with address to write to
        input wire [127:0] renderer_write_axis_data,
        input wire [23:0] renderer_write_axis_addr,
        input wire        renderer_write_axis_tlast,
        input wire        renderer_write_axis_valid,
        output logic      renderer_write_axis_ready,
        output logic      renderer_write_finished, // toggle when write is done

        // renderer read  requests coming in from the renderer
        input wire [23:0] renderer_read_request_axis_addr,
        input wire [15:0] renderer_read_request_axis_len,
        input wire        renderer_read_request_axis_valid,
        output logic      renderer_read_request_axis_ready,

        // renderer read, responses going back out to the renderer
        output logic[127:0] renderer_read_response_axis_data,
        output logic        renderer_read_response_axis_tlast,
        output logic        renderer_read_response_axis_valid,
        input wire          renderer_read_response_axis_af, // almost full signal to check for space for read response

        // laser write, laser on rows coming in from scanning pipeline
        input wire [127:0] laser_write_axis_data,
        input wire         laser_write_axis_tlast,
        input wire         laser_write_axis_valid,
        output logic       laser_write_axis_ready,

        // laser read, rerquests coming in from scanning pipeline,same  address is offset into laser block
        input wire [16:0] laser_read_request_axis_addr,
        input wire [15:0] laser_read_request_axis_len,
        input wire        laser_read_request_axis_valid,
        output logic      laser_read_request_axis_ready,

        //laser request going back out to scaniing pipeline
        output logic [127:0]   laser_read_response_axis_data,
        output logic           laser_read_response_axis_tlast,
        output logic           laser_read_response_axis_valid,
        input wire             laser_read_response_axis_af // almost full signal to check if theres space for response


);
 // state machine and enum used to move different stakeholders in round robin structure
    typedef enum {
      	READ_DISPLAY,
      	WRITE_POINTS,
        WRITE_RENDERER,
        READ_RENDERER,
        WRITE_LASER,
        READ_LASER
    } memory_arbiter_state;
    memory_arbiter_state state;

    // fsm to move between different stakeholders

    always_ff @(posedge clk) begin
        if(rst) begin
            state <= READ_DISPLAY;
        end else begin
            case(state)
                READ_DISPLAY: begin
                    state <= WRITE_POINTS;
                end
                WRITE_POINTS: begin
                    state <= WRITE_RENDERER;
                end
                WRITE_RENDERER: begin
                    state <= READ_RENDERER;
                end
                READ_RENDERER: begin
                    state <= WRITE_LASER;
                end
                WRITE_LASER: begin
                    state <= READ_LASER;
                end
                READ_LASER: begin
                    state <= READ_DISPLAY;
                end
                default: begin
                    state <= READ_DISPLAY;
                end
            endcase
        end
    end

    // points write logic //
    // Define signal that will be used when to accept points

    assign points_axis_ready = !memrequest_busy && (state == WRITE_POINTS);
    logic point_write_accept;
    assign point_write_accept = points_axis_valid && points_axis_ready;

    // define write address
    logic [16:0] point_write_address;
    assign points_live_point_count = point_write_address;

    always_ff @(posedge clk) begin
        if(rst) begin
            points_words_written_count <= 0;
        end else
         if(point_write_accept && points_axis_tlast) begin
            points_words_written_count <= point_write_address + 1; // +1 because we start at 0
        end
    end

    evt_counter #(.MAX_COUNT(MAX_ADDRESS))
    point_write_address_counter(
        .clk(clk),
        .rst(rst || (point_write_accept && points_axis_tlast)),
        .evt(point_write_accept),
        .count(point_write_address)
    );
    ///

    // display read logic //
    //define signal that will be used to control when to isssue a read

    logic read_display_valid;
    assign read_display_valid = ~display_read_axis_af && ( state ==READ_DISPLAY);
    logic read_display_ready;
    assign read_display_ready = !memrequest_busy && (state == READ_DISPLAY);

    // define read addresss counters for display read

    logic [16:0] display_read_address;
    evt_counter #(.MAX_COUNT(MAX_ADDRESS))
    display_read_address_counter(
        .clk(clk),
        .rst(rst),
        .evt(read_display_valid && read_display_ready),
        .count(display_read_address)
    );

    logic display_read_last_addr;
    assign display_read_last_addr = display_read_address == MAX_ADDRESS - 1;

    //

    // renderer write logic //
    // define signal used to issue a write for renderer
    assign renderer_write_axis_ready = !memrequest_busy && (state == WRITE_RENDERER);
    logic renderer_write_accept;
    assign renderer_write_accept = renderer_write_axis_valid && renderer_write_axis_ready;

    ///

    // renderer read logic //
    // define signals used to issue a read for renderer

    // renderer read logic //
    logic renderer_read_request_active; // request is in progress
    logic [23:0] renderer_read_address; // next address to read from
    logic [15:0] renderer_read_remaining; // remaining words to read

    // we can accept new requests when we are not working on any
    assign renderer_read_request_axis_ready =  ~renderer_read_request_active;
    logic renderer_read_request_accept;
    //this moves the request to us this
    assign renderer_read_request_accept = renderer_read_request_axis_valid && renderer_read_request_axis_ready;

    // this moves the request to memory controller
    logic renderer_read_accept_into_mem;
    assign renderer_read_accept_into_mem = renderer_read_request_active && (state == READ_RENDERER)
    &&  !memrequest_busy && !renderer_read_response_axis_af;

    // flag for last word of read request
    logic renderer_read_last;
    assign renderer_read_last = (renderer_read_remaining == 1);

    // register used to read requests and keep up with flags
    always_ff @(posedge clk) begin
        if(rst) begin
            renderer_read_request_active <= 0;
            renderer_read_address <= 0;
            renderer_read_remaining <= 0;
        end else begin
            if(renderer_read_request_accept) begin
                // new request store how long it is and its addr
                renderer_read_request_active <= 1;
                renderer_read_address <= renderer_read_request_axis_addr;
                renderer_read_remaining <= renderer_read_request_axis_len;
            end else if(renderer_read_accept_into_mem) begin
                // move read addr forward and update flag
                renderer_read_remaining <= renderer_read_remaining - 1;

                if(renderer_read_remaining == 1) begin
                    renderer_read_request_active <= 0;
                end else begin
                    renderer_read_address <= renderer_read_address + 1;
                end
            end
        end
    end


    // laser write logic //
    // Define signals used to save laser on rows

    assign laser_write_axis_ready = !memrequest_busy && (state == WRITE_LASER);
    logic laser_write_accept;
    assign laser_write_accept = laser_write_axis_valid && laser_write_axis_ready;

    // after last addr we reset counter
    logic [16:0] laser_write_address;
    // counter for laser on rows
    evt_counter #(.MAX_COUNT(MAX_ADDRESS))
    laser_write_address_counter(
        .clk(clk),
        .rst(rst || (laser_write_accept && laser_write_axis_tlast)),
        .evt(laser_write_accept),
        .count(laser_write_address)
    );

    //

    // laser read logic //
    // signals for reading the points from laser on capture

    logic laser_read_request_active; // request is in progress
    logic [16:0] laser_read_address; // next address to read from
    logic [15:0] laser_read_remaining; // remaining words to read

    // we can accept new requests when we are not working on any
    assign laser_read_request_axis_ready =  ~laser_read_request_active;

    logic laser_read_request_accept;
    //this moves the request to us
    assign laser_read_request_accept = laser_read_request_axis_valid && laser_read_request_axis_ready;

    // this moves the request to memory controller
    logic laser_read_accept_into_mem;
    assign laser_read_accept_into_mem = laser_read_request_active && (state == READ_LASER)
    &&  !memrequest_busy && !laser_read_response_axis_af;

    // flag for last word of read
    logic laser_read_last;
    assign laser_read_last = (laser_read_remaining == 1);

    // register used to read requests and keep up with flags
    always_ff @(posedge clk) begin
        if(rst) begin
            laser_read_request_active <= 0;
            laser_read_address <= 0;
            laser_read_remaining <= 0;
        end else begin
            if(laser_read_request_accept) begin
                // new request store how long it is and its addr
                laser_read_request_active <= 1;
                laser_read_address <= laser_read_request_axis_addr;
                laser_read_remaining <= laser_read_request_axis_len;
            end else if(laser_read_accept_into_mem) begin
                // move read addr forward and update flag
                laser_read_remaining <= laser_read_remaining - 1;

                if(laser_read_remaining == 1) begin
                    laser_read_request_active <= 0;
                end else begin
                    laser_read_address <= laser_read_address + 1;
                end
            end
        end
    end

 // building the request to memory controller //

    // enum to keep track of who is askin for memory
    typedef enum logic [2:0] {
        DISPLAY,
        POINTS,
        RENDERER_WRITE,
        RENDERER_READ,
        LASER_WRITE,
        LASER_READ
        } who_is_asking;

    who_is_asking request_stakeholder;
    logic request_last;


    always_comb begin
        case(state)
            WRITE_POINTS: begin
                memrequest_addr = {POINT_WRITE_BLOCK, point_write_address};
                memrequest_en = point_write_accept;
                memrequest_write_enable = point_write_accept;
                memrequest_write_data = points_axis_data;
                request_stakeholder= POINTS;
                request_last= points_axis_tlast;
            end
            READ_DISPLAY: begin
                memrequest_addr = {DISPLAY_READ_BLOCK, display_read_address};
                memrequest_en =  read_display_valid && read_display_ready;
                memrequest_write_enable = 0;
                memrequest_write_data = 0;
                request_stakeholder= DISPLAY;
                request_last= display_read_last_addr;
            end
            WRITE_RENDERER: begin
                memrequest_addr = {renderer_write_axis_addr};  // addr comes in as input
                memrequest_en = renderer_write_accept;
                memrequest_write_enable = renderer_write_accept;
                memrequest_write_data = renderer_write_axis_data;
                request_stakeholder= RENDERER_WRITE;
                request_last= renderer_write_axis_tlast;
            end
            READ_RENDERER: begin
                memrequest_addr = {renderer_read_address}; // addr comes in as input
                memrequest_en = renderer_read_accept_into_mem;
                memrequest_write_enable = 0;
                memrequest_write_data = 0;
                request_stakeholder= RENDERER_READ;
                request_last= renderer_read_last;
            end
            WRITE_LASER: begin
                memrequest_addr = {LASER_ON_BLOCK, laser_write_address};
                memrequest_en = laser_write_accept;
                memrequest_write_enable = laser_write_accept;
                memrequest_write_data = laser_write_axis_data;
                request_stakeholder= LASER_WRITE;
                request_last= laser_write_axis_tlast;
            end
            READ_LASER: begin
                memrequest_addr = {LASER_ON_BLOCK, laser_read_address};
                memrequest_en = laser_read_accept_into_mem;
                memrequest_write_enable = 0;
                memrequest_write_data = 0;
                request_stakeholder= LASER_READ;
                request_last= laser_read_last;
            end
            default: begin
                memrequest_addr = 0;
                memrequest_en = 0;
                memrequest_write_data = 0;
                memrequest_write_enable = 0;
                request_stakeholder= DISPLAY;
                request_last= 0;

            end
        endcase
    end


    ///
    // construct request info and response info to memory controller//

    // oldest response is next to be sent out

    logic command_fifo_full;
    logic command_fifo_empty;


    logic [2:0] stakeholder_response; // who is the answer for
    logic response_write_enable; // is it a write
    logic response_last; // is it the last word


    command_fifo #(.DEPTH(64),.WIDTH(5)) request_response_fifo(
        .clk(clk),
        .rst(rst),
        .write((memrequest_en && !memrequest_busy)),
        .command_in({request_stakeholder, memrequest_write_enable,request_last}),
        .full(command_fifo_full),
        .command_out({stakeholder_response,response_write_enable,response_last}),
        .read(memrequest_complete),
        .empty(command_fifo_empty)
    );
    ///

    // logic handling sending responses from memory back to stakeholders //
    // the word fifo spits out in order of oldest to newest

    // read response came back
    logic read_response;
    assign read_response = memrequest_complete && ~response_write_enable;

    assign display_read_axis_data = memrequest_resp_data;
    assign display_read_axis_tlast = response_last;
    assign display_read_axis_valid = (read_response &&
     (stakeholder_response == DISPLAY)); // display request finished

    // rederer read assignments
    assign renderer_read_response_axis_data = memrequest_resp_data; // data
    assign renderer_read_response_axis_tlast = response_last; // last
    assign renderer_read_response_axis_valid = read_response &&
     (stakeholder_response == RENDERER_READ); //finished and valid


   // laser read response assignments
   assign laser_read_response_axis_data = memrequest_resp_data;
   assign laser_read_response_axis_tlast = response_last;
   assign laser_read_response_axis_valid = read_response && (stakeholder_response == LASER_READ);


   always_ff @(posedge clk) begin // register toggling putting when write is done for renderer and points
    if(rst) begin
        renderer_write_finished <= 0;
        points_write_finished <= 0;
    end else begin
        if(memrequest_complete && response_last && (stakeholder_response == RENDERER_WRITE)) begin
            renderer_write_finished <= ~renderer_write_finished;

        end else if (memrequest_complete && response_last && (stakeholder_response == POINTS)) begin
            points_write_finished <= ~points_write_finished;
        end
    end
   end

endmodule

`default_nettype wire
