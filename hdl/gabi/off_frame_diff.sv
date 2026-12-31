module off_frame_diff #(
    parameter H_RES      = 1280,
    parameter V_RES      = 720,
    parameter ROW_STRIDE = 3
) (
    input wire clk, 
    input wire rst, 

    input wire laser_on, 
    input wire capturing, 

    input wire pixel_valid, 
    input wire [10:0] pixel_h, 
    input wire [9:0] pixel_v, 
    input wire [15:0] pixel_rgb, 

    // stuff to/from arbiter: write off frame
    input wire wr_ready,
    output logic [127:0] wr_data, 
    output logic wr_valid, 
    output logic wr_last, 

    // stuff to/from arbiter: read off frame
    input wire rd_req_ready,
    input wire [127:0] rd_data,
    input wire rd_valid,
    input wire rd_last, 
    output logic [16:0] rd_addr, 
    output logic [15:0] rd_len, 
    output logic rd_req_valid, 
    output logic rd_almost_full, 

    // stuff to stripe_detect:
    output logic [4:0] r_off, 
    output logic r_off_valid, 
    input wire[10:0] col_lookup, 
    output logic [15:0] rgb_off

); 
    localparam WORDS_PER_ROW = H_RES / 8; 
    localparam KEPT_ROWS = (V_RES + ROW_STRIDE - 1) / ROW_STRIDE;

    typedef enum logic [1:0] {ROW_IDLE, ROW_REQ, ROW_FILL} rowstate_t;  
    rowstate_t rowstate; 

    (* ram_style = "block" *) logic [15:0] linebuffer0_pixel [0:H_RES-1];
    (* ram_style = "block" *) logic [15:0] linebuffer1_pixel [0:H_RES-1];
    (* ram_style = "block" *) logic [15:0] linebuffer0_color [0:H_RES-1];
    (* ram_style = "block" *) logic [15:0] linebuffer1_color [0:H_RES-1];
    logic [15:0] linebuffer0_pixel_q, linebuffer1_pixel_q, linebuffer0_color_q, linebuffer1_color_q; // registered BRAM reads
    logic linebuffer_we0, linebuffer_we1;

    logic frame_start; 
    logic on_active, off_active;
    
    logic fill_busy; 
    logic have_slot_ready;
    logic row_end; 
    logic row_kept;
    logic [7:0] row_slot; // slot of the last kept row

    logic [127:0] pack; 
    logic [2:0] pack_n; 
    logic [7:0] fetch_slot; 
    logic [16:0] fetch_addr;
    logic [7:0] fill_word; 
    logic [10:0] fill_px; 
    logic [127:0] fill_data; 
    logic [2:0] fill_n;  
    logic [1:0] phase;

    logic pixel_copy_valid; //we want the pixel delayd 1 clock cycle
    logic [15:0] pixel_off;
    logic [10:0] pixel_copy_h; 
    logic [9:0] pixel_copy_v; 
    logic [15:0] pixel_copy_rgb; 
    
    assign frame_start = pixel_valid && pixel_h == 0 && pixel_v == 0; 
    assign row_end = pixel_copy_valid && pixel_copy_h == H_RES - 1;
    assign rd_almost_full = fill_busy; 
    assign on_active = capturing && laser_on;
    assign off_active = capturing && !laser_on; 
    assign r_off = pixel_off[15:11];

    assign linebuffer_we0 = !rst && laser_on && (rowstate == ROW_FILL) && fill_busy && !fetch_slot[0];
    assign linebuffer_we1 = !rst && laser_on && (rowstate == ROW_FILL) && fill_busy && fetch_slot[0];
    always_ff @(posedge clk) begin 
        if (linebuffer_we0) begin 
            linebuffer0_pixel[fill_px] <= fill_data[15:0];
            linebuffer0_color[fill_px] <= fill_data[15:0];
        end
        if (linebuffer_we1) begin 
            linebuffer1_pixel[fill_px] <= fill_data[15:0];
            linebuffer1_color[fill_px] <= fill_data[15:0];
        end
        linebuffer0_pixel_q <= linebuffer0_pixel[pixel_h];
        linebuffer1_pixel_q <= linebuffer1_pixel[pixel_h];
        linebuffer0_color_q <= linebuffer0_color[col_lookup];
        linebuffer1_color_q <= linebuffer1_color[col_lookup];
    end

    always_ff @(posedge clk) begin 
        pixel_copy_valid <= pixel_valid;
        pixel_copy_h <= pixel_h;
        pixel_copy_v <= pixel_v;
        pixel_copy_rgb <= pixel_rgb;

        pixel_off <= row_slot[0] ? linebuffer1_pixel_q : linebuffer0_pixel_q;
        rgb_off <= row_slot[0] ? linebuffer1_color_q : linebuffer0_color_q;
        r_off_valid <= on_active && pixel_copy_valid && row_kept && have_slot_ready;
        if (wr_valid && wr_ready) begin
            wr_valid <= 1'b0;
        end


        if (rst) begin 
            row_kept <= 0; 
            row_slot <= 0; 
            pack_n <= 0; 
            wr_valid <= 1'b0; 
            wr_last <= 1'b0;
            rowstate <= ROW_IDLE; 
            rd_req_valid <= 1'b0; 
            fetch_slot <= 0; 
            fetch_addr <= 0; 
            fill_busy <= 1'b0; 
            fill_word <= 0; 
            fill_n <= 0; 
            have_slot_ready <= 1'b0;
        end 
        
        
        else begin 
            //keep row logic
            if (frame_start) begin 
                row_kept <= 1'b1; 
                row_slot <= 0; 
                phase <= 0;
            end else if (row_end) begin 
                if (phase == ROW_STRIDE - 1 && pixel_copy_v + 1 < V_RES) begin
                    phase <= 0;
                    row_kept <= 1'b1; 
                    row_slot <= row_slot + 1'b1; 
                end else begin 
                    phase <= phase + 1'b1; 
                    row_kept <= 1'b0; 
                end
            end

            //off frame pack & send
            if (!off_active) begin
               pack_n <= 0; 
            end else if (pixel_copy_valid && row_kept) begin
                pack <= {pixel_copy_rgb, pack[127:16]};
                pack_n <= pack_n + 1'b1; 
                if (pack_n == 3'd7) begin
                    wr_data <= {pixel_copy_rgb, pack[127:16]}; 
                    wr_valid <= 1'b1; 
                    wr_last <= (row_slot == KEPT_ROWS - 1) && (pixel_copy_h == H_RES - 1);
                end
            end 

            // on frame logic... fetch slot 0 asap and then k+1 while k comes
            if (!laser_on) begin 
                rowstate <= ROW_IDLE; 
                rd_req_valid <= 1'b0; 
                fetch_slot <= 0; 
                fetch_addr <= 0;
                fill_busy <= 1'b0; 
                fill_word <= 0; 
                fill_n <= 0; 
                have_slot_ready <= 1'b0;
            end else case (rowstate) 
                ROW_IDLE: begin 
                    if (!have_slot_ready) begin 
                        rd_addr <= 0; 
                        rd_len <= WORDS_PER_ROW; 
                        rd_req_valid <= 1'b1;
                        rowstate <= ROW_REQ;
                    end else if (on_active &&row_kept && (fetch_slot == row_slot) && (row_slot + 1 < KEPT_ROWS)) begin
                        fetch_slot <= row_slot + 1'b1; 
                        rd_addr <= fetch_addr + WORDS_PER_ROW;
                        fetch_addr <= fetch_addr + WORDS_PER_ROW;
                        rd_len <= WORDS_PER_ROW; 
                        rd_req_valid <= 1'b1; 
                        rowstate <= ROW_REQ; 
                    end
                end
                ROW_REQ: if (rd_req_ready) begin 
                    rd_req_valid <= 1'b0; 
                    fill_word <= 0; 
                    rowstate <= ROW_FILL;
                end
                ROW_FILL: begin 
                    if (rd_valid && !fill_busy) begin 
                        fill_data <= rd_data; 
                        fill_busy <= 1'b1; 
                        fill_n <= 0; 
                        fill_px <= fill_word * 8; 
                    end
                    if (fill_busy) begin 
                        // if (fetch_slot[0]) begin 
                        //     linebuffer1[fill_px] <= fill_data[15:0]; 
                        // end else begin 
                        //     linebuffer0[fill_px] <= fill_data[15:0];
                        // end

                        fill_data <= fill_data >> 16; 
                        fill_px <= fill_px + 1'b1; 
                        fill_n <= fill_n + 1'b1;
                        if (fill_n == 3'd7) begin 
                            fill_busy <= 1'b0; 
                            fill_word <= fill_word + 1'b1; 
                            if (fill_word == WORDS_PER_ROW - 1) begin
                                have_slot_ready <= 1'b1; 
                                rowstate <= ROW_IDLE;
                            end
                        end 
                    end
                end
                default: rowstate <= ROW_IDLE;
            endcase
        end
    end

endmodule 

`default_nettype wire
