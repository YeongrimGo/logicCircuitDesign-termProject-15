`timescale 1ns / 1ps

// =============================================================================
// Module: display_control
// Description:
//   Drives all output peripherals on HBE-Combo II-DLD:
//     1) 8 Basic LEDs (Active-High):
//          led[0]   = OPEN
//          led[1]   = LOCKOUT warning blink (2 Hz)
//          led[2]   = Password change mode (DIP_SW1 / CHG_NEW / CHG_DONE)
//          led[3]   = Debug mode active (DIP_SW2)
//          led[6:4] = state[2:0]
//          led[7]   = 1 Hz heartbeat
//     2) 8-Array 7-Segment (Active-High data, Active-Low S0..S7 common):
//          IDLE / INPUT / VERIFY / CHG_NEW : entered digits left-to-right (e.g. 12--)
//          OPEN                            : O P E n _ _ <tens><ones>
//          ERROR / ERR_WAIT                : E r r _ _ _ F <fail>
//          LOCKOUT                         : b L O C _ _ <tens><ones>
//          CHG_DONE                        : d o n E _ _ _ _
//     3) 16x2 Text LCD (via text_lcd_ctrl)
//     4) Servo Motor PWM (via servo_pwm)
//     5) Passive PIEZO melodies & sound effects (via piezo_ctrl)
// =============================================================================
module display_control #(
    parameter integer SCAN_DIV_CYCLES       = 1_000,  // 1 ms/digit at 1 MHz (125 Hz)
    parameter [0:0]   SEG_ACTIVE_LOW        = 1'b0,   // Combo II-DLD: Active-High data
    parameter [0:0]   DIGIT_ACTIVE_LOW      = 1'b1,   // Combo II-DLD: Active-Low common
    parameter [0:0]   DIGIT_ORDER_REV       = 1'b1,   // 1: S0=leftmost(D7) .. S7=rightmost(D0) on Combo II-DLD
    parameter integer PWM_PERIOD_CYCLES     = 20_000, // 20 ms (50 Hz) at 1 MHz
    parameter integer PWM_CLOSE_CYCLES      = 700,    // 0.7 ms (0 deg, HiTEC HS-322HD)
    parameter integer PWM_OPEN_CYCLES       = 1_500,  // 1.5 ms (90 deg, HiTEC HS-322HD)
    parameter integer LCD_POWER_WAIT_CYCLES = 20_000, // 20 ms at 1 MHz
    parameter integer LCD_LONG_WAIT_CYCLES  = 5_000,  // 5 ms at 1 MHz
    parameter integer LCD_STEP_WAIT_CYCLES  = 200,    // 200 us at 1 MHz
    parameter integer LCD_E_HALF_CYCLES     = 2,      // 2 us at 1 MHz
    parameter integer PIEZO_UNIT_CYCLES     = 20_000, // 20 ms melody base unit at 1 MHz
    parameter integer PIEZO_HALF_C4         = 954,    // 523.56 Hz at 1 MHz
    parameter integer PIEZO_HALF_E4         = 757,    // 659.63 Hz at 1 MHz
    parameter integer PIEZO_HALF_F4         = 714,    // 699.30 Hz at 1 MHz
    parameter integer PIEZO_HALF_G4         = 636,    // 784.93 Hz at 1 MHz
    parameter integer PIEZO_HALF_A4         = 567,    // 880.28 Hz at 1 MHz
    parameter integer PIEZO_HALF_C5         = 476     // 1048.22 Hz at 1 MHz
) (
    input  wire        clk,
    input  wire        sys_rst,
    input  wire [3:0]  state,
    input  wire        mode_chg_sync,
    input  wire        debug_sync,
    input  wire [15:0] input_pwd,
    input  wire [2:0]  digit_cnt,
    input  wire [15:0] stored_pwd,
    input  wire [1:0]  fail_cnt,
    input  wire [6:0]  rem_sec,
    input  wire        alert_blink,
    input  wire        heartbeat,
    input  wire        push_digit,
    input  wire        pop_digit,
    output reg  [7:0]  led,
    output wire [7:0]  seg_data, // [0]=A, [1]=B, [2]=C, [3]=D, [4]=E, [5]=F, [6]=G, [7]=DP
    output wire [7:0]  seg_sel,  // [0]=S0 .. [7]=S7
    output wire        servo_pwm,
    output wire        lcd_rs,
    output wire        lcd_rw,
    output wire        lcd_e,
    output wire [7:0]  lcd_data,
    output wire        piezo
);

    // FSM state encoding (must match safe_fsm.v)
    localparam [3:0] STATE_IDLE     = 4'd0;
    localparam [3:0] STATE_INPUT    = 4'd1;
    localparam [3:0] STATE_VERIFY   = 4'd2;
    localparam [3:0] STATE_OPEN     = 4'd3;
    localparam [3:0] STATE_ERROR    = 4'd4;
    localparam [3:0] STATE_ERR_WAIT = 4'd5;
    localparam [3:0] STATE_LOCKOUT  = 4'd6;
    localparam [3:0] STATE_CHG_NEW  = 4'd7;
    localparam [3:0] STATE_CHG_DONE = 4'd8;

    // Internal character codes for 7-Segment decoder
    localparam [4:0] CH_0     = 5'd0;
    localparam [4:0] CH_1     = 5'd1;
    localparam [4:0] CH_2     = 5'd2;
    localparam [4:0] CH_3     = 5'd3;
    localparam [4:0] CH_4     = 5'd4;
    localparam [4:0] CH_5     = 5'd5;
    localparam [4:0] CH_6     = 5'd6;
    localparam [4:0] CH_7     = 5'd7;
    localparam [4:0] CH_8     = 5'd8;
    localparam [4:0] CH_9     = 5'd9;
    localparam [4:0] CH_L     = 5'd10;
    localparam [4:0] CH_O     = 5'd11;
    localparam [4:0] CH_C     = 5'd12;
    localparam [4:0] CH_n     = 5'd13;
    localparam [4:0] CH_P     = 5'd14;
    localparam [4:0] CH_E     = 5'd15;
    localparam [4:0] CH_r     = 5'd16;
    localparam [4:0] CH_b     = 5'd17;
    localparam [4:0] CH_F     = 5'd18;
    localparam [4:0] CH_d     = 5'd19;
    localparam [4:0] CH_o     = 5'd20;
    localparam [4:0] CH_DASH  = 5'd21;
    localparam [4:0] CH_BLANK = 5'd22;

    localparam [31:0] SCAN_LIMIT = (SCAN_DIV_CYCLES > 1) ? (SCAN_DIV_CYCLES - 1) : 32'd0;

    reg [31:0] scan_cnt  = 32'd0;
    reg [2:0]  digit_idx = 3'd0;

    reg [6:0]  rem_ones;
    reg [3:0]  tens;
    reg [3:0]  ones;
    reg [4:0]  d7, d6, d5, d4, d3, d2, d1, d0;
    reg [4:0]  cur_char;
    reg [7:0]  seg_raw;

    wire [2:0] phys_idx;
    wire [7:0] digit_onehot;
    wire       open_en;

    // -------------------------------------------------------------------------
    // 1. LED indicator mapping (Active-High on Combo II-DLD)
    // -------------------------------------------------------------------------
    always @(*) begin
        led      = 8'h00;
        led[0]   = (state == STATE_OPEN);
        led[1]   = (state == STATE_LOCKOUT) && alert_blink;
        led[2]   = mode_chg_sync || (state == STATE_CHG_NEW) || (state == STATE_CHG_DONE);
        led[3]   = debug_sync;
        led[6:4] = state[2:0];
        led[7]   = heartbeat;
    end

    // -------------------------------------------------------------------------
    // 2. Division-free BCD conversion for rem_sec (0..99, clamped at 99)
    // -------------------------------------------------------------------------
    always @(*) begin
        rem_ones = 7'd0;
        tens     = 4'd0;
        ones     = 4'd0;
        if (rem_sec >= 7'd100) begin
            tens     = 4'd9;
            rem_ones = 7'd9;
        end else if (rem_sec >= 7'd90) begin
            tens     = 4'd9;
            rem_ones = rem_sec - 7'd90;
        end else if (rem_sec >= 7'd80) begin
            tens     = 4'd8;
            rem_ones = rem_sec - 7'd80;
        end else if (rem_sec >= 7'd70) begin
            tens     = 4'd7;
            rem_ones = rem_sec - 7'd70;
        end else if (rem_sec >= 7'd60) begin
            tens     = 4'd6;
            rem_ones = rem_sec - 7'd60;
        end else if (rem_sec >= 7'd50) begin
            tens     = 4'd5;
            rem_ones = rem_sec - 7'd50;
        end else if (rem_sec >= 7'd40) begin
            tens     = 4'd4;
            rem_ones = rem_sec - 7'd40;
        end else if (rem_sec >= 7'd30) begin
            tens     = 4'd3;
            rem_ones = rem_sec - 7'd30;
        end else if (rem_sec >= 7'd20) begin
            tens     = 4'd2;
            rem_ones = rem_sec - 7'd20;
        end else if (rem_sec >= 7'd10) begin
            tens     = 4'd1;
            rem_ones = rem_sec - 7'd10;
        end else begin
            tens     = 4'd0;
            rem_ones = rem_sec;
        end
        ones = rem_ones[3:0];
    end

    // -------------------------------------------------------------------------
    // 3. 8-Digit display buffer selection (D7=leftmost .. D0=rightmost)
    // -------------------------------------------------------------------------
    always @(*) begin
        d7 = CH_BLANK;
        d6 = CH_BLANK;
        d5 = CH_BLANK;
        d4 = CH_BLANK;
        d3 = CH_BLANK;
        d2 = CH_BLANK;
        d1 = CH_BLANK;
        d0 = CH_BLANK;

        case (state)
            STATE_IDLE,
            STATE_INPUT,
            STATE_VERIFY,
            STATE_CHG_NEW: begin
                // Entered password digits left-to-right on D7..D4 (unentered = '-')
                d7 = (digit_cnt >= 3'd1) ? {1'b0, input_pwd[15:12]} : CH_DASH;
                d6 = (digit_cnt >= 3'd2) ? {1'b0, input_pwd[11:8]}  : CH_DASH;
                d5 = (digit_cnt >= 3'd3) ? {1'b0, input_pwd[7:4]}   : CH_DASH;
                d4 = (digit_cnt >= 3'd4) ? {1'b0, input_pwd[3:0]}   : CH_DASH;
            end

            STATE_OPEN: begin
                // O P E n _ _ <tens><ones>
                d7 = CH_O;
                d6 = CH_P;
                d5 = CH_E;
                d4 = CH_n;
                d1 = {1'b0, tens};
                d0 = {1'b0, ones};
            end

            STATE_ERROR,
            STATE_ERR_WAIT: begin
                // E r r _ _ _ F <fail>
                d7 = CH_E;
                d6 = CH_r;
                d5 = CH_r;
                d1 = CH_F;
                d0 = {3'b000, fail_cnt};
            end

            STATE_LOCKOUT: begin
                // b L O C _ _ <tens><ones>
                d7 = CH_b;
                d6 = CH_L;
                d5 = CH_O;
                d4 = CH_C;
                d1 = {1'b0, tens};
                d0 = {1'b0, ones};
            end

            STATE_CHG_DONE: begin
                // d o n E _ _ _ _
                d7 = CH_d;
                d6 = CH_o;
                d5 = CH_n;
                d4 = CH_E;
            end

            default: begin
                d7 = CH_DASH;
                d6 = CH_DASH;
                d5 = CH_DASH;
                d4 = CH_DASH;
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // 4. 8-Array 7-Segment multiplexing scanner
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (sys_rst) begin
            scan_cnt  <= 32'd0;
            digit_idx <= 3'd0;
        end else if (scan_cnt >= SCAN_LIMIT) begin
            scan_cnt  <= 32'd0;
            digit_idx <= digit_idx + 3'd1;
        end else begin
            scan_cnt  <= scan_cnt + 32'd1;
        end
    end

    always @(*) begin
        cur_char = CH_BLANK;
        case (digit_idx)
            3'd0:    cur_char = d0;
            3'd1:    cur_char = d1;
            3'd2:    cur_char = d2;
            3'd3:    cur_char = d3;
            3'd4:    cur_char = d4;
            3'd5:    cur_char = d5;
            3'd6:    cur_char = d6;
            3'd7:    cur_char = d7;
            default: cur_char = CH_BLANK;
        endcase
    end

    // Active-High 7-Segment encoder: seg_raw = {DP, G, F, E, D, C, B, A}
    always @(*) begin
        seg_raw = 8'b0000_0000;
        case (cur_char)
            CH_0:     seg_raw = 8'b0011_1111; // A,B,C,D,E,F
            CH_1:     seg_raw = 8'b0000_0110; // B,C
            CH_2:     seg_raw = 8'b0101_1011; // A,B,D,E,G
            CH_3:     seg_raw = 8'b0100_1111; // A,B,C,D,G
            CH_4:     seg_raw = 8'b0110_0110; // B,C,F,G
            CH_5:     seg_raw = 8'b0110_1101; // A,C,D,F,G
            CH_6:     seg_raw = 8'b0111_1101; // A,C,D,E,F,G
            CH_7:     seg_raw = 8'b0000_0111; // A,B,C
            CH_8:     seg_raw = 8'b0111_1111; // A,B,C,D,E,F,G
            CH_9:     seg_raw = 8'b0110_1111; // A,B,C,D,F,G
            CH_L:     seg_raw = 8'b0011_1000; // D,E,F
            CH_O:     seg_raw = 8'b0011_1111; // A,B,C,D,E,F
            CH_C:     seg_raw = 8'b0011_1001; // A,D,E,F
            CH_n:     seg_raw = 8'b0101_0100; // C,E,G
            CH_P:     seg_raw = 8'b0111_0011; // A,B,E,F,G
            CH_E:     seg_raw = 8'b0111_1001; // A,D,E,F,G
            CH_r:     seg_raw = 8'b0101_0000; // E,G
            CH_b:     seg_raw = 8'b0111_1100; // C,D,E,F,G
            CH_F:     seg_raw = 8'b0111_0001; // A,E,F,G
            CH_d:     seg_raw = 8'b0101_1110; // B,C,D,E,G
            CH_o:     seg_raw = 8'b0101_1100; // C,D,E,G
            CH_DASH:  seg_raw = 8'b0100_0000; // G
            CH_BLANK: seg_raw = 8'b0000_0000; // All OFF
            default:  seg_raw = 8'b0000_0000;
        endcase
    end

    assign phys_idx     = DIGIT_ORDER_REV ? (3'd7 - digit_idx) : digit_idx;
    assign digit_onehot = (8'b0000_0001 << phys_idx);

    assign seg_data     = SEG_ACTIVE_LOW   ? ~seg_raw      : seg_raw;
    assign seg_sel      = DIGIT_ACTIVE_LOW ? ~digit_onehot : digit_onehot;

    // -------------------------------------------------------------------------
    // 5. Servo Motor PWM sub-module (open_en = 1 strictly in STATE_OPEN)
    // -------------------------------------------------------------------------
    assign open_en = (state == STATE_OPEN);

    servo_pwm #(
        .PWM_PERIOD_CYCLES (PWM_PERIOD_CYCLES),
        .PWM_CLOSE_CYCLES  (PWM_CLOSE_CYCLES),
        .PWM_OPEN_CYCLES   (PWM_OPEN_CYCLES)
    ) u_servo_pwm (
        .clk     (clk),
        .sys_rst (sys_rst),
        .open_en (open_en),
        .pwm_out (servo_pwm)
    );

    // -------------------------------------------------------------------------
    // 6. 16x2 Character Text LCD controller
    // -------------------------------------------------------------------------
    text_lcd_ctrl #(
        .LCD_POWER_WAIT_CYCLES (LCD_POWER_WAIT_CYCLES),
        .LCD_LONG_WAIT_CYCLES  (LCD_LONG_WAIT_CYCLES),
        .LCD_STEP_WAIT_CYCLES  (LCD_STEP_WAIT_CYCLES),
        .LCD_E_HALF_CYCLES     (LCD_E_HALF_CYCLES)
    ) u_text_lcd_ctrl (
        .clk           (clk),
        .sys_rst       (sys_rst),
        .state         (state),
        .mode_chg_sync (mode_chg_sync),
        .debug_sync    (debug_sync),
        .stored_pwd    (stored_pwd),
        .fail_cnt      (fail_cnt),
        .rem_tens      (tens),
        .rem_ones      (ones),
        .lcd_rs        (lcd_rs),
        .lcd_rw        (lcd_rw),
        .lcd_e         (lcd_e),
        .lcd_data      (lcd_data)
    );

    // -------------------------------------------------------------------------
    // 7. Passive PIEZO melody & sound-effect controller
    // -------------------------------------------------------------------------
    piezo_ctrl #(
        .PIEZO_UNIT_CYCLES (PIEZO_UNIT_CYCLES),
        .HALF_C4           (PIEZO_HALF_C4),
        .HALF_E4           (PIEZO_HALF_E4),
        .HALF_F4           (PIEZO_HALF_F4),
        .HALF_G4           (PIEZO_HALF_G4),
        .HALF_A4           (PIEZO_HALF_A4),
        .HALF_C5           (PIEZO_HALF_C5)
    ) u_piezo_ctrl (
        .clk        (clk),
        .sys_rst    (sys_rst),
        .state      (state),
        .push_digit (push_digit),
        .pop_digit  (pop_digit),
        .piezo      (piezo)
    );

endmodule
