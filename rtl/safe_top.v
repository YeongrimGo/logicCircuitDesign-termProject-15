`timescale 1ns / 1ps

module safe_top #(
    parameter integer CLK_FREQ_HZ       = 1_000_000,                   // Board CLOCK SELECT = 1 MHz (recommended)
    parameter integer DEBOUNCE_CYCLES   = CLK_FREQ_HZ / 50,            // 20 ms button debounce
    parameter integer SEC_DIVIDER       = CLK_FREQ_HZ,                 // 1.0 s base tick
    parameter [6:0]   OPEN_SEC          = 7'd5,                        // Auto-lock delay (seconds)
    parameter [6:0]   LOCKOUT_SEC       = 7'd15,                       // 3-fail lockout duration (seconds)
    parameter integer BLINK_HALF_CYCLES = CLK_FREQ_HZ / 4,             // 2 Hz lockout warning blink
    parameter integer SCAN_DIV_CYCLES   = CLK_FREQ_HZ / 1_000,         // 1 ms/digit (125 Hz full 8-digit scan)
    parameter integer PWM_PERIOD_CYCLES = CLK_FREQ_HZ / 50,            // 20 ms (50 Hz) servo frame
    parameter integer PWM_CLOSE_CYCLES  = ((CLK_FREQ_HZ / 100) * 7) / 100,  // 0.7 ms (0 deg, HiTEC HS-322HD)
    parameter integer PWM_OPEN_CYCLES   = ((CLK_FREQ_HZ / 100) * 15) / 100, // 1.5 ms (90 deg, HiTEC HS-322HD)
    parameter [7:0]   INIT_PASSWORD     = 8'h00,                       // Initial 8-bit password (decimal 0000)
    parameter [0:0]   BTN_ACTIVE_LOW    = 1'b0,                        // Combo II-DLD: Active-High buttons
    parameter [0:0]   SW_ACTIVE_LOW     = 1'b0,                        // Combo II-DLD: Active-High DIP switches
    parameter [0:0]   SEG_ACTIVE_LOW    = 1'b0,                        // Combo II-DLD: Active-High segment data
    parameter [0:0]   DIGIT_ACTIVE_LOW  = 1'b1,                        // Combo II-DLD: Active-Low 8-Array S0..S7
    parameter [0:0]   DIGIT_ORDER_REV   = 1'b0                         // S0=rightmost(D0) .. S7=leftmost(D7)
) (
    input  wire       clk,
    input  wire       rst_btn,
    input  wire       confirm_btn,
    input  wire [3:0] sw,
    output wire [7:0] led,
    output wire [7:0] seg_data,
    output wire [7:0] seg_sel,
    output wire       servo_pwm
);

    // Internal interconnects
    wire       sys_rst;
    wire [3:0] sw_sync;
    wire       confirm_pulse;

    wire       load_upper;
    wire       load_lower;
    wire       clear_input;
    wire [7:0] input_pwd;
    wire [7:0] stored_pwd;
    wire       is_match;

    wire [2:0] state;
    wire       inc_fail;
    wire       clear_fail;
    wire       start_open;
    wire       start_lockout;

    wire [1:0] fail_cnt;
    wire [6:0] rem_sec;
    wire       open_done;
    wire       lockout_done;
    wire       alert_blink;
    wire       heartbeat;

    // -------------------------------------------------------------------------
    // 1. Input synchronization, debouncing, and 1-clock pulse generation
    // -------------------------------------------------------------------------
    input_control #(
        .DEBOUNCE_CYCLES(DEBOUNCE_CYCLES),
        .BTN_ACTIVE_LOW (BTN_ACTIVE_LOW),
        .SW_ACTIVE_LOW  (SW_ACTIVE_LOW)
    ) u_input_control (
        .clk          (clk),
        .rst_btn      (rst_btn),
        .confirm_btn  (confirm_btn),
        .sw           (sw),
        .sys_rst      (sys_rst),
        .sw_sync      (sw_sync),
        .confirm_pulse(confirm_pulse)
    );

    // -------------------------------------------------------------------------
    // 2. Password register and combinational comparator
    // -------------------------------------------------------------------------
    password_register #(
        .INIT_PASSWORD(INIT_PASSWORD)
    ) u_password_register (
        .clk        (clk),
        .sys_rst    (sys_rst),
        .load_upper (load_upper),
        .load_lower (load_lower),
        .clear_input(clear_input),
        .sw_in      (sw_sync),
        .input_pwd  (input_pwd),
        .stored_pwd (stored_pwd)
    );

    password_comparator u_password_comparator (
        .input_pwd (input_pwd),
        .stored_pwd(stored_pwd),
        .is_match  (is_match)
    );

    // -------------------------------------------------------------------------
    // 3. 7-State Main FSM controller
    // -------------------------------------------------------------------------
    safe_fsm u_safe_fsm (
        .clk          (clk),
        .sys_rst      (sys_rst),
        .confirm_pulse(confirm_pulse),
        .is_match     (is_match),
        .fail_cnt     (fail_cnt),
        .open_done    (open_done),
        .lockout_done (lockout_done),
        .state        (state),
        .load_upper   (load_upper),
        .load_lower   (load_lower),
        .clear_input  (clear_input),
        .inc_fail     (inc_fail),
        .clear_fail   (clear_fail),
        .start_open   (start_open),
        .start_lockout(start_lockout)
    );

    // -------------------------------------------------------------------------
    // 4. Failure counter, Open/Lockout timers, blink & heartbeat generator
    // -------------------------------------------------------------------------
    timer_counter #(
        .SEC_DIVIDER      (SEC_DIVIDER),
        .OPEN_SEC         (OPEN_SEC),
        .LOCKOUT_SEC      (LOCKOUT_SEC),
        .BLINK_HALF_CYCLES(BLINK_HALF_CYCLES)
    ) u_timer_counter (
        .clk          (clk),
        .sys_rst      (sys_rst),
        .state        (state),
        .inc_fail     (inc_fail),
        .clear_fail   (clear_fail),
        .start_open   (start_open),
        .start_lockout(start_lockout),
        .fail_cnt     (fail_cnt),
        .rem_sec      (rem_sec),
        .open_done    (open_done),
        .lockout_done (lockout_done),
        .alert_blink  (alert_blink),
        .heartbeat    (heartbeat)
    );

    // -------------------------------------------------------------------------
    // 5. LED, 8-Array 7-Segment multiplexing, and Servo PWM output driver
    // -------------------------------------------------------------------------
    display_control #(
        .SCAN_DIV_CYCLES  (SCAN_DIV_CYCLES),
        .SEG_ACTIVE_LOW   (SEG_ACTIVE_LOW),
        .DIGIT_ACTIVE_LOW (DIGIT_ACTIVE_LOW),
        .DIGIT_ORDER_REV  (DIGIT_ORDER_REV),
        .PWM_PERIOD_CYCLES(PWM_PERIOD_CYCLES),
        .PWM_CLOSE_CYCLES (PWM_CLOSE_CYCLES),
        .PWM_OPEN_CYCLES  (PWM_OPEN_CYCLES)
    ) u_display_control (
        .clk        (clk),
        .sys_rst    (sys_rst),
        .state      (state),
        .fail_cnt   (fail_cnt),
        .rem_sec    (rem_sec),
        .alert_blink(alert_blink),
        .heartbeat  (heartbeat),
        .led        (led),
        .seg_data   (seg_data),
        .seg_sel    (seg_sel),
        .servo_pwm  (servo_pwm)
    );

endmodule
