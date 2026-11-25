`timescale 1ns / 1ps

module input_control #(
    parameter integer DEBOUNCE_CYCLES = 1_000_000,
    parameter [0:0]   BTN_ACTIVE_LOW  = 1'b0,
    parameter [0:0]   SW_ACTIVE_LOW   = 1'b0
) (
    input  wire       clk,
    input  wire       rst_btn,
    input  wire       confirm_btn,
    input  wire [3:0] sw,
    output wire       sys_rst,
    output wire [3:0] sw_sync,
    output reg        confirm_pulse = 1'b0
);

    localparam [31:0] DB_LIMIT = (DEBOUNCE_CYCLES > 0) ? (DEBOUNCE_CYCLES - 1) : 32'd0;

    // Polarity normalization (active-high internal representation)
    wire       rst_norm;
    wire       confirm_norm;
    wire [3:0] sw_norm;

    assign rst_norm     = BTN_ACTIVE_LOW ? ~rst_btn     : rst_btn;
    assign confirm_norm = BTN_ACTIVE_LOW ? ~confirm_btn : confirm_btn;
    assign sw_norm      = SW_ACTIVE_LOW  ? ~sw          : sw;

    // 2-FF synchronizer for reset button (always active regardless of FSM state)
    (* ASYNC_REG = "TRUE" *) reg rst_ff1 = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg rst_ff2 = 1'b0;

    always @(posedge clk) begin
        rst_ff1 <= rst_norm;
        rst_ff2 <= rst_ff1;
    end

    assign sys_rst = rst_ff2;

    // 2-FF synchronizer for 4-bit DIP switches
    (* ASYNC_REG = "TRUE" *) reg [3:0] sw_ff1 = 4'd0;
    (* ASYNC_REG = "TRUE" *) reg [3:0] sw_ff2 = 4'd0;

    always @(posedge clk) begin
        if (sys_rst) begin
            sw_ff1 <= 4'd0;
            sw_ff2 <= 4'd0;
        end else begin
            sw_ff1 <= sw_norm;
            sw_ff2 <= sw_ff1;
        end
    end

    assign sw_sync = sw_ff2;

    // 2-FF synchronizer, debouncer, and rising-edge one-shot for confirm button
    (* ASYNC_REG = "TRUE" *) reg confirm_ff1 = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg confirm_ff2 = 1'b0;
    reg        confirm_stable   = 1'b0;
    reg        confirm_stable_d = 1'b0;
    reg [31:0] db_cnt           = 32'd0;

    always @(posedge clk) begin
        if (sys_rst) begin
            confirm_ff1      <= 1'b0;
            confirm_ff2      <= 1'b0;
            confirm_stable   <= 1'b0;
            confirm_stable_d <= 1'b0;
            db_cnt           <= 32'd0;
            confirm_pulse    <= 1'b0;
        end else begin
            confirm_ff1 <= confirm_norm;
            confirm_ff2 <= confirm_ff1;

            if (confirm_ff2 == confirm_stable) begin
                db_cnt <= 32'd0;
            end else if (db_cnt >= DB_LIMIT) begin
                confirm_stable <= confirm_ff2;
                db_cnt         <= 32'd0;
            end else begin
                db_cnt <= db_cnt + 32'd1;
            end

            confirm_stable_d <= confirm_stable;
            confirm_pulse    <= confirm_stable & ~confirm_stable_d;
        end
    end

endmodule
