`default_nettype none
module rotate_y (
    input  wire                clk,
    input  wire                rst,


    input  wire signed  [15:0] sin_a,      
    input  wire signed  [15:0] cos_a,     


    input  wire         [63:0] in_data,    
    input  wire                in_valid,
    input  wire                in_last,

    output logic        [63:0] out_data,
    output logic               out_valid,
    output logic               out_last
);

    logic signed [15:0] x, y, z;
    logic [15:0] rgb;
    assign x = in_data[15:0];
    assign y = in_data[31:16];
    assign z = in_data[47:32];
    assign rgb = in_data[63:48];

    logic signed [31:0] product_xc, product_zc, product_xs, product_zs;
    logic signed [15:0] rotated_x, rotated_z;
    
    logic signed [15:0] y_s2;
    logic [15:0] rgb_s2;


    always_ff @(posedge clk) begin
        if (in_valid) begin
            product_xc <= x*cos_a;   
            product_zs <= z*sin_a;     
            product_xs <= x*sin_a;   
            product_zc <= z*cos_a;
        end 
        rotated_x <= (product_xc + product_zs) >>> 14;           
        rotated_z <= (product_zc - product_xs) >>> 14;        
    end

    //delays signals by 2 cycles to match calculation delay
    pipe #(.WIDTH(34), .STAGES(2)) delay (
    .clk(clk), .rst(rst),
    .d_in ({in_valid, in_last, rgb, y}),
    .d_out({out_valid, out_last, rgb_s2, y_s2})
    );


    assign out_data = {rgb_s2, rotated_z, y_s2, rotated_x};
 
    
endmodule
`default_nettype wire