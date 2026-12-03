`timescale 1ns / 1ps

// =============================================================================
// Module: safe_top
// Description:
//   Top-level integration for the 4-digit keypad + 16x2 Text LCD Electronic
//   Safe targeting HBE-Combo II-DLD + Xilinx Spartan-7 (xc7s75fgga484-1).
//
//   Hardware controls (53 pins total):
//     - clk         : FPGA_CLK1 (B6, default 1 MHz)
//     - rst_sw      : DIP_SW8 (U4, Active-High system reset)
//     - mode_chg_sw : DIP_SW1 (Y1, 0=verify mode, 1=2-step password change)
//     - debug_sw    : DIP_SW2 (W3, 1=show stored password on Text LCD line 2)
//     - key_btn     : KEY01..KEY12 (PUSH SWITCH OFF mode, 1..9, *, 0, #)
//     - led[7:0]    : LED_D1..LED_D8
//     - seg_data/sel: 8-Array 7-Segment (entered password & OPEN/LOCKOUT timer)
//     - servo_pwm   : SERVO_CTRL (AA22, HiTEC HS-322HD)
//     - lcd_*       : 16x2 Text LCD (TLCD_RS, TLCD_RW, TLCD_E, TLCD_D[7:0])
//     - piezo       : PIEZO (Y21, passive buzzer melodies & key/warning tones)
// =============================================================================
module safe_top #(
    parameter integer CLK_FREQ_HZ           = 1_000_000,                       // Board CLOCK SELECT = 1 MHz
    parameter integer DEBOUNCE_CYCLES       = CLK_FREQ_HZ / 50,                // 20 ms button debounce
    parameter integer SEC_DIVIDER           = CLK_FREQ_HZ,                     // 1.0 s base tick
    parameter [6:0]   OPEN_SEC              = 7'd10,                           // Auto-lock delay (seconds)
    parameter [6:0]   LOCKOUT_SEC           = 7'd15,                           // 3-fail lockout duration (seconds)
    parameter [6:0]   MSG_SEC               = 7'd2,                            // Wrong pwd / pwd changed notice (s)
    parameter integer BLINK_HALF_CYCLES     = CLK_FREQ_HZ / 4,                 // 2 Hz lockout warning blink
    parameter integer SCAN_DIV_CYCLES       = CLK_FREQ_HZ / 1_000,             // 1 ms/digit (125 Hz 8-digit scan)
    parameter integer PWM_PERIOD_CYCLES     = CLK_FREQ_HZ / 50,                // 20 ms (50 Hz) servo frame
    parameter integer PWM_CLOSE_CYCLES      = ((CLK_FREQ_HZ / 100) * 7) / 100, // 0.7 ms (0 deg, HS-322HD)
    parameter integer PWM_OPEN_CYCLES       = ((CLK_FREQ_HZ / 100) * 15) / 100,// 1.5 ms (90 deg, HS-322HD)
    parameter integer LCD_POWER_WAIT_CYCLES = CLK_FREQ_HZ / 50,                // 20 ms HD44780 power-on wait
    parameter integer LCD_LONG_WAIT_CYCLES  = CLK_FREQ_HZ / 200,               // 5 ms init / clear wait
    parameter integer LCD_STEP_WAIT_CYCLES  = CLK_FREQ_HZ / 5_000,             // 200 us cmd / char wait
    parameter integer LCD_E_HALF_CYCLES     = (CLK_FREQ_HZ >= 500_000) ? (CLK_FREQ_HZ / 500_000) : 1,
    parameter integer PIEZO_UNIT_CYCLES     = CLK_FREQ_HZ / 50,                // 20 ms melody base unit
    parameter integer PIEZO_TONE_DIV        = 1,                               // 1 on board; >1 speeds up sim
    parameter [15:0]  INIT_PASSWORD         = 16'h0000,                        // Initial 4-digit BCD password (0000)
    parameter [0:0]   BTN_ACTIVE_LOW        = 1'b0,                            // Combo II-DLD: Active-High buttons
    parameter [0:0]   SW_ACTIVE_LOW         = 1'b0,                            // Combo II-DLD: Active-High DIP switches
    parameter [0:0]   SEG_ACTIVE_LOW        = 1'b0,                            // Combo II-DLD: Active-High seg data
    parameter [0:0]   DIGIT_ACTIVE_LOW      = 1'b1,                            // Combo II-DLD: Active-Low 8-Array S0..S7
    parameter [0:0]   DIGIT_ORDER_REV       = 1'b1                             // 1: S0=leftmost(D7) .. S7=rightmost(D0) on Combo II-DLD
) (
    input  wire        clk,
    input  wire        rst_sw,
    input  wire        mode_chg_sw,
    input  wire        debug_sw,
    input  wire [11:0] key_btn,
    output wire [7:0]  led,
    output wire [7:0]  seg_data,
    output wire [7:0]  seg_sel,
    output wire        servo_pwm,
    output wire        lcd_rs,
    output wire        lcd_rw,
    output wire        lcd_e,
    output wire [7:0]  lcd_data,
    output wire        piezo
);

    // Derived PIEZO half-period limits (safe against overflow and clamped >= 1)
    localparam integer P_TDIV    = (PIEZO_TONE_DIV >= 1) ? PIEZO_TONE_DIV : 1;
    localparam integer P_HALF_C4 = (((CLK_FREQ_HZ / 1047) / P_TDIV) > 1) ? (((CLK_FREQ_HZ / 1047) / P_TDIV) - 1) : 1;
    localparam integer P_HALF_E4 = (((CLK_FREQ_HZ / 1319) / P_TDIV) > 1) ? (((CLK_FREQ_HZ / 1319) / P_TDIV) - 1) : 1;
    localparam integer P_HALF_F4 = (((CLK_FREQ_HZ / 1397) / P_TDIV) > 1) ? (((CLK_FREQ_HZ / 1397) / P_TDIV) - 1) : 1;
    localparam integer P_HALF_G4 = (((CLK_FREQ_HZ / 1568) / P_TDIV) > 1) ? (((CLK_FREQ_HZ / 1568) / P_TDIV) - 1) : 1;
    localparam integer P_HALF_A4 = (((CLK_FREQ_HZ / 1760) / P_TDIV) > 1) ? (((CLK_FREQ_HZ / 1760) / P_TDIV) - 1) : 1;
    localparam integer P_HALF_C5 = (((CLK_FREQ_HZ / 2093) / P_TDIV) > 1) ? (((CLK_FREQ_HZ / 2093) / P_TDIV) - 1) : 1;

    // Internal interconnects
    wire        sys_rst;
    wire        mode_chg_sync;
    wire        debug_sync;
    wire        digit_pulse;
    wire [3:0]  digit_val;
    wire        confirm_pulse;
    wire        back_pulse;

    wire        push_digit;
    wire        pop_digit;
    wire        clear_input;
    wire        update_stored;
    wire [15:0] input_pwd;
    wire [2:0]  digit_cnt;
    wire [15:0] stored_pwd;
    wire        is_match;

    wire [3:0]  state;
    wire        inc_fail;
    wire        clear_fail;
    wire        start_open;
    wire        start_lockout;
    wire        start_msg;

    wire [1:0]  fail_cnt;
    wire [6:0]  rem_sec;
    wire        open_done;
    wire        lockout_done;
    wire        msg_done;
    wire        alert_blink;
    wire        heartbeat;

    // -------------------------------------------------------------------------
    // 1. Input synchronization, 12-button debouncing & one-shot pulse decode
    // -------------------------------------------------------------------------
    input_control #(
        .DEBOUNCE_CYCLES (DEBOUNCE_CYCLES),
        .BTN_ACTIVE_LOW  (BTN_ACTIVE_LOW),
        .SW_ACTIVE_LOW   (SW_ACTIVE_LOW)
    ) u_input_control (
        .clk           (clk),
        .rst_sw        (rst_sw),
        .mode_chg_sw   (mode_chg_sw),
        .debug_sw      (debug_sw),
        .key_btn       (key_btn),
        .sys_rst       (sys_rst),
        .mode_chg_sync (mode_chg_sync),
        .debug_sync    (debug_sync),
        .digit_pulse   (digit_pulse),
        .digit_val     (digit_val),
        .confirm_pulse (confirm_pulse),
        .back_pulse    (back_pulse)
    );

    // -------------------------------------------------------------------------
    // 2. 4-digit BCD password register & 16-bit combinational comparator
    // -------------------------------------------------------------------------
    password_register #(
        .INIT_PASSWORD (INIT_PASSWORD)
    ) u_password_register (
        .clk           (clk),
        .sys_rst       (sys_rst),
        .push_digit    (push_digit),
        .pop_digit     (pop_digit),
        .clear_input   (clear_input),
        .update_stored (update_stored),
        .digit_in      (digit_val),
        .input_pwd     (input_pwd),
        .digit_cnt     (digit_cnt),
        .stored_pwd    (stored_pwd)
    );

    password_comparator u_password_comparator (
        .input_pwd  (input_pwd),
        .stored_pwd (stored_pwd),
        .is_match   (is_match)
    );

    // -------------------------------------------------------------------------
    // 3. 9-State Main FSM controller (with 2-step authenticated pwd change)
    // -------------------------------------------------------------------------
    safe_fsm u_safe_fsm (
        .clk           (clk),
        .sys_rst       (sys_rst),
        .mode_chg_sync (mode_chg_sync),
        .digit_pulse   (digit_pulse),
        .confirm_pulse (confirm_pulse),
        .back_pulse    (back_pulse),
        .digit_cnt     (digit_cnt),
        .is_match      (is_match),
        .fail_cnt      (fail_cnt),
        .open_done     (open_done),
        .lockout_done  (lockout_done),
        .msg_done      (msg_done),
        .state         (state),
        .push_digit    (push_digit),
        .pop_digit     (pop_digit),
        .clear_input   (clear_input),
        .update_stored (update_stored),
        .inc_fail      (inc_fail),
        .clear_fail    (clear_fail),
        .start_open    (start_open),
        .start_lockout (start_lockout),
        .start_msg     (start_msg)
    );

    // -------------------------------------------------------------------------
    // 4. Failure counter, Open/Lockout/Msg timers, blink & heartbeat generator
    // -------------------------------------------------------------------------
    timer_counter #(
        .SEC_DIVIDER       (SEC_DIVIDER),
        .OPEN_SEC          (OPEN_SEC),
        .LOCKOUT_SEC       (LOCKOUT_SEC),
        .MSG_SEC           (MSG_SEC),
        .BLINK_HALF_CYCLES (BLINK_HALF_CYCLES)
    ) u_timer_counter (
        .clk           (clk),
        .sys_rst       (sys_rst),
        .state         (state),
        .inc_fail      (inc_fail),
        .clear_fail    (clear_fail),
        .start_open    (start_open),
        .start_lockout (start_lockout),
        .start_msg     (start_msg),
        .fail_cnt      (fail_cnt),
        .rem_sec       (rem_sec),
        .open_done     (open_done),
        .lockout_done  (lockout_done),
        .msg_done      (msg_done),
        .alert_blink   (alert_blink),
        .heartbeat     (heartbeat)
    );

    // -------------------------------------------------------------------------
    // 5. LED, 8-Array 7-Segment, 16x2 Text LCD, Servo PWM & PIEZO driver
    // -------------------------------------------------------------------------
    display_control #(
        .SCAN_DIV_CYCLES       (SCAN_DIV_CYCLES),
        .SEG_ACTIVE_LOW        (SEG_ACTIVE_LOW),
        .DIGIT_ACTIVE_LOW      (DIGIT_ACTIVE_LOW),
        .DIGIT_ORDER_REV       (DIGIT_ORDER_REV),
        .PWM_PERIOD_CYCLES     (PWM_PERIOD_CYCLES),
        .PWM_CLOSE_CYCLES      (PWM_CLOSE_CYCLES),
        .PWM_OPEN_CYCLES       (PWM_OPEN_CYCLES),
        .LCD_POWER_WAIT_CYCLES (LCD_POWER_WAIT_CYCLES),
        .LCD_LONG_WAIT_CYCLES  (LCD_LONG_WAIT_CYCLES),
        .LCD_STEP_WAIT_CYCLES  (LCD_STEP_WAIT_CYCLES),
        .LCD_E_HALF_CYCLES     (LCD_E_HALF_CYCLES),
        .PIEZO_UNIT_CYCLES     (PIEZO_UNIT_CYCLES),
        .PIEZO_HALF_C4         (P_HALF_C4),
        .PIEZO_HALF_E4         (P_HALF_E4),
        .PIEZO_HALF_F4         (P_HALF_F4),
        .PIEZO_HALF_G4         (P_HALF_G4),
        .PIEZO_HALF_A4         (P_HALF_A4),
        .PIEZO_HALF_C5         (P_HALF_C5)
    ) u_display_control (
        .clk           (clk),
        .sys_rst       (sys_rst),
        .state         (state),
        .mode_chg_sync (mode_chg_sync),
        .debug_sync    (debug_sync),
        .input_pwd     (input_pwd),
        .digit_cnt     (digit_cnt),
        .stored_pwd    (stored_pwd),
        .fail_cnt      (fail_cnt),
        .rem_sec       (rem_sec),
        .alert_blink   (alert_blink),
        .heartbeat     (heartbeat),
        .push_digit    (push_digit),
        .pop_digit     (pop_digit),
        .led           (led),
        .seg_data      (seg_data),
        .seg_sel       (seg_sel),
        .servo_pwm     (servo_pwm),
        .lcd_rs        (lcd_rs),
        .lcd_rw        (lcd_rw),
        .lcd_e         (lcd_e),
        .lcd_data      (lcd_data),
        .piezo         (piezo)
    );

endmodule
