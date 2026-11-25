`timescale 1ns / 1ps

module password_register #(
    parameter [7:0] INIT_PASSWORD = 8'h00
) (
    input  wire       clk,
    input  wire       sys_rst,
    input  wire       load_upper,
    input  wire       load_lower,
    input  wire       clear_input,
    input  wire [3:0] sw_in,
    output reg  [7:0] input_pwd,
    output reg  [7:0] stored_pwd
);

    always @(posedge clk) begin
        if (sys_rst) begin
            stored_pwd <= INIT_PASSWORD;
            input_pwd  <= 8'h00;
        end else begin
            // Kept as a register for future optional password-change extension
            stored_pwd <= stored_pwd;

            if (clear_input) begin
                input_pwd <= 8'h00;
            end else begin
                if (load_upper) begin
                    input_pwd[7:4] <= sw_in;
                end
                if (load_lower) begin
                    input_pwd[3:0] <= sw_in;
                end
            end
        end
    end

endmodule
