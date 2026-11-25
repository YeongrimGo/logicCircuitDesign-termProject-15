`timescale 1ns / 1ps

module tb_display_servo;

    localparam integer CLK_PERIOD      = 20;
    localparam integer SIM_SCAN_DIV    = 2;
    localparam integer SIM_PWM_PERIOD  = 40;
    localparam integer SIM_PWM_CLOSE   = 7;
    localparam integer SIM_PWM_OPEN    = 15;

    localparam [2:0] STATE_IDLE    = 3'd0;
    localparam [2:0] STATE_INPUT_1 = 3'd1;
    localparam [2:0] STATE_INPUT_2 = 3'd2;
    localparam [2:0] STATE_VERIFY  = 3'd3;
    localparam [2:0] STATE_OPEN    = 3'd4;
    localparam [2:0] STATE_ERROR   = 3'd5;
    localparam [2:0] STATE_LOCKOUT = 3'd6;

    // Expected Active-High segment patterns: {DP, G, F, E, D, C, B, A}
    localparam [7:0] SEG_0     = 8'b0011_1111;
    localparam [7:0] SEG_1     = 8'b0000_0110;
    localparam [7:0] SEG_2     = 8'b0101_1011;
    localparam [7:0] SEG_3     = 8'b0100_1111;
    localparam [7:0] SEG_5     = 8'b0110_1101;
    localparam [7:0] SEG_9     = 8'b0110_1111;
    localparam [7:0] SEG_L     = 8'b0011_1000;
    localparam [7:0] SEG_O     = 8'b0011_1111;
    localparam [7:0] SEG_C     = 8'b0011_1001;
    localparam [7:0] SEG_I     = 8'b0011_0000;
    localparam [7:0] SEG_n     = 8'b0101_0100;
    localparam [7:0] SEG_P     = 8'b0111_0011;
    localparam [7:0] SEG_E     = 8'b0111_1001;
    localparam [7:0] SEG_r     = 8'b0101_0000;
    localparam [7:0] SEG_b     = 8'b0111_1100;
    localparam [7:0] SEG_F     = 8'b0111_0001;
    localparam [7:0] SEG_BLANK = 8'b0000_0000;

    reg        clk;
    reg        sys_rst;
    reg  [2:0] state;
    reg  [1:0] fail_cnt;
    reg  [6:0] rem_sec;
    reg        alert_blink;
    reg        heartbeat;

    wire [7:0] led;
    wire [7:0] seg_data;
    wire [7:0] seg_sel;
    wire       servo_pwm;

    integer err_cnt;
    reg [7:0] captured_seg [0:7];
    reg [7:0] seen_digits;
    integer   high_cnt;
    integer   rise_cnt;
    integer   fall_cnt;
    reg       glitch_seen;

    display_control #(
        .SCAN_DIV_CYCLES  (SIM_SCAN_DIV),
        .SEG_ACTIVE_LOW   (1'b0),
        .DIGIT_ACTIVE_LOW (1'b1),
        .DIGIT_ORDER_REV  (1'b0),
        .PWM_PERIOD_CYCLES(SIM_PWM_PERIOD),
        .PWM_CLOSE_CYCLES (SIM_PWM_CLOSE),
        .PWM_OPEN_CYCLES  (SIM_PWM_OPEN)
    ) dut (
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

    initial clk = 1'b0;
    always #(CLK_PERIOD / 2) clk = ~clk;

    task check_cond;
        input         cond;
        input [639:0] msg;
        begin
            if (cond) begin
                $display("[PASS] %0s (t=%0t)", msg, $time);
            end else begin
                $display("[FAIL] %0s (t=%0t, led=%02h, seg_sel=%02h, seg_data=%02h, pwm=%b)",
                         msg, $time, led, seg_sel, seg_data, servo_pwm);
                err_cnt = err_cnt + 1;
            end
        end
    endtask

    task apply_reset;
        begin
            @(negedge clk);
            sys_rst     = 1'b1;
            state       = STATE_IDLE;
            fail_cnt    = 2'd0;
            rem_sec     = 7'd0;
            alert_blink = 1'b0;
            heartbeat   = 1'b0;
            repeat (2) @(posedge clk);
            @(negedge clk);
            sys_rst     = 1'b0;
            #1;
        end
    endtask

    // Capture all 8 multiplexed digits across one complete scan cycle
    task capture_all_digits;
        integer   k;
        integer   d;
        reg       matched;
        reg [7:0] exp_sel;
        begin
            seen_digits = 8'h00;
            for (d = 0; d < 8; d = d + 1) begin
                captured_seg[d] = 8'hFF;
            end

            for (k = 0; k < (8 * SIM_SCAN_DIV); k = k + 1) begin
                @(posedge clk);
                #1;
                matched = 1'b0;
                for (d = 0; d < 8; d = d + 1) begin
                    // Active-Low one-cold check on seg_sel
                    exp_sel = ~(8'b0000_0001 << d);
                    if (seg_sel == exp_sel) begin
                        captured_seg[d] = seg_data;
                        seen_digits[d]  = 1'b1;
                        matched         = 1'b1;
                    end
                end
                if (!matched) begin
                    $display("[FAIL] Invalid Active-Low seg_sel=%b at t=%0t", seg_sel, $time);
                    err_cnt = err_cnt + 1;
                end
            end
        end
    endtask

    // Measure servo_pwm HIGH count and edge count over one full aligned PWM frame
    task measure_pwm_frame;
        output integer o_high_cnt;
        output integer o_rise_cnt;
        output integer o_fall_cnt;
        integer cyc;
        reg     prev_pwm;
        integer timeout;
        begin
            // Wait for a rising edge of servo_pwm to align to frame start
            timeout  = 0;
            prev_pwm = servo_pwm;
            while (!(prev_pwm == 1'b0 && servo_pwm == 1'b1) && (timeout < (SIM_PWM_PERIOD * 2))) begin
                prev_pwm = servo_pwm;
                @(posedge clk);
                #1;
                timeout = timeout + 1;
            end

            if (timeout >= (SIM_PWM_PERIOD * 2)) begin
                $display("[FAIL] Timeout waiting for servo_pwm rising edge (t=%0t)", $time);
                err_cnt    = err_cnt + 1;
                o_high_cnt = 0;
                o_rise_cnt = 0;
                o_fall_cnt = 0;
            end else begin
                // Currently on the 1st HIGH cycle of the new frame
                o_high_cnt = 1;
                o_rise_cnt = 1;
                o_fall_cnt = 0;
                prev_pwm   = servo_pwm;

                for (cyc = 1; cyc < SIM_PWM_PERIOD; cyc = cyc + 1) begin
                    @(posedge clk);
                    #1;
                    if (servo_pwm) o_high_cnt = o_high_cnt + 1;
                    if (!prev_pwm && servo_pwm) o_rise_cnt = o_rise_cnt + 1;
                    if (prev_pwm && !servo_pwm) o_fall_cnt = o_fall_cnt + 1;
                    prev_pwm = servo_pwm;
                end
            end
        end
    endtask

    initial begin
        err_cnt     = 0;
        sys_rst     = 1'b1;
        state       = STATE_IDLE;
        fail_cnt    = 2'd0;
        rem_sec     = 7'd0;
        alert_blink = 1'b0;
        heartbeat   = 1'b0;

        $display("============================================================");
        $display("  Phase 3 Unit Test: tb_display_servo");
        $display("============================================================");

        apply_reset;

        // ---------------------------------------------------------------------
        // T1: IDLE display (L O C _ _ _ F 2) & LED mapping
        // ---------------------------------------------------------------------
        @(negedge clk);
        state       = STATE_IDLE;
        fail_cnt    = 2'd2;
        rem_sec     = 7'd0;
        alert_blink = 1'b1; // Must be masked outside LOCKOUT
        heartbeat   = 1'b1;
        #1;

        check_cond(led == 8'b1_000_1_0_0_0,
                   "T1a: IDLE LED mapping (heartbeat=1, state=000, idle=1, blink masked)");

        capture_all_digits;
        check_cond(seen_digits == 8'hFF, "T1b: All 8 digits scanned with valid Active-Low seg_sel");
        check_cond((captured_seg[7] == SEG_L)     && (captured_seg[6] == SEG_O) &&
                   (captured_seg[5] == SEG_C)     && (captured_seg[4] == SEG_BLANK) &&
                   (captured_seg[3] == SEG_BLANK) && (captured_seg[2] == SEG_BLANK) &&
                   (captured_seg[1] == SEG_F)     && (captured_seg[0] == SEG_2),
                   "T1c: IDLE 8-Array displays 'L O C _ _ _ F 2'");

        // ---------------------------------------------------------------------
        // T2: INPUT_1 / INPUT_2 / VERIFY / ERROR display patterns
        // ---------------------------------------------------------------------
        @(negedge clk);
        state     = STATE_INPUT_1;
        fail_cnt  = 2'd1;
        heartbeat = 1'b0;
        #1;
        check_cond(led == 8'b0_001_0_1_0_0, "T2a: INPUT_1 LED mapping (state=001, led[2]=1)");
        capture_all_digits;
        check_cond((captured_seg[7] == SEG_I)     && (captured_seg[6] == SEG_n) &&
                   (captured_seg[5] == SEG_P)     && (captured_seg[4] == SEG_1) &&
                   (captured_seg[3] == SEG_BLANK) && (captured_seg[2] == SEG_BLANK) &&
                   (captured_seg[1] == SEG_F)     && (captured_seg[0] == SEG_1),
                   "T2b: INPUT_1 displays 'I n P 1 _ _ F 1'");

        @(negedge clk);
        state    = STATE_INPUT_2;
        fail_cnt = 2'd3;
        #1;
        capture_all_digits;
        check_cond((captured_seg[7] == SEG_I)     && (captured_seg[6] == SEG_n) &&
                   (captured_seg[5] == SEG_P)     && (captured_seg[4] == SEG_2) &&
                   (captured_seg[3] == SEG_BLANK) && (captured_seg[2] == SEG_BLANK) &&
                   (captured_seg[1] == SEG_F)     && (captured_seg[0] == SEG_3),
                   "T2c: INPUT_2 displays 'I n P 2 _ _ F 3'");

        @(negedge clk);
        state    = STATE_VERIFY;
        fail_cnt = 2'd0;
        #1;
        capture_all_digits;
        check_cond((captured_seg[7] == SEG_I)     && (captured_seg[6] == SEG_n) &&
                   (captured_seg[5] == SEG_P)     && (captured_seg[4] == SEG_2) &&
                   (captured_seg[3] == SEG_BLANK) && (captured_seg[2] == SEG_BLANK) &&
                   (captured_seg[1] == SEG_F)     && (captured_seg[0] == SEG_0),
                   "T2d: VERIFY displays 'I n P 2 _ _ F 0'");

        @(negedge clk);
        state    = STATE_ERROR;
        fail_cnt = 2'd2;
        #1;
        capture_all_digits;
        check_cond((captured_seg[7] == SEG_E)     && (captured_seg[6] == SEG_r) &&
                   (captured_seg[5] == SEG_r)     && (captured_seg[4] == SEG_BLANK) &&
                   (captured_seg[3] == SEG_BLANK) && (captured_seg[2] == SEG_BLANK) &&
                   (captured_seg[1] == SEG_F)     && (captured_seg[0] == SEG_2),
                   "T2e: ERROR displays 'E r r _ _ _ F 2'");

        // ---------------------------------------------------------------------
        // T3: OPEN display (O P E n _ _ 0 5) & LED
        // ---------------------------------------------------------------------
        @(negedge clk);
        state   = STATE_OPEN;
        rem_sec = 7'd5;
        #1;
        check_cond(led == 8'b0_100_0_0_0_1, "T3a: OPEN LED mapping (state=100, led[0]=1)");
        capture_all_digits;
        check_cond((captured_seg[7] == SEG_O)     && (captured_seg[6] == SEG_P) &&
                   (captured_seg[5] == SEG_E)     && (captured_seg[4] == SEG_n) &&
                   (captured_seg[3] == SEG_BLANK) && (captured_seg[2] == SEG_BLANK) &&
                   (captured_seg[1] == SEG_0)     && (captured_seg[0] == SEG_5),
                   "T3b: OPEN displays 'O P E n _ _ 0 5'");

        // ---------------------------------------------------------------------
        // T4: LOCKOUT display (b L O C _ _ 1 5), blink LED & BCD 99 clamp
        // ---------------------------------------------------------------------
        @(negedge clk);
        state       = STATE_LOCKOUT;
        rem_sec     = 7'd15;
        alert_blink = 1'b1;
        #1;
        check_cond(led == 8'b0_110_0_0_1_0, "T4a: LOCKOUT LED with alert_blink=1 (led[1]=1)");
        capture_all_digits;
        check_cond((captured_seg[7] == SEG_b)     && (captured_seg[6] == SEG_L) &&
                   (captured_seg[5] == SEG_O)     && (captured_seg[4] == SEG_C) &&
                   (captured_seg[3] == SEG_BLANK) && (captured_seg[2] == SEG_BLANK) &&
                   (captured_seg[1] == SEG_1)     && (captured_seg[0] == SEG_5),
                   "T4b: LOCKOUT displays 'b L O C _ _ 1 5'");

        @(negedge clk);
        alert_blink = 1'b0;
        rem_sec     = 7'd105; // Out-of-range clamp check -> 99
        #1;
        check_cond(led == 8'b0_110_0_0_0_0, "T4c: LOCKOUT LED with alert_blink=0 (led[1]=0)");
        capture_all_digits;
        check_cond((captured_seg[1] == SEG_9) && (captured_seg[0] == SEG_9),
                   "T4d: BCD clamps rem_sec>=100 safely to '99'");

        // ---------------------------------------------------------------------
        // T5: Servo PWM pulse width verification (IDLE <-> OPEN <-> IDLE)
        // ---------------------------------------------------------------------
        @(negedge clk);
        state = STATE_IDLE;
        // Wait 1 full frame so current frame reflects IDLE cleanly
        repeat (SIM_PWM_PERIOD) @(posedge clk);
        #1;

        measure_pwm_frame(high_cnt, rise_cnt, fall_cnt);
        check_cond((high_cnt == SIM_PWM_CLOSE) && (rise_cnt == 1) && (fall_cnt == 1),
                   "T5a: IDLE servo PWM produces exact CLOSE pulse width (7 cycles)");

        // Switch to OPEN mid-frame (at cycle 10 of CLOSE frame, where PWM is already LOW)
        // and confirm no mid-frame double-pulse glitch occurs before frame boundary
        repeat (10) @(posedge clk);
        @(negedge clk);
        state       = STATE_OPEN;
        glitch_seen = 1'b0;
        repeat (5) begin
            @(posedge clk);
            #1;
            if (servo_pwm != 1'b0) begin
                glitch_seen = 1'b1;
            end
        end
        check_cond(!glitch_seen,
                   "T5b0: Mid-frame state->OPEN produces zero double-pulse glitch");

        // Measure the next full OPEN frame
        measure_pwm_frame(high_cnt, rise_cnt, fall_cnt);
        check_cond((high_cnt == SIM_PWM_OPEN) && (rise_cnt == 1) && (fall_cnt == 1),
                   "T5b: OPEN servo PWM produces exact OPEN pulse width (15 cycles)");

        // Return to IDLE and confirm servo returns to CLOSE pulse width
        @(negedge clk);
        state = STATE_IDLE;
        repeat (SIM_PWM_PERIOD) @(posedge clk);
        #1;

        measure_pwm_frame(high_cnt, rise_cnt, fall_cnt);
        check_cond((high_cnt == SIM_PWM_CLOSE) && (rise_cnt == 1) && (fall_cnt == 1),
                   "T5c: Returning to IDLE restores exact CLOSE pulse width (7 cycles)");

        $display("============================================================");
        if (err_cnt == 0) begin
            $display("  ALL TESTS PASSED (0 errors)");
        end else begin
            $display("  TESTS FAILED (%0d errors)", err_cnt);
        end
        $display("============================================================");
        $finish;
    end

endmodule
