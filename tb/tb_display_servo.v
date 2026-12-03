`timescale 1ns / 1ps

// =============================================================================
// Testbench: tb_display_servo
// Description:
//   Phase 3 unit testbench for display_control, servo_pwm, and text_lcd_ctrl:
//     T1: HD44780 Text LCD init sequence (0x38 x3, 0x0C, 0x06, 0x01) & lcd_rw=0
//     T2: 8-Array 7-Segment & LED patterns for all FSM states:
//         - IDLE/INPUT/CHG_NEW entered digits (0..4 digits: ----, 1---, 12--, 1234)
//         - OPEN (O P E n _ _ 0 5) & BCD 99 clamp (105 -> 9 9)
//         - ERR_WAIT (E r r _ _ _ F 2)
//         - LOCKOUT (b L O C _ _ 1 5) & warning LED blink
//         - CHG_DONE (d o n E _ _ _ _)
//         - Active-Low one-hot seg_sel verification
//     T3: 16x2 Text LCD full-frame ASCII verification across all states in
//         both normal (debug_sync=0) and debug (debug_sync=1) modes
//     T4: Servo PWM close (7 ticks), open (15 ticks), and mid-frame glitch-free
//         transition verification
//     T5: Integrated PIEZO sound-effect checks (key tick, Melody 1, warning 1x vs 2x)
// =============================================================================
module tb_display_servo;

    localparam integer CLK_PERIOD  = 20;
    localparam integer SCAN_DIV    = 2;
    localparam integer PWM_PERIOD  = 40;
    localparam integer PWM_CLOSE   = 7;
    localparam integer PWM_OPEN    = 15;

    // FSM states
    localparam [3:0] STATE_IDLE     = 4'd0;
    localparam [3:0] STATE_INPUT    = 4'd1;
    localparam [3:0] STATE_VERIFY   = 4'd2;
    localparam [3:0] STATE_OPEN     = 4'd3;
    localparam [3:0] STATE_ERROR    = 4'd4;
    localparam [3:0] STATE_ERR_WAIT = 4'd5;
    localparam [3:0] STATE_LOCKOUT  = 4'd6;
    localparam [3:0] STATE_CHG_NEW  = 4'd7;
    localparam [3:0] STATE_CHG_DONE = 4'd8;

    // Expected Active-High 7-Segment bit patterns ({DP,G,F,E,D,C,B,A})
    localparam [7:0] SEG_0     = 8'b0011_1111;
    localparam [7:0] SEG_1     = 8'b0000_0110;
    localparam [7:0] SEG_2     = 8'b0101_1011;
    localparam [7:0] SEG_3     = 8'b0100_1111;
    localparam [7:0] SEG_4     = 8'b0110_0110;
    localparam [7:0] SEG_5     = 8'b0110_1101;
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

    reg clk = 1'b0;
    always #(CLK_PERIOD / 2) clk = ~clk;

    reg        sys_rst       = 1'b0;
    reg [3:0]  state         = STATE_IDLE;
    reg        mode_chg_sync = 1'b0;
    reg        debug_sync    = 1'b0;
    reg [15:0] input_pwd     = 16'h0000;
    reg [2:0]  digit_cnt     = 3'd0;
    reg [15:0] stored_pwd    = 16'h2580;
    reg [1:0]  fail_cnt      = 2'd0;
    reg [6:0]  rem_sec       = 7'd0;
    reg        alert_blink   = 1'b0;
    reg        heartbeat     = 1'b0;
    reg        push_digit    = 1'b0;
    reg        pop_digit     = 1'b0;

    wire [7:0] led;
    wire [7:0] seg_data;
    wire [7:0] seg_sel;
    wire       servo_pwm;
    wire       lcd_rs;
    wire       lcd_rw;
    wire       lcd_e;
    wire [7:0] lcd_data;
    wire       piezo;

    display_control #(
        .SCAN_DIV_CYCLES       (SCAN_DIV),
        .SEG_ACTIVE_LOW        (1'b0),
        .DIGIT_ACTIVE_LOW      (1'b1),
        .DIGIT_ORDER_REV       (1'b1),
        .PWM_PERIOD_CYCLES     (PWM_PERIOD),
        .PWM_CLOSE_CYCLES      (PWM_CLOSE),
        .PWM_OPEN_CYCLES       (PWM_OPEN),
        .LCD_POWER_WAIT_CYCLES (4),
        .LCD_LONG_WAIT_CYCLES  (2),
        .LCD_STEP_WAIT_CYCLES  (1),
        .LCD_E_HALF_CYCLES     (1),
        .PIEZO_UNIT_CYCLES     (10),
        .PIEZO_HALF_C4         (18),
        .PIEZO_HALF_E4         (14),
        .PIEZO_HALF_F4         (13),
        .PIEZO_HALF_G4         (11),
        .PIEZO_HALF_A4         (10),
        .PIEZO_HALF_C5         (8)
    ) dut (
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

    integer pass_cnt = 0;
    integer fail_tot = 0;

    // -------------------------------------------------------------------------
    // Passive HD44780 LCD bus sniffer (latches data on falling edge of lcd_e)
    // -------------------------------------------------------------------------
    reg [7:0]   init_cmds [0:5];
    integer     init_cnt        = 0;
    reg         rw_violated     = 1'b0;
    reg         bad_refresh_cmd = 1'b0;
    reg         e_bus_unstable  = 1'b0;
    reg         snap_rs         = 1'b0;
    reg [7:0]   snap_data       = 8'h00;
    reg [127:0] lcd_line1       = 128'd0;
    reg [127:0] lcd_line2       = 128'd0;
    reg         lcd_cur_row     = 1'b0; // 0=line1, 1=line2
    integer     lcd_cur_col     = 0;
    integer     lcd_frames      = 0;

    always @(posedge clk) begin
        if (lcd_rw !== 1'b0) begin
            rw_violated <= 1'b1;
        end
    end

    always @(posedge lcd_e) begin
        if (!sys_rst) begin
            snap_rs   <= lcd_rs;
            snap_data <= lcd_data;
        end
    end

    always @(negedge lcd_e) begin
        if (!sys_rst) begin
            if ((lcd_rs !== snap_rs) || (lcd_data !== snap_data)) begin
                e_bus_unstable = 1'b1;
            end

            if (lcd_rs === 1'b0) begin
                if (init_cnt < 6) begin
                    init_cmds[init_cnt] = lcd_data;
                    init_cnt = init_cnt + 1;
                end else if (lcd_data === 8'h80) begin
                    lcd_cur_row = 1'b0;
                    lcd_cur_col = 0;
                end else if (lcd_data === 8'hC0) begin
                    lcd_cur_row = 1'b1;
                    lcd_cur_col = 0;
                end else begin
                    // Refresh loop must only issue 0x80 / 0xC0 (never 0x01 clear)
                    bad_refresh_cmd = 1'b1;
                end
            end else begin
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
    // Helpers
    // -------------------------------------------------------------------------
    reg [7:0] cap_seg [0:7];
    reg       sel_bad;

    task check_cond;
        input          cond;
        input [1023:0] msg;
        begin
            if (cond) begin
                pass_cnt = pass_cnt + 1;
                $display("[PASS] %0s", msg);
            end else begin
                fail_tot = fail_tot + 1;
                $display("[FAIL] %0s (time=%0t)", msg, $time);
            end
        end
    endtask

    task capture_all_digits;
        integer d;
        reg [7:0] expected_sel;
        begin
            sel_bad = 1'b0;
            // Allow combinational outputs driven at negedge clk to settle before sampling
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
        integer target_frame;
        begin
            // Wait 2 complete frames so any mid-frame input change is freshly snapshotted
            target_frame = lcd_frames + 2;
            while (lcd_frames < target_frame) @(posedge clk);
            #1;
        end
    endtask

    integer high_cnt;
    integer cyc;
    reg     prev_pwm;
    integer rising_edges;
    reg     glitch_seen;
    reg     prev_piezo_s;
    integer p_risings;
    integer err_p_risings;
    integer lock_p_risings;

    task count_piezo_risings;
        input integer n_clks;
        integer k;
        begin
            p_risings    = 0;
            prev_piezo_s = piezo;
            for (k = 0; k < n_clks; k = k + 1) begin
                if ((prev_piezo_s === 1'b0) && (piezo === 1'b1)) begin
                    p_risings = p_risings + 1;
                end
                prev_piezo_s = piezo;
                @(posedge clk);
                #1;
            end
        end
    endtask

    initial begin
        $display("=== Phase 3 Unit Testbench (tb_display_servo) Start ===");

        // Reset
        @(negedge clk);
        sys_rst = 1'b1;
        repeat (3) @(posedge clk);
        @(negedge clk);
        sys_rst = 1'b0;

        // ---------------------------------------------------------------------
        // T1: Wait for HD44780 init + first refresh frame
        // ---------------------------------------------------------------------
        wait_two_lcd_frames;
        check_cond((init_cnt == 6) &&
                   (init_cmds[0] === 8'h38) && (init_cmds[1] === 8'h38) &&
                   (init_cmds[2] === 8'h38) && (init_cmds[3] === 8'h0C) &&
                   (init_cmds[4] === 8'h06) && (init_cmds[5] === 8'h01),
                   "T1a: HD44780 init sequence exact (38, 38, 38, 0C, 06, 01)");
        check_cond(rw_violated === 1'b0, "T1b: lcd_rw stays strictly 0 (Write-Only)");
        check_cond((lcd_line1 === "ENTER PASSWORD  ") && (lcd_line2 === "FAIL:0/3  *:OK  "),
                   "T1c: Initial IDLE LCD text exact");

        // ---------------------------------------------------------------------
        // T2: 8-Array 7-Segment & LED mapping across all FSM states
        // ---------------------------------------------------------------------
        // T2a: IDLE 0 digits -> ----____
        @(negedge clk);
        state = STATE_IDLE; digit_cnt = 3'd0; input_pwd = 16'h0000;
        mode_chg_sync = 1'b0; debug_sync = 1'b0; fail_cnt = 2'd0; heartbeat = 1'b1;
        capture_all_digits;
        check_cond((sel_bad === 1'b0) &&
                   (cap_seg[7] === SEG_DASH) && (cap_seg[6] === SEG_DASH) &&
                   (cap_seg[5] === SEG_DASH) && (cap_seg[4] === SEG_DASH) &&
                   (cap_seg[3] === SEG_BLANK) && (cap_seg[2] === SEG_BLANK) &&
                   (cap_seg[1] === SEG_BLANK) && (cap_seg[0] === SEG_BLANK),
                   "T2a: IDLE (0 digits) 7-Seg displays ----____ with Active-Low seg_sel");
        check_cond(led === 8'b1_000_0_0_0_0,
                   "T2a_led: IDLE LEDs reflect heartbeat=1, state=0");

        // T2b: INPUT 2 digits (1, 2) -> 12--____
        @(negedge clk);
        state = STATE_INPUT; digit_cnt = 3'd2; input_pwd = 16'h1200;
        capture_all_digits;
        check_cond((cap_seg[7] === SEG_1) && (cap_seg[6] === SEG_2) &&
                   (cap_seg[5] === SEG_DASH) && (cap_seg[4] === SEG_DASH) &&
                   (cap_seg[3] === SEG_BLANK) && (cap_seg[0] === SEG_BLANK),
                   "T2b: INPUT (2 digits: 12) 7-Seg displays 12--____");

        // T2c: CHG_NEW 4 digits (1, 2, 3, 4) -> 1234____
        @(negedge clk);
        state = STATE_CHG_NEW; digit_cnt = 3'd4; input_pwd = 16'h1234;
        mode_chg_sync = 1'b1; debug_sync = 1'b1; heartbeat = 1'b0;
        capture_all_digits;
        check_cond((cap_seg[7] === SEG_1) && (cap_seg[6] === SEG_2) &&
                   (cap_seg[5] === SEG_3) && (cap_seg[4] === SEG_4) &&
                   (cap_seg[3] === SEG_BLANK) && (cap_seg[0] === SEG_BLANK),
                   "T2c: CHG_NEW (4 digits: 1234) 7-Seg displays 1234____");
        check_cond(led === 8'b0_111_1_1_0_0,
                   "T2c_led: CHG_NEW LEDs show mode_chg=1, debug=1, state[2:0]=7");

        // T2d: OPEN with rem_sec=5 -> O P E n _ _ 0 5
        @(negedge clk);
        state = STATE_OPEN; rem_sec = 7'd5; mode_chg_sync = 1'b0; debug_sync = 1'b0;
        capture_all_digits;
        check_cond((cap_seg[7] === SEG_O) && (cap_seg[6] === SEG_P) &&
                   (cap_seg[5] === SEG_E) && (cap_seg[4] === SEG_n) &&
                   (cap_seg[3] === SEG_BLANK) && (cap_seg[2] === SEG_BLANK) &&
                   (cap_seg[1] === SEG_0) && (cap_seg[0] === SEG_5) &&
                   (led[0] === 1'b1) && (led[1] === 1'b0),
                   "T2d: OPEN (rem=5) 7-Seg displays OPEn__05 and led[0]=1");

        // T2e: BCD clamp >= 100 -> 99
        @(negedge clk);
        rem_sec = 7'd105;
        capture_all_digits;
        check_cond((cap_seg[1] === SEG_9) && (cap_seg[0] === SEG_9),
                   "T2e: rem_sec=105 clamps cleanly to 99 on 7-Seg");

        // T2f: ERR_WAIT with fail_cnt=2 -> E r r _ _ _ F 2
        @(negedge clk);
        state = STATE_ERR_WAIT; fail_cnt = 2'd2; rem_sec = 7'd2;
        capture_all_digits;
        check_cond((cap_seg[7] === SEG_E) && (cap_seg[6] === SEG_r) &&
                   (cap_seg[5] === SEG_r) && (cap_seg[4] === SEG_BLANK) &&
                   (cap_seg[1] === SEG_F) && (cap_seg[0] === SEG_2),
                   "T2f: ERR_WAIT (fail=2) 7-Seg displays Err___F2");

        // T2g: LOCKOUT with rem_sec=15 & alert_blink=1 -> b L O C _ _ 1 5
        @(negedge clk);
        state = STATE_LOCKOUT; rem_sec = 7'd15; alert_blink = 1'b1;
        capture_all_digits;
        check_cond((cap_seg[7] === SEG_b) && (cap_seg[6] === SEG_L) &&
                   (cap_seg[5] === SEG_O) && (cap_seg[4] === SEG_C) &&
                   (cap_seg[3] === SEG_BLANK) && (cap_seg[2] === SEG_BLANK) &&
                   (cap_seg[1] === SEG_1) && (cap_seg[0] === SEG_5) &&
                   (led[1] === 1'b1) && (led[0] === 1'b0),
                   "T2g: LOCKOUT (rem=15, blink=1) 7-Seg displays bLOC__15 and led[1]=1");

        // T2h: CHG_DONE -> d o n E _ _ _ _
        @(negedge clk);
        state = STATE_CHG_DONE; alert_blink = 1'b0;
        capture_all_digits;
        check_cond((cap_seg[7] === SEG_d) && (cap_seg[6] === SEG_o) &&
                   (cap_seg[5] === SEG_n) && (cap_seg[4] === SEG_E) &&
                   (cap_seg[3] === SEG_BLANK) && (cap_seg[0] === SEG_BLANK) &&
                   (led[2] === 1'b1),
                   "T2h: CHG_DONE 7-Seg displays donE____ and led[2]=1");

        // ---------------------------------------------------------------------
        // T3: Text LCD screens across all states (normal + debug modes)
        // ---------------------------------------------------------------------
        // T3a: IDLE verify + debug=1 (stored_pwd=2580, fail=1)
        @(negedge clk);
        state = STATE_IDLE; mode_chg_sync = 1'b0; debug_sync = 1'b1;
        stored_pwd = 16'h2580; fail_cnt = 2'd1;
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "ENTER PASSWORD  ") && (lcd_line2 === "FAIL:1/3 P:2580 "),
                   "T3a: IDLE verify + debug=1 shows 'ENTER PASSWORD  ' / 'FAIL:1/3 P:2580 '");

        // T3b: INPUT change step 1 + debug=0
        @(negedge clk);
        state = STATE_INPUT; mode_chg_sync = 1'b1; debug_sync = 1'b0; fail_cnt = 2'd2;
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "CHG:OLD PASSWORD") && (lcd_line2 === "FAIL:2/3  *:OK  "),
                   "T3b: Change Step 1 + debug=0 shows 'CHG:OLD PASSWORD' / 'FAIL:2/3  *:OK  '");

        // T3c: CHG_NEW + debug=0 and debug=1
        @(negedge clk);
        state = STATE_CHG_NEW; debug_sync = 1'b0;
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "CHG:NEW PASSWORD") && (lcd_line2 === "*:SAVE   #:BACK "),
                   "T3c: CHG_NEW + debug=0 shows 'CHG:NEW PASSWORD' / '*:SAVE   #:BACK '");

        @(negedge clk);
        debug_sync = 1'b1;
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "CHG:NEW PASSWORD") && (lcd_line2 === "NEW      P:2580 "),
                   "T3d: CHG_NEW + debug=1 shows 'CHG:NEW PASSWORD' / 'NEW      P:2580 '");

        // T3e: CHG_DONE + debug=0 and debug=1
        @(negedge clk);
        state = STATE_CHG_DONE; debug_sync = 1'b0;
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "PWD CHANGED!    ") && (lcd_line2 === "SUCCESS!        "),
                   "T3e: CHG_DONE + debug=0 shows 'PWD CHANGED!    ' / 'SUCCESS!        '");

        @(negedge clk);
        debug_sync = 1'b1;
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "PWD CHANGED!    ") && (lcd_line2 === "NEW PWD: 2580   "),
                   "T3f: CHG_DONE + debug=1 shows 'PWD CHANGED!    ' / 'NEW PWD: 2580   '");

        // T3g: OPEN + debug=0 and debug=1 (rem_sec=5)
        @(negedge clk);
        state = STATE_OPEN; rem_sec = 7'd5; debug_sync = 1'b0;
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "SAFE OPEN!      ") && (lcd_line2 === "CLOSE IN: 05s   "),
                   "T3g: OPEN + debug=0 shows 'SAFE OPEN!      ' / 'CLOSE IN: 05s   '");

        @(negedge clk);
        debug_sync = 1'b1;
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "SAFE OPEN!      ") && (lcd_line2 === "T:05s  PWD:2580 "),
                   "T3h: OPEN + debug=1 shows 'SAFE OPEN!      ' / 'T:05s  PWD:2580 '");

        // T3i: ERR_WAIT + debug=0 and debug=1
        @(negedge clk);
        state = STATE_ERR_WAIT; fail_cnt = 2'd2; debug_sync = 1'b0;
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "WRONG PASSWORD! ") && (lcd_line2 === "FAIL COUNT: 2/3 "),
                   "T3i: ERR_WAIT + debug=0 shows 'WRONG PASSWORD! ' / 'FAIL COUNT: 2/3 '");

        @(negedge clk);
        debug_sync = 1'b1;
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "WRONG PASSWORD! ") && (lcd_line2 === "FAIL:2/3 P:2580 "),
                   "T3j: ERR_WAIT + debug=1 shows 'WRONG PASSWORD! ' / 'FAIL:2/3 P:2580 '");

        // T3k: LOCKOUT + debug=0 and debug=1 (rem_sec=15)
        @(negedge clk);
        state = STATE_LOCKOUT; rem_sec = 7'd15; debug_sync = 1'b0;
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "LOCKED OUT!     ") && (lcd_line2 === "WAIT TIME: 15s  "),
                   "T3k: LOCKOUT + debug=0 shows 'LOCKED OUT!     ' / 'WAIT TIME: 15s  '");

        @(negedge clk);
        debug_sync = 1'b1;
        wait_two_lcd_frames;
        check_cond((lcd_line1 === "LOCKED OUT!     ") && (lcd_line2 === "W:15s  PWD:2580 "),
                   "T3l: LOCKOUT + debug=1 shows 'LOCKED OUT!     ' / 'W:15s  PWD:2580 '");
        check_cond((bad_refresh_cmd === 1'b0) && (e_bus_unstable === 1'b0),
                   "T3m: Flicker-free LCD refresh (0x80/0xC0 only) & stable RS/DATA during E pulse");

        // ---------------------------------------------------------------------
        // T4: Servo PWM close/open pulse widths & mid-frame glitch-free switch
        // ---------------------------------------------------------------------
        @(negedge clk);
        state = STATE_IDLE;
        // Align to exact first cycle (post-NBA) of next closed PWM frame
        while (servo_pwm === 1'b1) begin @(posedge clk); #1; end
        while (servo_pwm === 1'b0) begin @(posedge clk); #1; end

        // Measure closed frame + toggle to STATE_OPEN mid-frame (at cyc=10 > PWM_CLOSE=7)
        high_cnt     = 0;
        rising_edges = 0;
        glitch_seen  = 1'b0;
        prev_pwm     = 1'b0;
        for (cyc = 0; cyc < PWM_PERIOD; cyc = cyc + 1) begin
            if (servo_pwm === 1'b1) high_cnt = high_cnt + 1;
            if ((prev_pwm === 1'b0) && (servo_pwm === 1'b1)) rising_edges = rising_edges + 1;
            if ((cyc >= PWM_CLOSE) && (servo_pwm === 1'b1)) glitch_seen = 1'b1;
            prev_pwm = servo_pwm;
            if (cyc == 10) begin
                @(negedge clk);
                state = STATE_OPEN; // Mid-frame open_en 0->1 must NOT glitch current frame
            end
            @(posedge clk);
            #1;
        end
        check_cond((high_cnt == PWM_CLOSE) && (rising_edges == 1) && (glitch_seen === 1'b0),
                   "T4a: Closed PWM exact 7 ticks with zero mid-frame double-pulse glitch");

        // Next frame must seamlessly emit exact PWM_OPEN = 15 ticks
        high_cnt     = 0;
        rising_edges = 0;
        prev_pwm     = 1'b0;
        for (cyc = 0; cyc < PWM_PERIOD; cyc = cyc + 1) begin
            if (servo_pwm === 1'b1) high_cnt = high_cnt + 1;
            if ((prev_pwm === 1'b0) && (servo_pwm === 1'b1)) rising_edges = rising_edges + 1;
            prev_pwm = servo_pwm;
            @(posedge clk);
            #1;
        end
        check_cond((high_cnt == PWM_OPEN) && (rising_edges == 1),
                   "T4b: Open PWM exact 15 ticks on following frame");

        // ---------------------------------------------------------------------
        // T5: Integrated PIEZO sound-effect verification through display_control
        // ---------------------------------------------------------------------
        @(negedge clk);
        state = STATE_IDLE;
        repeat (2) @(posedge clk); #1;

        // T5a: Key digit tick (push_digit -> 30 clks, C5)
        @(negedge clk);
        push_digit = 1'b1;
        @(posedge clk); #1;
        @(negedge clk);
        push_digit = 1'b0;
        count_piezo_risings(35);
        check_cond((p_risings >= 1) && (piezo === 1'b0),
                   "T5a: push_digit drives PIEZO key tick and returns to 0");

        // T5b: Wrong-password warning (1 pass = 180 clks, 4x F4 -> 4 rising edges)
        @(negedge clk);
        state = STATE_ERR_WAIT;
        @(posedge clk); #1;
        count_piezo_risings(200);
        err_p_risings = p_risings;
        check_cond((err_p_risings == 4) && (piezo === 1'b0),
                   "T5b: ERR_WAIT plays 1-pass 4x F4 warning (4 rising edges) then silences");

        // T5c: Lockout warning (2 passes = 440 clks -> exact 2x = 8 rising edges)
        @(negedge clk);
        state = STATE_LOCKOUT;
        @(posedge clk); #1;
        count_piezo_risings(480);
        lock_p_risings = p_risings;
        check_cond((lock_p_risings == (2 * err_p_risings)) && (piezo === 1'b0),
                   "T5c: LOCKOUT repeats exact same warning 2x (8 rising edges) then silences");

        // T5d: Unlock Melody 1 (STATE_OPEN -> 300 clks -> >= 10 rising edges, then silent)
        @(negedge clk);
        state = STATE_OPEN;
        @(posedge clk); #1;
        count_piezo_risings(320);
        check_cond((p_risings >= 10) && (piezo === 1'b0),
                   "T5d: OPEN plays Melody 1 (>= 10 rising edges) and returns cleanly to silence");

        $display("=== Phase 3 Summary: PASS=%0d, FAIL=%0d ===", pass_cnt, fail_tot);
        if (fail_tot == 0) begin
            $display("OVERALL RESULT: PASS");
        end else begin
            $display("OVERALL RESULT: FAIL");
        end
        $finish;
    end

endmodule
