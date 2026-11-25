`timescale 1ns / 1ps

module tb_safe_top;

    // Fast simulation parameters preserving exact system timing ratios
    localparam integer CLK_PERIOD        = 20;
    localparam integer SIM_DEBOUNCE      = 4;
    localparam integer SIM_SEC_DIVIDER   = 40;
    localparam [6:0]   SIM_OPEN_SEC      = 7'd3;
    localparam [6:0]   SIM_LOCKOUT_SEC   = 7'd5;
    localparam integer SIM_BLINK_HALF    = 10;
    localparam integer SIM_SCAN_DIV      = 2;
    localparam integer SIM_PWM_PERIOD    = 40;
    localparam integer SIM_PWM_CLOSE     = 7;
    localparam integer SIM_PWM_OPEN      = 15;
    localparam [7:0]   SIM_INIT_PWD      = 8'h00;

    localparam [2:0] STATE_IDLE    = 3'd0;
    localparam [2:0] STATE_INPUT_1 = 3'd1;
    localparam [2:0] STATE_INPUT_2 = 3'd2;
    localparam [2:0] STATE_VERIFY  = 3'd3;
    localparam [2:0] STATE_OPEN    = 3'd4;
    localparam [2:0] STATE_ERROR   = 3'd5;
    localparam [2:0] STATE_LOCKOUT = 3'd6;

    // Active-High 7-Segment patterns: {DP, G, F, E, D, C, B, A}
    localparam [7:0] SEG_0     = 8'b0011_1111;
    localparam [7:0] SEG_3     = 8'b0100_1111;
    localparam [7:0] SEG_5     = 8'b0110_1101;
    localparam [7:0] SEG_O     = 8'b0011_1111;
    localparam [7:0] SEG_P     = 8'b0111_0011;
    localparam [7:0] SEG_E     = 8'b0111_1001;
    localparam [7:0] SEG_n     = 8'b0101_0100;
    localparam [7:0] SEG_b     = 8'b0111_1100;
    localparam [7:0] SEG_L     = 8'b0011_1000;
    localparam [7:0] SEG_C     = 8'b0011_1001;
    localparam [7:0] SEG_BLANK = 8'b0000_0000;

    reg        clk;
    reg        rst_btn;
    reg        confirm_btn;
    reg  [3:0] sw;

    wire [7:0] led;
    wire [7:0] seg_data;
    wire [7:0] seg_sel;
    wire       servo_pwm;

    integer    err_cnt;
    integer    high_cnt;
    integer    rise_cnt;
    integer    fall_cnt;
    reg  [7:0] captured_seg [0:7];
    reg  [7:0] seen_digits;
    reg        saw_blink_high;
    reg        saw_blink_low;
    reg        lockout_violated;

    // -------------------------------------------------------------------------
    // Top-Level System DUT (safe_top)
    // -------------------------------------------------------------------------
    safe_top #(
        .CLK_FREQ_HZ      (1_000_000),
        .DEBOUNCE_CYCLES  (SIM_DEBOUNCE),
        .SEC_DIVIDER      (SIM_SEC_DIVIDER),
        .OPEN_SEC         (SIM_OPEN_SEC),
        .LOCKOUT_SEC      (SIM_LOCKOUT_SEC),
        .BLINK_HALF_CYCLES(SIM_BLINK_HALF),
        .SCAN_DIV_CYCLES  (SIM_SCAN_DIV),
        .PWM_PERIOD_CYCLES(SIM_PWM_PERIOD),
        .PWM_CLOSE_CYCLES (SIM_PWM_CLOSE),
        .PWM_OPEN_CYCLES  (SIM_PWM_OPEN),
        .INIT_PASSWORD    (SIM_INIT_PWD),
        .BTN_ACTIVE_LOW   (1'b0),
        .SW_ACTIVE_LOW    (1'b0),
        .SEG_ACTIVE_LOW   (1'b0),
        .DIGIT_ACTIVE_LOW (1'b1),
        .DIGIT_ORDER_REV  (1'b0)
    ) dut (
        .clk        (clk),
        .rst_btn    (rst_btn),
        .confirm_btn(confirm_btn),
        .sw         (sw),
        .led        (led),
        .seg_data   (seg_data),
        .seg_sel    (seg_sel),
        .servo_pwm  (servo_pwm)
    );

    initial clk = 1'b0;
    always #(CLK_PERIOD / 2) clk = ~clk;

    // -------------------------------------------------------------------------
    // Verification Helper Tasks (strict Verilog-2001, no empty parens)
    // -------------------------------------------------------------------------
    task check_cond;
        input         cond;
        input [639:0] msg;
        begin
            if (cond) begin
                $display("[PASS] %0s (t=%0t)", msg, $time);
            end else begin
                $display("[FAIL] %0s (t=%0t, state=%0d, fail=%0d, rem=%0d, pwd=%02h, led=%02h)",
                         msg, $time, led[6:4], dut.u_timer_counter.fail_cnt,
                         dut.u_timer_counter.rem_sec, dut.u_password_register.input_pwd, led);
                err_cnt = err_cnt + 1;
            end
        end
    endtask

    task apply_reset_btn;
        begin
            @(negedge clk);
            rst_btn     = 1'b1;
            confirm_btn = 1'b0;
            sw          = 4'h0;
            // Hold >= 4 clocks so 2-FF sys_rst propagates cleanly to all submodules
            repeat (4) @(posedge clk);
            @(negedge clk);
            rst_btn     = 1'b0;
            // Wait 3 clocks for sys_rst deassertion through 2-FF synchronizer
            repeat (3) @(posedge clk);
            #1;
        end
    endtask

    // Full debounced button click: set DIP switch -> settle -> press -> release
    task press_confirm;
        input [3:0] nibble;
        begin
            @(negedge clk);
            sw = nibble;
            // 2 clocks for 2-FF sw_sync settlement before confirm button press
            repeat (2) @(posedge clk);
            @(negedge clk);
            confirm_btn = 1'b1;
            // Hold >= 2-FF + DEBOUNCE_CYCLES + edge + FSM capture
            repeat (SIM_DEBOUNCE + 5) @(posedge clk);
            @(negedge clk);
            confirm_btn = 1'b0;
            // Release long enough for debouncer to return to stable 0
            repeat (SIM_DEBOUNCE + 5) @(posedge clk);
            #1;
        end
    endtask

    task enter_8bit_pwd;
        input [7:0] pwd;
        begin
            press_confirm(pwd[7:4]);
            press_confirm(pwd[3:0]);
        end
    endtask

    task wait_until_state;
        input [2:0]   target_state;
        input integer max_cycles;
        integer       k;
        begin
            k = 0;
            while ((led[6:4] != target_state) && (k < max_cycles)) begin
                @(posedge clk);
                #1;
                k = k + 1;
            end
        end
    endtask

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

    task measure_pwm_frame;
        output integer o_high_cnt;
        output integer o_rise_cnt;
        output integer o_fall_cnt;
        integer cyc;
        reg     prev_pwm;
        integer timeout;
        begin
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

    // Press confirm during LOCKOUT while monitoring state, input_pwd, and blink LED
    task press_and_monitor_lockout;
        input [3:0] nibble;
        integer     c;
        begin
            @(negedge clk);
            sw = nibble;
            repeat (2) begin
                @(posedge clk);
                #1;
                if (led[1]) saw_blink_high = 1'b1;
                else        saw_blink_low  = 1'b1;
                if ((led[6:4] != STATE_LOCKOUT) || (led[0] != 1'b0) ||
                    (dut.u_password_register.input_pwd != 8'h00)) begin
                    lockout_violated = 1'b1;
                end
            end

            @(negedge clk);
            confirm_btn = 1'b1;
            for (c = 0; c < (SIM_DEBOUNCE + 5); c = c + 1) begin
                @(posedge clk);
                #1;
                if (led[1]) saw_blink_high = 1'b1;
                else        saw_blink_low  = 1'b1;
                if ((led[6:4] != STATE_LOCKOUT) || (led[0] != 1'b0) ||
                    (dut.u_password_register.input_pwd != 8'h00)) begin
                    lockout_violated = 1'b1;
                end
            end

            @(negedge clk);
            confirm_btn = 1'b0;
            for (c = 0; c < (SIM_DEBOUNCE + 5); c = c + 1) begin
                @(posedge clk);
                #1;
                if (led[1]) saw_blink_high = 1'b1;
                else        saw_blink_low  = 1'b1;
                if ((led[6:4] != STATE_LOCKOUT) || (led[0] != 1'b0) ||
                    (dut.u_password_register.input_pwd != 8'h00)) begin
                    lockout_violated = 1'b1;
                end
            end
        end
    endtask

    // -------------------------------------------------------------------------
    // Main System Verification Sequence (PROJECT_CONTEXT.md Section 6.1)
    // -------------------------------------------------------------------------
    initial begin
        err_cnt          = 0;
        rst_btn          = 1'b1;
        confirm_btn      = 1'b0;
        sw               = 4'h0;
        saw_blink_high   = 1'b0;
        saw_blink_low    = 1'b0;
        lockout_violated = 1'b0;

        $display("=================================================================");
        $display("  Phase 4 System Integration Test: tb_safe_top (INIT_PWD=8'h00)");
        $display("=================================================================");

        apply_reset_btn;

        // =====================================================================
        // SCENARIO 1: Correct Password (8'h00) -> OPEN -> Servo/LED -> Auto-Lock
        // =====================================================================
        $display("--- Scenario 1: Unlock & Auto-Lock ---");
        check_cond((led[6:4] == STATE_IDLE) && (led[3] == 1'b1) && (led[0] == 1'b0) &&
                   (dut.u_timer_counter.fail_cnt == 2'd0),
                   "S1.0: Initial reset enters IDLE with unlock LED OFF and fail_cnt=0");

        // Verify IDLE servo PWM is at CLOSE pulse width (7 cycles)
        measure_pwm_frame(high_cnt, rise_cnt, fall_cnt);
        check_cond((high_cnt == SIM_PWM_CLOSE) && (rise_cnt == 1) && (fall_cnt == 1),
                   "S1.1: IDLE servo PWM outputs exact CLOSE pulse width");

        // Short button bounce (< DEBOUNCE_CYCLES) must be rejected
        @(negedge clk);
        confirm_btn = 1'b1;
        repeat (SIM_DEBOUNCE - 2) @(posedge clk);
        @(negedge clk);
        confirm_btn = 1'b0;
        repeat (4) @(posedge clk);
        #1;
        check_cond(led[6:4] == STATE_IDLE,
                   "S1.2: Short chattering glitch is rejected and remains in IDLE");

        // 1st click: upper nibble 4'h0 -> INPUT_1
        press_confirm(4'h0);
        check_cond((led[6:4] == STATE_INPUT_1) && (led[2] == 1'b1),
                   "S1.3: 1st debounced confirm enters INPUT_1 (led[2]=1)");

        // 2nd click: lower nibble 4'h0 -> INPUT_2 -> VERIFY -> OPEN
        press_confirm(4'h0);
        check_cond((led[6:4] == STATE_OPEN) && (led[0] == 1'b1) &&
                   (dut.u_timer_counter.fail_cnt == 2'd0),
                   "S1.4: Correct 8'h00 unlocks safe to OPEN with unlock LED ON");

        // Check 8-Array 7-Segment displays 'O P E n _ _ 0 3' (rem_sec=3)
        capture_all_digits;
        check_cond((seen_digits == 8'hFF) &&
                   (captured_seg[7] == SEG_O)     && (captured_seg[6] == SEG_P) &&
                   (captured_seg[5] == SEG_E)     && (captured_seg[4] == SEG_n) &&
                   (captured_seg[3] == SEG_BLANK) && (captured_seg[2] == SEG_BLANK) &&
                   (captured_seg[1] == SEG_0)     && (captured_seg[0] == SEG_3),
                   "S1.5: OPEN 8-Array 7-Segment displays 'O P E n _ _ 0 3'");

        // Check servo PWM switches to OPEN pulse width (15 cycles)
        measure_pwm_frame(high_cnt, rise_cnt, fall_cnt);
        check_cond((high_cnt == SIM_PWM_OPEN) && (rise_cnt == 1) && (fall_cnt == 1),
                   "S1.6: OPEN servo PWM outputs exact OPEN pulse width");

        // Wait for auto-lock timeout back to IDLE
        wait_until_state(STATE_IDLE, SIM_OPEN_SEC * SIM_SEC_DIVIDER + 20);
        check_cond((led[6:4] == STATE_IDLE) && (led[0] == 1'b0) && (led[3] == 1'b1),
                   "S1.7: Auto-lock returns to IDLE after OPEN_SEC with unlock LED OFF");

        // Confirm servo PWM returns to CLOSE pulse width after auto-lock
        measure_pwm_frame(high_cnt, rise_cnt, fall_cnt);
        check_cond((high_cnt == SIM_PWM_CLOSE) && (rise_cnt == 1) && (fall_cnt == 1),
                   "S1.8: Auto-lock restores servo PWM to exact CLOSE pulse width");

        // =====================================================================
        // SCENARIO 2: 2 Fails -> 1 Success Reset -> 3 Consecutive Fails -> LOCKOUT
        // =====================================================================
        $display("--- Scenario 2: Failure Accumulation & 3-Fail Lockout ---");
        enter_8bit_pwd(8'hA5);
        check_cond((led[6:4] == STATE_IDLE) && (dut.u_timer_counter.fail_cnt == 2'd1),
                   "S2.1: 1st wrong password (A5) returns to IDLE with fail_cnt=1");

        enter_8bit_pwd(8'h5A);
        check_cond((led[6:4] == STATE_IDLE) && (dut.u_timer_counter.fail_cnt == 2'd2),
                   "S2.2: 2nd wrong password (5A) returns to IDLE with fail_cnt=2");

        // Correct password after 2 fails must unlock and reset fail_cnt to 0
        enter_8bit_pwd(8'h00);
        check_cond((led[6:4] == STATE_OPEN) && (led[0] == 1'b1) &&
                   (dut.u_timer_counter.fail_cnt == 2'd0),
                   "S2.3: Correct password after 2 fails unlocks & resets fail_cnt=0");

        wait_until_state(STATE_IDLE, SIM_OPEN_SEC * SIM_SEC_DIVIDER + 20);
        check_cond(led[6:4] == STATE_IDLE,
                   "S2.4: Returned to IDLE before testing 3 consecutive failures");

        // 3 consecutive wrong passwords
        enter_8bit_pwd(8'h11);
        check_cond((led[6:4] == STATE_IDLE) && (dut.u_timer_counter.fail_cnt == 2'd1),
                   "S2.5: Consecutive wrong #1 -> fail_cnt=1");

        enter_8bit_pwd(8'h22);
        check_cond((led[6:4] == STATE_IDLE) && (dut.u_timer_counter.fail_cnt == 2'd2),
                   "S2.6: Consecutive wrong #2 -> fail_cnt=2");

        enter_8bit_pwd(8'h33);
        check_cond((led[6:4] == STATE_LOCKOUT) && (led[0] == 1'b0) &&
                   (dut.u_timer_counter.fail_cnt == 2'd3) &&
                   (dut.u_password_register.input_pwd == 8'h00),
                   "S2.7: Consecutive wrong #3 enters LOCKOUT with fail_cnt=3 & pwd cleared");

        // Check 8-Array 7-Segment displays 'b L O C _ _ 0 5' (rem_sec=5)
        capture_all_digits;
        check_cond((seen_digits == 8'hFF) &&
                   (captured_seg[7] == SEG_b)     && (captured_seg[6] == SEG_L) &&
                   (captured_seg[5] == SEG_O)     && (captured_seg[4] == SEG_C) &&
                   (captured_seg[3] == SEG_BLANK) && (captured_seg[2] == SEG_BLANK) &&
                   (captured_seg[1] == SEG_0)     && (captured_seg[0] == SEG_5),
                   "S2.8: LOCKOUT 8-Array 7-Segment displays 'b L O C _ _ 0 5'");

        // =====================================================================
        // SCENARIO 3: Complete Input Ignoring & Warning LED Blink in LOCKOUT
        // =====================================================================
        $display("--- Scenario 3: Lockout Input Ignoring & Warning Blink ---");
        saw_blink_high   = 1'b0;
        saw_blink_low    = 1'b0;
        lockout_violated = 1'b0;

        // Repeatedly press confirm with both correct (4'h0) and non-zero (4'hF) nibbles
        press_and_monitor_lockout(4'h0);
        press_and_monitor_lockout(4'h0);
        press_and_monitor_lockout(4'hF);

        check_cond(!lockout_violated && (led[6:4] == STATE_LOCKOUT),
                   "S3.1: LOCKOUT ignores all confirm inputs & keeps input_pwd=00");
        check_cond(saw_blink_high && saw_blink_low,
                   "S3.2: Warning LED (led[1]) blinks continuously during LOCKOUT");

        // =====================================================================
        // SCENARIO 4: Lockout Timeout Recovery & Reset from Arbitrary States
        // =====================================================================
        $display("--- Scenario 4: Lockout Recovery & Arbitrary-State Reset ---");
        wait_until_state(STATE_IDLE, SIM_LOCKOUT_SEC * SIM_SEC_DIVIDER + 20);
        check_cond((led[6:4] == STATE_IDLE) && (led[1] == 1'b0) &&
                   (dut.u_timer_counter.fail_cnt == 2'd0) &&
                   (dut.u_password_register.input_pwd == 8'h00),
                   "S4.1: LOCKOUT expires cleanly to IDLE with fail_cnt=0 & warning OFF");

        // Reset from INPUT_1 (also proves upper nibble 4'hA capture at top level)
        press_confirm(4'hA);
        check_cond((led[6:4] == STATE_INPUT_1) &&
                   (dut.u_password_register.input_pwd == 8'hA0),
                   "S4.2a: Entered INPUT_1 capturing upper nibble 4'hA (pwd=A0)");
        apply_reset_btn;
        check_cond((led[6:4] == STATE_IDLE) &&
                   (dut.u_password_register.input_pwd == 8'h00),
                   "S4.2b: Reset from INPUT_1 immediately recovers to IDLE & clears pwd");

        // Reset from OPEN
        enter_8bit_pwd(8'h00);
        check_cond((led[6:4] == STATE_OPEN) && (led[0] == 1'b1),
                   "S4.3a: Entered OPEN before reset test");
        apply_reset_btn;
        check_cond((led[6:4] == STATE_IDLE) && (led[0] == 1'b0),
                   "S4.3b: Reset from OPEN immediately recovers to IDLE & turns unlock LED OFF");
        measure_pwm_frame(high_cnt, rise_cnt, fall_cnt);
        check_cond((high_cnt == SIM_PWM_CLOSE) && (rise_cnt == 1) && (fall_cnt == 1),
                   "S4.3c: Reset from OPEN restores servo PWM to CLOSE pulse width");

        // Reset from LOCKOUT
        enter_8bit_pwd(8'h77);
        enter_8bit_pwd(8'h88);
        enter_8bit_pwd(8'h99);
        check_cond(led[6:4] == STATE_LOCKOUT,
                   "S4.4a: Entered LOCKOUT before reset test");
        apply_reset_btn;
        check_cond((led[6:4] == STATE_IDLE) && (led[1] == 1'b0) &&
                   (dut.u_timer_counter.fail_cnt == 2'd0),
                   "S4.4b: Reset from LOCKOUT immediately recovers to IDLE & clears fail_cnt");

        $display("=================================================================");
        if (err_cnt == 0) begin
            $display("  ALL SYSTEM SCENARIOS PASSED (0 errors)");
        end else begin
            $display("  SYSTEM SCENARIOS FAILED (%0d errors)", err_cnt);
        end
        $display("=================================================================");
        $finish;
    end

endmodule
