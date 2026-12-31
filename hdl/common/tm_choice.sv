module tm_choice (
  input wire [7:0] d,
  output logic [8:0] q_m
);

  logic [3:0] number_of_ones;

  always_comb begin

    number_of_ones = d[0] + d[1] + d[2] + d[3] + d[4] + d[5] + d[6] + d[7];

    q_m[0] = d[0];

    if ((number_of_ones > 4) ||
        ((number_of_ones == 4) && !d[0])) begin
        q_m[1] = ~(d[1] ^ q_m[0]);
        q_m[2] = ~(d[2] ^ q_m[1]);
        q_m[3] = ~(d[3] ^ q_m[2]);
        q_m[4] = ~(d[4] ^ q_m[3]);
        q_m[5] = ~(d[5] ^ q_m[4]);
        q_m[6] = ~(d[6] ^ q_m[5]);
        q_m[7] = ~(d[7] ^ q_m[6]);
        q_m[8] = 1'b0;

    end else begin
        q_m[1] = d[1] ^ q_m[0];
        q_m[2] = d[2] ^ q_m[1];
        q_m[3] = d[3] ^ q_m[2];
        q_m[4] = d[4] ^ q_m[3];
        q_m[5] = d[5] ^ q_m[4];
        q_m[6] = d[6] ^ q_m[5];
        q_m[7] = d[7] ^ q_m[6];
        q_m[8] = 1'b1;

    end

  end

endmodule