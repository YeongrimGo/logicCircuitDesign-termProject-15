`timescale 1ns / 1ps

// =============================================================================
// Module: password_register
// Description:
//   - Stores 4-digit BCD entered password (input_pwd[15:0], left-to-right):
//       input_pwd[15:12] = 1st digit (leftmost)
//       input_pwd[11:8]  = 2nd digit
//       input_pwd[7:4]   = 3rd digit
//       input_pwd[3:0]   = 4th digit (rightmost)
//   - Tracks current entered length in digit_cnt (0..4).
//   - Supports push_digit (append), pop_digit (1-digit backspace),
//     clear_input (reset input buffer), and update_stored (save new 4-digit
//     password into stored_pwd when digit_cnt == 4).
// =============================================================================
module password_register #(
    parameter [15:0] INIT_PASSWORD = 16'h0000
) (
    input  wire        clk,
    input  wire        sys_rst,
    input  wire        push_digit,
    input  wire        pop_digit,
    input  wire        clear_input,
    input  wire        update_stored,
    input  wire [3:0]  digit_in,
    output reg  [15:0] input_pwd  = 16'h0000,
    output reg  [2:0]  digit_cnt  = 3'd0,
    output reg  [15:0] stored_pwd = INIT_PASSWORD
);

    always @(posedge clk) begin
        if (sys_rst) begin
            stored_pwd <= INIT_PASSWORD;
            input_pwd  <= 16'h0000;
            digit_cnt  <= 3'd0;
        end else begin
            // Update stored master password only when all 4 digits are present.
            // Uses NBA semantics so simultaneous update_stored + clear_input
            // safely commits input_pwd into stored_pwd before clearing input_pwd.
            if (update_stored && (digit_cnt == 3'd4)) begin
                stored_pwd <= input_pwd;
            end else begin
                stored_pwd <= stored_pwd;
            end

            if (clear_input) begin
                input_pwd <= 16'h0000;
                digit_cnt <= 3'd0;
            end else if (pop_digit) begin
                case (digit_cnt)
                    3'd1: begin
                        input_pwd[15:12] <= 4'd0;
                        digit_cnt        <= 3'd0;
                    end
                    3'd2: begin
                        input_pwd[11:8]  <= 4'd0;
                        digit_cnt        <= 3'd1;
                    end
                    3'd3: begin
                        input_pwd[7:4]   <= 4'd0;
                        digit_cnt        <= 3'd2;
                    end
                    3'd4: begin
                        input_pwd[3:0]   <= 4'd0;
                        digit_cnt        <= 3'd3;
                    end
                    3'd0: begin
                        // Already empty: ignore underflow
                        input_pwd <= input_pwd;
                        digit_cnt <= 3'd0;
                    end
                    default: begin
                        // Self-recover from unreachable digit_cnt (5..7)
                        input_pwd <= 16'h0000;
                        digit_cnt <= 3'd0;
                    end
                endcase
            end else if (push_digit) begin
                case (digit_cnt)
                    3'd0: begin
                        input_pwd[15:12] <= digit_in;
                        digit_cnt        <= 3'd1;
                    end
                    3'd1: begin
                        input_pwd[11:8]  <= digit_in;
                        digit_cnt        <= 3'd2;
                    end
                    3'd2: begin
                        input_pwd[7:4]   <= digit_in;
                        digit_cnt        <= 3'd3;
                    end
                    3'd3: begin
                        input_pwd[3:0]   <= digit_in;
                        digit_cnt        <= 3'd4;
                    end
                    3'd4: begin
                        // Already full: ignore overflow
                        input_pwd <= input_pwd;
                        digit_cnt <= 3'd4;
                    end
                    default: begin
                        // Self-recover from unreachable digit_cnt (5..7)
                        input_pwd <= 16'h0000;
                        digit_cnt <= 3'd0;
                    end
                endcase
            end
        end
    end

endmodule
