`timescale 1ns / 1ps

// =============================================================================
// Testbench: tb_safe_top
// Description:
//   Phase 4 End-to-End System Integration Testbench for safe_top (53-pin
//   keypad + 16x2 Text LCD + 8-Array 7-Segment + LED + Servo + PIEZO Safe).
//
//   Mandatory Verification Scenarios:
//     S1: Keypad 4-digit entry + backspace + live 7-Seg display -> valid unlock
//         (OPEN LED, Servo 15-tick open PWM, LCD 'SAFE OPEN!', 7-Seg 'OPEn__XX')
//         -> auto-lock to IDLE & Servo 7-tick close PWM.
//     S2: Wrong attempts (1st, 2nd -> ERR_WAIT LCD/7-Seg) + valid unlock resets
//         fail count -> 3 consecutive wrong attempts -> LOCKOUT (LCD 'LOCKED OUT!',
//         7-Seg 'bLOC__XX', warning LED blink).
//     S3: Complete input immunity during LOCKOUT (digits, '*', '#', DIP_SW1) +
//         clean timeout recovery to IDLE (fail_cnt=0, warning LED=0).
//     S4: 2-step authenticated password change (DIP_SW1=1) + Debug Mode (DIP_SW2=1):
//         - Debug LCD shows stored password 'P:0000'
//         - Old pwd (0000) -> CHG_NEW -> backspace + new pwd (1357) + '*' -> CHG_DONE
//           LCD 'PWD CHANGED!' / 'NEW PWD: 1357   ', 7-Seg 'donE____'
//         - Old 0000 rejected; new 1357 unlocks safe with debug LCD 'PWD:1357'.
//     S5: Hardware reset (DIP_SW8) recovery from OPEN (verifying servo returns
//         to 7-tick close width) and from LOCKOUT (verifying stored_pwd restored
//         to 0000, fail_cnt=0, warning LED=0).
// =============================================================================
module tb_safe_top;

    localparam integer CLK_PERIOD  = 20;
    localparam integer DB_CYCLES   = 4;
    localparam integer SEC_DIV     = 200; // >= 2 full LCD frames (136 cyc/frame) per 2s state
    localparam [6:0]   OPEN_S      = 7'd3;
    localparam [6:0]   LOCKOUT_S   = 7'd4;
    localparam [6:0]   MSG_S       = 7'd2;
    localparam integer BLINK_HALF  = 25;
    localparam integer SCAN_DIV    = 2;
    localparam integer PWM_PERIOD  = 40;
    localparam integer PWM_CLOSE   = 7;
    localparam integer PWM_OPEN    = 15;

    // FSM states for white-box cross-check
    localparam [3:0] STATE_IDLE     = 4'd0;
    localparam [3:0] STATE_INPUT    = 4'd1;
    localparam [3:0] STATE_VERIFY   = 4'd2;
    localparam [3:0] STATE_OPEN     = 4'd3;
    localparam [3:0] STATE_ERROR    = 4'd4;
    localparam [3:0] STATE_ERR_WAIT = 4'd5;
    localparam [3:0] STATE_LOCKOUT  = 4'd6;
    localparam [3:0] STATE_CHG_NEW  = 4'd7;
    localparam [3:0] STATE_CHG_DONE = 4'd8;

    // Expected 7-Segment patterns ({DP,G,F,E,D,C,B,A}, Active-High)
    localparam [7:0] SEG_0     = 8'b0011_1111;
    localparam [7:0] SEG_1     = 8'b0000_0110;
    localparam [7:0] SEG_2     = 8'b0101_1011;
    localparam [7:0] SEG_3     = 8'b0100_1111;
    localparam [7:0] SEG_4     = 8'b0110_0110;
    localparam [7:0] SEG_5     = 8'b0110_1101;
    localparam [7:0] SEG_7     = 8'b0000_0111;
    localparam [7:0] SEG_9     = 8'b0110_1111;
    localparam [7:0] SEG_L     = 8'b0011_1000;
    localparam [7:0] SEG_O     = 8'b0011_1111;
    localparam [7:0] SEG_C     = 8'b0011_1001;
    localparam [7:0] SEG_n     = 8'b0101_0100;
    localparam [7:0] SEG_P     = 8'b0111_0011;
    localparam [7:0] SEG_E     = 8'b0111_1001;
    localparam [7:0] SEG_r     = 8'b0101_0000;
    localparam [7:0] SEG_b     = 8'b0111_1100;
    localparam [7:0] SEG_F     = 8'b0111_0001;
    localparam [7:0] SEG_d     = 8'b0101_1110;
    localparam [7:0] SEG_o     = 8'b0101_1100;
    localparam [7:0] SEG_DASH  = 8'b0100_0000;
    localparam [7:0] SEG_BLANK = 8'b0000_0000;

    // Button bit indices (KEY01..KEY12)
    localparam integer BTN_STAR = 9;  // KEY10 = '*' (Confirm)
    localparam integer BTN_ZERO = 10; // KEY11 = '0'
    localparam integer BTN_HASH = 11; // KEY12 = '#' (Backspace)

    reg clk = 1'b0;
    always #(CLK_PERIOD / 2) clk = ~clk;

    reg         rst_sw      = 1'b0;
    reg         mode_chg_sw = 1'b0;
    reg         debug_sw    = 1'b0;
    reg  [11:0] key_btn     = 12'd0;

    wire [7:0]  led;
    wire [7:0]  seg_data;
    wire [7:0]  seg_sel;
    wire        servo_pwm;
    wire        lcd_rs;
    wire        lcd_rw;
    wire        lcd_e;
    wire [7:0]  lcd_data;
    wire        piezo;

    safe_top #(
        .CLK_FREQ_HZ           (1_000_000),
        .DEBOUNCE_CYCLES       (DB_CYCLES),
        .SEC_DIVIDER           (SEC_DIV),
        .OPEN_SEC              (OPEN_S),
        .LOCKOUT_SEC           (LOCKOUT_S),
        .MSG_SEC               (MSG_S),
        .BLINK_HALF_CYCLES     (BLINK_HALF),
        .SCAN_DIV_CYCLES       (SCAN_DIV),
        .PWM_PERIOD_CYCLES     (PWM_PERIOD),
        .PWM_CLOSE_CYCLES      (PWM_CLOSE),
        .PWM_OPEN_CYCLES       (PWM_OPEN),
        .LCD_POWER_WAIT_CYCLES (4),
        .LCD_LONG_WAIT_CYCLES  (2),
        .LCD_STEP_WAIT_CYCLES  (1),
        .LCD_E_HALF_CYCLES     (1),
        .PIEZO_UNIT_CYCLES     (10),
        .PIEZO_TONE_DIV        (50),
        .INIT_PASSWORD         (16'h0000),
        .BTN_ACTIVE_LOW        (1'b0),
        .SW_ACTIVE_LOW         (1'b0),
        .SEG_ACTIVE_LOW        (1'b0),
        .DIGIT_ACTIVE_LOW      (1'b1),
        .DIGIT_ORDER_REV       (1'b1)
    ) dut (
        .clk         (clk),
        .rst_sw      (rst_sw),
        .mode_chg_sw (mode_chg_sw),
        .debug_sw    (debug_sw),
        .key_btn     (key_btn),
        .led         (led),
        .seg_data    (seg_data),
        .seg_sel     (seg_sel),
        .servo_pwm   (servo_pwm),
        .lcd_rs      (lcd_rs),
        .lcd_rw      (lcd_rw),
        .lcd_e       (lcd_e),
        .lcd_data    (lcd_data),
        .piezo       (piezo)
    );

    integer pass_cnt = 0;
    integer fail_tot = 0;

    // -------------------------------------------------------------------------
    // Passive HD44780 LCD bus sniffer
    // -------------------------------------------------------------------------
    reg [127:0] lcd_line1   = 128'd0;
    reg [127:0] lcd_line2   = 128'd0;
    reg         lcd_cur_row = 1'b0;
    integer     lcd_cur_col = 0;
    integer     lcd_frames  = 0;
    reg         lcd_inited  = 1'b0;
    integer     lcd_init_n  = 0;
    reg         rw_violated = 1'b0;

    always @(posedge clk) begin
        if (dut.sys_rst) begin
            lcd_inited  <= 1'b0;
            lcd_init_n  <= 0;
            lcd_cur_row <= 1'b0;
            lcd_cur_col <= 0;
        end
        if (lcd_rw !== 1'b0) begin
            rw_violated <= 1'b1;
        end
    end

    always @(negedge lcd_e) begin
        if (!dut.sys_rst) begin
            if (lcd_rs === 1'b0) begin
                if (!lcd_inited) begin
                    lcd_init_n = lcd_init_n + 1;
                    if (lcd_init_n >= 6) lcd_inited = 1'b1;
                end else if (lcd_data === 8'h80) begin
                    lcd_cur_row = 1'b0;
                    lcd_cur_col = 0;
                end else if (lcd_data === 8'hC0) begin
                    lcd_cur_row = 1'b1;
                    lcd_cur_col = 0;
                end
            end else if (lcd_inited) begin
                if (lcd_cur_row == 1'b0) begin
                    case (lcd_cur_col)
                        0:  lcd_line1[127:120] = lcd_data;
                        1:  lcd_line1[119:112] = lcd_data;
                        2:  lcd_line1[111:104] = lcd_data;
                        3:  lcd_line1[103:96]  = lcd_data;
                        4:  lcd_line1[95:88]   = lcd_data;
                        5:  lcd_line1[87:80]   = lcd_data;
                        6:  lcd_line1[79:72]   = lcd_data;
                        7:  lcd_line1[71:64]   = lcd_data;
                        8:  lcd_line1[63:56]   = lcd_data;
                        9:  lcd_line1[55:48]   = lcd_data;
                        10: lcd_line1[47:40]   = lcd_data;
                        11: lcd_line1[39:32]   = lcd_data;
                        12: lcd_line1[31:24]   = lcd_data;
                        13: lcd_line1[23:16]   = lcd_data;
                        14: lcd_line1[15:8]    = lcd_data;
                        15: lcd_line1[7:0]     = lcd_data;
                        default: ;
                    endcase
                    lcd_cur_col = lcd_cur_col + 1;
                end else begin
                    case (lcd_cur_col)
                        0:  lcd_line2[127:120] = lcd_data;
                        1:  lcd_line2[119:112] = lcd_data;
                        2:  lcd_line2[111:104] = lcd_data;
                        3:  lcd_line2[103:96]  = lcd_data;
                        4:  lcd_line2[95:88]   = lcd_data;
                        5:  lcd_line2[87:80]   = lcd_data;
                        6:  lcd_line2[79:72]   = lcd_data;
                        7:  lcd_line2[71:64]   = lcd_data;
                        8:  lcd_line2[63:56]   = lcd_data;
                        9:  lcd_line2[55:48]   = lcd_data;
                        10: lcd_line2[47:40]   = lcd_data;
                        11: lcd_line2[39:32]   = lcd_data;
                        12: lcd_line2[31:24]   = lcd_data;
                        13: lcd_line2[23:16]   = lcd_data;
                        14: lcd_line2[15:8]    = lcd_data;
                        15: begin
                            lcd_line2[7:0] = lcd_data;
                            lcd_frames = lcd_frames + 1;
                        end
                        default: ;
                    endcase
                    lcd_cur_col = lcd_cur_col + 1;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // Passive PIEZO rising-edge monitor bucketed by active FSM state
    // -------------------------------------------------------------------------
    reg     prev_piezo_m        = 1'b0;
    integer key_piezo_pulses    = 0;
    integer open_piezo_pulses   = 0;
    integer err_piezo_pulses    = 0;
    integer lockout_piezo_pulses= 0;
    integer chgdone_piezo_pulses= 0;

    always @(posedge clk) begin
        prev_piezo_m <= piezo;
        if (!dut.sys_rst && (prev_piezo_m === 1'b0) && (piezo === 1'b1)) begin
            case (dut.state)
                STATE_INPUT, STATE_CHG_NEW: key_piezo_pulses     <= key_piezo_pulses + 1;
                STATE_OPEN:                 open_piezo_pulses    <= open_piezo_pulses + 1;
                STATE_ERR_WAIT:             err_piezo_pulses     <= err_piezo_pulses + 1;
                STATE_LOCKOUT:              lockout_piezo_pulses <= lockout_piezo_pulses + 1;
                STATE_CHG_DONE:             chgdone_piezo_pulses <= chgdone_piezo_pulses + 1;
                default: ;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Reusable Tasks
    // -------------------------------------------------------------------------
    reg [7:0] cap_seg [0:7];
    reg       sel_bad;
    integer   measured_pwm;

    task check_cond;
        input          cond;
        input [1023:0] msg;
        begin
            if (cond) begin
                pass_cnt = pass_cnt + 1;
                $display("[PASS] %0s", msg);
            end else begin
                fail_tot = fail_tot + 1;
                $display("[FAIL] %0s (time=%0t, state=%0d, fail=%0d, rem=%0d, input=%04h, stored=%04h)",
                         msg, $time, dut.state, dut.fail_cnt, dut.rem_sec, dut.input_pwd, dut.stored_pwd);
            end
        end
    endtask

    task apply_hw_reset;
        begin
            @(negedge clk);
            rst_sw      = 1'b1;
            mode_chg_sw = 1'b0;
            debug_sw    = 1'b0;
            key_btn     = 12'd0;
            repeat (5) @(posedge clk);
            @(negedge clk);
            rst_sw = 1'b0;
            repeat (5) @(posedge clk);
            #1;
        end
    endtask

    task press_key_idx;
        input integer idx;
        begin
            @(negedge clk);
            key_btn[idx] = 1'b1;
            repeat (DB_CYCLES + 4) @(posedge clk);
            @(negedge clk);
            key_btn[idx] = 1'b0;
            repeat (DB_CYCLES + 4) @(posedge clk);
            #1;
        end
    endtask

    task press_digit;
        input [3:0] d;
        begin
            if (d == 4'd0) begin
                press_key_idx(BTN_ZERO);
            end else begin
                press_key_idx(d - 1);
            end
        end
    endtask

    task press_star;
        begin
            press_key_idx(BTN_STAR);
        end
    endtask

    task press_hash;
        begin
            press_key_idx(BTN_HASH);
        end
    endtask

    task enter_4digits_star;
        input [3:0] d3;
        input [3:0] d2;
        input [3:0] d1;
        input [3:0] d0;
        begin
            press_digit(d3);
            press_digit(d2);
            press_digit(d1);
            press_digit(d0);
            press_star;
        end
    endtask

    task capture_all_digits;
        integer d;
        reg [7:0] expected_sel;
        begin
            sel_bad = 1'b0;
            #1;
            // With DIGIT_ORDER_REV=1, digit_idx=0 (D0, rightmost) maps to phys_idx=7 (S7: 8'b0111_1111)
            while (seg_sel !== 8'b0111_1111) begin
                @(posedge clk);
                #1;
            end
            for (d = 0; d < 8; d = d + 1) begin
                expected_sel = ~(8'b0000_0001 << (7 - d));
                if (seg_sel !== expected_sel) sel_bad = 1'b1;
                cap_seg[d] = seg_data;
                repeat (SCAN_DIV) @(posedge clk);
                #1;
            end
        end
    endtask

    task wait_two_lcd_frames;
        integer target_f;
        begin
            target_f = lcd_frames + 2;
            while (lcd_frames < target_f) @(posedge clk);
            #1;
        end
    endtask

    task measure_servo_high;
        integer c;
        begin
            measured_pwm = 0;
            while (servo_pwm === 1'b1) begin @(posedge clk); #1; end
            while (servo_pwm === 1'b0) begin @(posedge clk); #1; end
            for (c = 0; c < PWM_PERIOD; c = c + 1) begin
                if (servo_pwm === 1'b1) measured_pwm = measured_pwm + 1;
                @(posedge clk);
                #1;
            end
        end
    endtask

    task wait_until_idle;
        integer guard;
        begin
            guard = 0;
            while ((dut.state !== STATE_IDLE) && (guard < 5000)) begin
                @(posedge clk);
                #1;
                guard = guard + 1;
            end
        end
    endtask

    integer cyc;
    integer prev_key_pulses;
    integer err_pulses_1st;
    reg     saw_blink_hi;
    reg     saw_blink_lo;
    reg     lockout_disturbed;

    initial begin
        $display("=== Phase 4 System Integration Testbench (tb_safe_top) Start ===");

        // ---------------------------------------------------------------------
        // S1: Keypad entry, backspace, 7-Seg display, valid unlock & auto-lock
        // ---------------------------------------------------------------------
        apply_hw_reset;
        wait_two_lcd_frames;
        check_cond((dut.state === STATE_IDLE) && (rw_violated === 1'b0) &&
                   (lcd_line1 === "ENTER PASSWORD  ") && (lcd_line2 === "FAIL:0/3  *:OK  "),
                   "S1.1: Initial IDLE LCD text exact and lcd_rw stays 0");

        capture_all_digits;
        check_cond((sel_bad === 1'b0) &&
                   (cap_seg[7] === SEG_DASH) && (cap_seg[6] === SEG_DASH) &&
                   (cap_seg[5] === SEG_DASH) && (cap_seg[4] === SEG_DASH) &&
                   (cap_seg[3] === SEG_BLANK) && (cap_seg[0] === SEG_BLANK),
                   "S1.2: Initial IDLE 8-Array 7-Seg displays ----____ (S0=leftmost..S7=rightmost)");

        // Press '0', '9', verify '09--', backspace '#', verify '0---', finish '0','0','0'
        press_digit(4'd0);
        press_digit(4'd9);
        capture_all_digits;
        check_cond((dut.state === STATE_INPUT) && (dut.input_pwd === 16'h0900) &&
                   (cap_seg[7] === SEG_0) && (cap_seg[6] === SEG_9) &&
                   (cap_seg[5] === SEG_DASH) && (cap_seg[4] === SEG_DASH) &&
                   (key_piezo_pulses >= 2),
                   "S1.3: Pressing '0','9' displays 09--____ on 7-Seg and plays key ticks");

        // Wait for previous digit tick to settle before verifying backspace tick non-vacuously
        repeat (15) @(posedge clk); #1;
        prev_key_pulses = key_piezo_pulses;
        press_hash;
        capture_all_digits;
        check_cond((dut.digit_cnt === 3'd1) &&
                   (cap_seg[7] === SEG_0) && (cap_seg[6] === SEG_DASH) &&
                   (key_piezo_pulses == (prev_key_pulses + 1)),
                   "S1.4: Backspace '#' removes '9' -> displays 0---____ and plays backspace tick");

        press_digit(4'd0);
        press_digit(4'd0);
        press_digit(4'd0);
        capture_all_digits;
        check_cond((cap_seg[7] === SEG_0) && (cap_seg[6] === SEG_0) &&
                   (cap_seg[5] === SEG_0) && (cap_seg[4] === SEG_0),
                   "S1.5: Completing 0000 displays 0000____ on 7-Seg");

        // Confirm '*' -> OPEN
        press_star;
        check_cond((dut.state === STATE_OPEN) && (led[0] === 1'b1) && (led[1] === 1'b0),
                   "S1.6: Confirm '*' with 0000 unlocks safe (STATE_OPEN, led[0]=1)");

        capture_all_digits;
        check_cond((cap_seg[7] === SEG_O) && (cap_seg[6] === SEG_P) &&
                   (cap_seg[5] === SEG_E) && (cap_seg[4] === SEG_n) &&
                   (cap_seg[3] === SEG_BLANK) && (cap_seg[2] === SEG_BLANK) &&
                   (cap_seg[1] === SEG_0) && (cap_seg[0] === SEG_3),
                   "S1.7: OPEN 7-Seg displays OPEn__03");

        measure_servo_high;
        check_cond(measured_pwm == PWM_OPEN,
                   "S1.8: Servo PWM outputs exact open width (15 ticks) in OPEN");

        wait_two_lcd_frames;
        check_cond(lcd_line1 === "SAFE OPEN!      ",
                   "S1.9: Text LCD displays 'SAFE OPEN!      ' while unlocked");

        wait_until_idle;
        check_cond((dut.state === STATE_IDLE) && (led[0] === 1'b0) &&
                   (open_piezo_pulses >= 10) && (piezo === 1'b0),
                   "S1.10: Auto-lock returns to IDLE after OPEN_SEC; Melody 1 played and silenced");

        measure_servo_high;
        check_cond(measured_pwm == PWM_CLOSE,
                   "S1.11: Servo PWM returns to exact close width (7 ticks) after auto-lock");

        // ---------------------------------------------------------------------
        // S2: Wrong attempts (1st, 2nd), mid-reset by valid unlock, then 3 fails -> LOCKOUT
        // ---------------------------------------------------------------------
        enter_4digits_star(4'd1, 4'd1, 4'd1, 4'd1);
        check_cond((dut.state === STATE_ERR_WAIT) && (dut.fail_cnt === 2'd1),
                   "S2.1: 1st wrong pwd enters ERR_WAIT with fail_cnt=1");

        capture_all_digits;
        check_cond((cap_seg[7] === SEG_E) && (cap_seg[6] === SEG_r) &&
                   (cap_seg[5] === SEG_r) && (cap_seg[1] === SEG_F) && (cap_seg[0] === SEG_1),
                   "S2.2: ERR_WAIT 7-Seg displays Err___F1");

        wait_two_lcd_frames;
        check_cond((lcd_line1 === "WRONG PASSWORD! ") && (lcd_line2 === "FAIL COUNT: 1/3 "),
                   "S2.3: ERR_WAIT LCD displays 'WRONG PASSWORD! ' / 'FAIL COUNT: 1/3 '");
        wait_until_idle;
        err_pulses_1st = err_piezo_pulses;
        check_cond((err_pulses_1st == 4) && (piezo === 1'b0),
                   "S2.3p: 1st wrong pwd played exact 1-pass 4-beep PIEZO warning (4 pulses)");

        // 2nd wrong attempt
        enter_4digits_star(4'd2, 4'd2, 4'd2, 4'd2);
        check_cond((dut.state === STATE_ERR_WAIT) && (dut.fail_cnt === 2'd2),
                   "S2.4: 2nd wrong pwd increments fail_cnt=2");
        wait_until_idle;

        // Valid unlock resets fail_cnt back to 0
        enter_4digits_star(4'd0, 4'd0, 4'd0, 4'd0);
        check_cond((dut.state === STATE_OPEN) && (dut.fail_cnt === 2'd0),
                   "S2.5: Valid unlock after 2 fails resets fail_cnt=0");
        wait_until_idle;

        // 3 consecutive wrong attempts -> LOCKOUT
        enter_4digits_star(4'd9, 4'd9, 4'd9, 4'd9); wait_until_idle;
        enter_4digits_star(4'd8, 4'd8, 4'd8, 4'd8); wait_until_idle;
        enter_4digits_star(4'd7, 4'd7, 4'd7, 4'd7);
        check_cond((dut.state === STATE_LOCKOUT) && (dut.fail_cnt === 2'd3) && (led[0] === 1'b0),
                   "S2.6: 3rd consecutive wrong pwd enters LOCKOUT with fail_cnt=3");

        capture_all_digits;
        check_cond((cap_seg[7] === SEG_b) && (cap_seg[6] === SEG_L) &&
                   (cap_seg[5] === SEG_O) && (cap_seg[4] === SEG_C) &&
                   (cap_seg[3] === SEG_BLANK) && (cap_seg[2] === SEG_BLANK) &&
                   (cap_seg[1] === SEG_0) && (cap_seg[0] === SEG_4),
                   "S2.7: LOCKOUT 7-Seg displays bLOC__04");

        wait_two_lcd_frames;
        check_cond(lcd_line1 === "LOCKED OUT!     ",
                   "S2.8: LOCKOUT LCD displays 'LOCKED OUT!     '");

        // ---------------------------------------------------------------------
        // S3: Lockout input immunity & warning LED blink & timeout recovery
        // ---------------------------------------------------------------------
        saw_blink_hi      = 1'b0;
        saw_blink_lo      = 1'b0;
        lockout_disturbed = 1'b0;

        // Inject key presses & DIP_SW1 toggle while waiting for lockout timeout
        @(negedge clk);
        mode_chg_sw = 1'b1;
        key_btn[BTN_ZERO] = 1'b1;
        for (cyc = 0; cyc < 10; cyc = cyc + 1) begin
            if (led[1] === 1'b1) saw_blink_hi = 1'b1;
            if (led[1] === 1'b0) saw_blink_lo = 1'b1;
            if ((dut.state !== STATE_LOCKOUT) || (dut.digit_cnt !== 3'd0)) lockout_disturbed = 1'b1;
            @(posedge clk); #1;
        end
        @(negedge clk);
        key_btn[BTN_ZERO] = 1'b0;
        key_btn[BTN_STAR] = 1'b1;
        for (cyc = 0; cyc < 10; cyc = cyc + 1) begin
            if (led[1] === 1'b1) saw_blink_hi = 1'b1;
            if (led[1] === 1'b0) saw_blink_lo = 1'b1;
            if ((dut.state !== STATE_LOCKOUT) || (dut.digit_cnt !== 3'd0)) lockout_disturbed = 1'b1;
            @(posedge clk); #1;
        end
        @(negedge clk);
        key_btn[BTN_STAR] = 1'b0;
        key_btn[BTN_HASH] = 1'b1;
        for (cyc = 0; cyc < 10; cyc = cyc + 1) begin
            if (led[1] === 1'b1) saw_blink_hi = 1'b1;
            if (led[1] === 1'b0) saw_blink_lo = 1'b1;
            if ((dut.state !== STATE_LOCKOUT) || (dut.digit_cnt !== 3'd0)) lockout_disturbed = 1'b1;
            @(posedge clk); #1;
        end
        @(negedge clk);
        key_btn[BTN_HASH] = 1'b0;
        mode_chg_sw = 1'b0;

        // Monitor remaining lockout until IDLE
        cyc = 0;
        while ((dut.state === STATE_LOCKOUT) && (cyc < 2000)) begin
            if (led[1] === 1'b1) saw_blink_hi = 1'b1;
            if (led[1] === 1'b0) saw_blink_lo = 1'b1;
            @(posedge clk); #1;
            cyc = cyc + 1;
        end
        check_cond(lockout_disturbed === 1'b0,
                   "S3.1: All keypad presses and DIP_SW1 toggles ignored during LOCKOUT");
        check_cond((saw_blink_hi === 1'b1) && (saw_blink_lo === 1'b1),
                   "S3.2: Warning LED (led[1]) blinked high and low during LOCKOUT");
        check_cond((dut.state === STATE_IDLE) && (dut.fail_cnt === 2'd0) &&
                   (dut.digit_cnt === 3'd0) && (led[1] === 1'b0) &&
                   (lockout_piezo_pulses == (2 * err_pulses_1st)) && (piezo === 1'b0),
                   "S3.3: LOCKOUT expires cleanly; PIEZO played exact 2x warning (8 pulses) with no key retrigger");

        // ---------------------------------------------------------------------
        // S4: 2-Step Password Change (DIP_SW1=1) & Debug Mode (DIP_SW2=1)
        // ---------------------------------------------------------------------
        @(negedge clk);
        debug_sw = 1'b1;
        repeat (4) @(posedge clk);
        wait_two_lcd_frames;
        check_cond((led[3] === 1'b1) && (lcd_line1 === "ENTER PASSWORD  ") &&
                   (lcd_line2 === "FAIL:0/3 P:0000 "),
                   "S4.1: Debug mode (DIP_SW2=1) displays stored pwd 'FAIL:0/3 P:0000 ' on LCD");

        @(negedge clk);
        mode_chg_sw = 1'b1;
        repeat (4) @(posedge clk);
        wait_two_lcd_frames;
        check_cond((led[2] === 1'b1) && (lcd_line1 === "CHG:OLD PASSWORD") &&
                   (lcd_line2 === "FAIL:0/3 P:0000 "),
                   "S4.2: Change mode (DIP_SW1=1) shows 'CHG:OLD PASSWORD' on LCD");

        // Step 1: Enter old password 0000 + '*' -> CHG_NEW
        enter_4digits_star(4'd0, 4'd0, 4'd0, 4'd0);
        check_cond(dut.state === STATE_CHG_NEW,
                   "S4.3: Valid old password enters STATE_CHG_NEW");
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "CHG:NEW PASSWORD") && (lcd_line2 === "NEW      P:0000 "),
                   "S4.4: CHG_NEW LCD displays 'CHG:NEW PASSWORD' / 'NEW      P:0000 '");

        // Step 2: Enter 1, 3, 9, '#', 5, 7 -> verify 7-Seg 1357____ -> '*' -> CHG_DONE
        press_digit(4'd1);
        press_digit(4'd3);
        press_digit(4'd9);
        press_hash;
        press_digit(4'd5);
        press_digit(4'd7);
        capture_all_digits;
        check_cond((cap_seg[7] === SEG_1) && (cap_seg[6] === SEG_3) &&
                   (cap_seg[5] === SEG_5) && (cap_seg[4] === SEG_7),
                   "S4.5: New password digits 1357 displayed on 8-Array 7-Seg");

        press_star;
        check_cond((dut.state === STATE_CHG_DONE) && (dut.stored_pwd === 16'h1357),
                   "S4.6: Confirm '*' saves new password 1357 and enters STATE_CHG_DONE");

        capture_all_digits;
        check_cond((cap_seg[7] === SEG_d) && (cap_seg[6] === SEG_o) &&
                   (cap_seg[5] === SEG_n) && (cap_seg[4] === SEG_E),
                   "S4.7: CHG_DONE 7-Seg displays donE____");

        wait_two_lcd_frames;
        check_cond((lcd_line1 === "PWD CHANGED!    ") && (lcd_line2 === "NEW PWD: 1357   "),
                   "S4.8: CHG_DONE LCD displays 'PWD CHANGED!    ' / 'NEW PWD: 1357   '");

        wait_until_idle;
        check_cond((chgdone_piezo_pulses >= 10) && (piezo === 1'b0),
                   "S4.8p: CHG_DONE played Melody 2 and returned cleanly to silence");
        @(negedge clk);
        mode_chg_sw = 1'b0;
        repeat (4) @(posedge clk);

        // Old password 0000 must now fail
        enter_4digits_star(4'd0, 4'd0, 4'd0, 4'd0);
        check_cond((dut.state === STATE_ERR_WAIT) && (dut.fail_cnt === 2'd1),
                   "S4.9: Old password 0000 is rejected after password change");
        wait_until_idle;

        // New password 1357 must unlock and show PWD:1357 on debug LCD
        enter_4digits_star(4'd1, 4'd3, 4'd5, 4'd7);
        check_cond((dut.state === STATE_OPEN) && (dut.fail_cnt === 2'd0) && (led[0] === 1'b1),
                   "S4.10: New password 1357 unlocks safe and clears fail_cnt");
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "SAFE OPEN!      ") && (lcd_line2[71:0] === "PWD:1357 "),
                   "S4.11: Debug LCD in OPEN displays 'SAFE OPEN!      ' and 'PWD:1357 '");

        // ---------------------------------------------------------------------
        // S5: Hardware Reset (DIP_SW8) recovery from OPEN & LOCKOUT
        // ---------------------------------------------------------------------
        // S5.1: Reset while in OPEN (with stored_pwd=1357) -> IDLE, servo closes, pwd=0000
        apply_hw_reset;
        check_cond((dut.state === STATE_IDLE) && (led[0] === 1'b0) && (dut.stored_pwd === 16'h0000),
                   "S5.1: Hardware reset from OPEN returns to IDLE and restores INIT_PASSWORD=0000");

        measure_servo_high;
        check_cond(measured_pwm == PWM_CLOSE,
                   "S5.2: Servo PWM returns to exact close width (7 ticks) after OPEN reset");

        // S5.3: Trigger LOCKOUT then hardware reset mid-lockout
        enter_4digits_star(4'd1, 4'd2, 4'd3, 4'd4); wait_until_idle;
        enter_4digits_star(4'd5, 4'd6, 4'd7, 4'd8); wait_until_idle;
        enter_4digits_star(4'd9, 4'd8, 4'd7, 4'd6);
        check_cond((dut.state === STATE_LOCKOUT) && (led[1] === 1'b1),
                   "S5.3: Active LOCKOUT reached with led[1]=1 before hardware reset");

        // Advance into active LOCKOUT PIEZO beep before asserting hardware reset
        repeat (12) @(posedge clk); #1;
        apply_hw_reset;
        check_cond((dut.state === STATE_IDLE) && (dut.fail_cnt === 2'd0) &&
                   (dut.rem_sec === 7'd0) && (led[1] === 1'b0) && (dut.digit_cnt === 3'd0) &&
                   (piezo === 1'b0),
                   "S5.4: Hardware reset from LOCKOUT cleanly clears state, fail_cnt, rem_sec, led[1], piezo");

        $display("=== Phase 4 System Summary: PASS=%0d, FAIL=%0d ===", pass_cnt, fail_tot);
        if (fail_tot == 0) begin
            $display("OVERALL RESULT: PASS");
        end else begin
            $display("OVERALL RESULT: FAIL");
        end
        $finish;
    end

endmodule
