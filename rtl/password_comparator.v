`timescale 1ns / 1ps

module password_comparator (
    input  wire [7:0] input_pwd,
    input  wire [7:0] stored_pwd,
    output wire       is_match
);

    assign is_match = (input_pwd == stored_pwd);

endmodule
