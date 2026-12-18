`timescale 1ns / 1ps

// =============================================================================
// Module: input_control
// Description:
//   - 2-FF synchronizers for system reset (DIP_SW8), mode switch (DIP_SW1),
//     debug switch (DIP_SW2), and 12 push buttons (KEY01..KEY12).
//   - Independent debouncers and rising-edge one-shot detectors for all 12
//     push buttons in HBE-Combo II-DLD PUSH SWITCH (OFF) mode:
//       key_btn[0..8]  (KEY01..KEY09) -> digits 1..9
//       key_btn[9]     (KEY10, *)     -> confirm_pulse (Enter)
//       key_btn[10]    (KEY11)        -> digit 0
//       key_btn[11]    (KEY12, #)     -> back_pulse (Backspace)
//   - Mutually exclusive registered 1-clock pulses (back > confirm > digit).
// =============================================================================
module input_control #(
    parameter integer DEBOUNCE_CYCLES = 20_000, // 20 ms at 1 MHz
    parameter [0:0]   BTN_ACTIVE_LOW  = 1'b0,   // Board push buttons: Active-High
    parameter [0:0]   SW_ACTIVE_LOW   = 1'b0    // Board DIP switches: Active-High
) (
    input  wire        clk,
    input  wire        rst_sw,        // DIP_SW8 (system reset)
    input  wire        mode_chg_sw,   // DIP_SW1 (0: verify, 1: change pwd)
    input  wire        debug_sw,      // DIP_SW2 (1: debug pwd display)
    input  wire [11:0] key_btn,       // KEY01..KEY12 (bit 0 = KEY01 .. bit 11 = KEY12)
    output wire        sys_rst,
    output wire        mode_chg_sync,
    output wire        debug_sync,
    output reg         digit_pulse   = 1'b0,
    output reg  [3:0]  digit_val     = 4'd0,
    output reg         confirm_pulse = 1'b0,
    output reg         back_pulse    = 1'b0
);

    localparam [31:0] DB_LIMIT = (DEBOUNCE_CYCLES > 0) ? (DEBOUNCE_CYCLES - 1) : 32'd0;

    // -------------------------------------------------------------------------
    // Polarity normalization (internal signals are Active-High)
    // -------------------------------------------------------------------------
    wire        rst_norm;
    wire        mode_chg_norm;
    wire        debug_norm;
    wire [11:0] key_norm;

    assign rst_norm      = SW_ACTIVE_LOW  ? ~rst_sw      : rst_sw;
    assign mode_chg_norm = SW_ACTIVE_LOW  ? ~mode_chg_sw : mode_chg_sw;
    assign debug_norm    = SW_ACTIVE_LOW  ? ~debug_sw    : debug_sw;
    assign key_norm      = BTN_ACTIVE_LOW ? ~key_btn     : key_btn;

    // -------------------------------------------------------------------------
    // 2-FF synchronizer for system reset (always active)
    // -------------------------------------------------------------------------
    (* ASYNC_REG = "TRUE" *) reg rst_ff1 = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg rst_ff2 = 1'b0;

    always @(posedge clk) begin
        rst_ff1 <= rst_norm;
        rst_ff2 <= rst_ff1;
    end

    assign sys_rst = rst_ff2;

    // -------------------------------------------------------------------------
    // 2-FF synchronizers for DIP_SW1 (mode_chg) and DIP_SW2 (debug)
    // -------------------------------------------------------------------------
    (* ASYNC_REG = "TRUE" *) reg mode_chg_ff1 = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg mode_chg_ff2 = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg debug_ff1    = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg debug_ff2    = 1'b0;

    always @(posedge clk) begin
        if (sys_rst) begin
            mode_chg_ff1 <= 1'b0;
            mode_chg_ff2 <= 1'b0;
            debug_ff1    <= 1'b0;
            debug_ff2    <= 1'b0;
        end else begin
            mode_chg_ff1 <= mode_chg_norm;
            mode_chg_ff2 <= mode_chg_ff1;
            debug_ff1    <= debug_norm;
            debug_ff2    <= debug_ff1;
        end
    end

    assign mode_chg_sync = mode_chg_ff2;
    assign debug_sync    = debug_ff2;

    // -------------------------------------------------------------------------
    // Independent 2-FF sync + debouncer + rising-edge detector for 12 buttons
    // -------------------------------------------------------------------------
    wire [11:0] key_rise;

    genvar i;
    generate
        for (i = 0; i < 12; i = i + 1) begin : gen_key_db
            (* ASYNC_REG = "TRUE" *) reg key_ff1 = 1'b0;
            (* ASYNC_REG = "TRUE" *) reg key_ff2 = 1'b0;
            reg        key_stable   = 1'b0;
            reg        key_stable_d = 1'b0;
            reg [31:0] db_cnt       = 32'd0;

            always @(posedge clk) begin
                if (sys_rst) begin
                    key_ff1      <= 1'b0;
                    key_ff2      <= 1'b0;
                    key_stable   <= 1'b0;
                    key_stable_d <= 1'b0;
                    db_cnt       <= 32'd0;
                end else begin
                    key_ff1 <= key_norm[i];
                    key_ff2 <= key_ff1;

                    if (key_ff2 == key_stable) begin
                        db_cnt <= 32'd0;
                    end else if (db_cnt >= DB_LIMIT) begin
                        key_stable <= key_ff2;
                        db_cnt     <= 32'd0;
                    end else begin
                        db_cnt <= db_cnt + 32'd1;
                    end

                    key_stable_d <= key_stable;
                end
            end

            assign key_rise[i] = key_stable & ~key_stable_d;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Priority encoder & mutually exclusive 1-clock registered pulse outputs
    // Priority: Backspace (#, KEY12) > Confirm (*, KEY10) > Digits (0..9)
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (sys_rst) begin
            digit_pulse   <= 1'b0;
            digit_val     <= 4'd0;
            confirm_pulse <= 1'b0;
            back_pulse    <= 1'b0;
        end else begin
            digit_pulse   <= 1'b0;
            confirm_pulse <= 1'b0;
            back_pulse    <= 1'b0;

            if (key_rise[11]) begin
                // KEY12 = '#' (Backspace)
                back_pulse <= 1'b1;
            end else if (key_rise[9]) begin
                // KEY10 = '*' (Confirm / Enter)
                confirm_pulse <= 1'b1;
            end else if (key_rise[10]) begin
                // KEY11 = '0'
                digit_pulse <= 1'b1;
                digit_val   <= 4'd0;
            end else if (key_rise[0]) begin
                // KEY01 = '1'
                digit_pulse <= 1'b1;
                digit_val   <= 4'd1;
            end else if (key_rise[1]) begin
                // KEY02 = '2'
                digit_pulse <= 1'b1;
                digit_val   <= 4'd2;
            end else if (key_rise[2]) begin
                // KEY03 = '3'
                digit_pulse <= 1'b1;
                digit_val   <= 4'd3;
            end else if (key_rise[3]) begin
                // KEY04 = '4'
                digit_pulse <= 1'b1;
                digit_val   <= 4'd4;
            end else if (key_rise[4]) begin
                // KEY05 = '5'
                digit_pulse <= 1'b1;
                digit_val   <= 4'd5;
            end else if (key_rise[5]) begin
                // KEY06 = '6'
                digit_pulse <= 1'b1;
                digit_val   <= 4'd6;
            end else if (key_rise[6]) begin
                // KEY07 = '7'
                digit_pulse <= 1'b1;
                digit_val   <= 4'd7;
            end else if (key_rise[7]) begin
                // KEY08 = '8'
                digit_pulse <= 1'b1;
                digit_val   <= 4'd8;
            end else if (key_rise[8]) begin
                // KEY09 = '9'
                digit_pulse <= 1'b1;
                digit_val   <= 4'd9;
            end
        end
    end

endmodule
