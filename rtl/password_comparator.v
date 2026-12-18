`timescale 1ns / 1ps

// =============================================================================
// Module: password_comparator
// Description:
//   Pure combinational 4-digit (16-bit BCD) password equality comparator.
// =============================================================================
module password_comparator (
    input  wire [15:0] input_pwd,
    input  wire [15:0] stored_pwd,
    output wire        is_match
);

    assign is_match = (input_pwd == stored_pwd);

endmodule
