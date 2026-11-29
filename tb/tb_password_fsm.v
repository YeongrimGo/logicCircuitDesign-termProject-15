`timescale 1ns / 1ps

// =============================================================================
// Testbench: tb_password_fsm
// Description:
//   Phase 2 integration testbench connecting password_register,
//   password_comparator, safe_fsm, and timer_counter:
//     T1: Reset state & IDLE safety (is_match=1 at digit_cnt=0 cannot unlock)
//     T2: Normal 4-digit unlock, backspace correction, partial '*' ignore,
//         OPEN countdown & auto-lock to IDLE
//     T3: 2 consecutive fails (ERR_WAIT display) + 1 valid unlock resets fail_cnt
//     T4: 3 consecutive fails -> LOCKOUT, ignore all keys/mode toggle, alert_blink
//         toggle & zero bleed into IDLE, timeout recovery + heartbeat toggle
//     T5: 2-step authenticated password change (DIP_SW1=1):
//         - Mid-entry DIP_SW1 toggle cancels cleanly
//         - Wrong old password in change mode increments fail_cnt
//         - Valid old password -> CHG_NEW -> cancel via DIP_SW1=0 preserves old pwd
//         - Valid old password -> CHG_NEW -> backspace + new pwd 2580 -> CHG_DONE
//           -> IDLE -> old pwd 0000 rejected -> new pwd 2580 unlocks!
//     T6: Reset recovery from CHG_NEW and LOCKOUT restores INIT_PASSWORD (0000)
// =============================================================================
module tb_password_fsm;

    localparam integer CLK_PERIOD        = 20;
    localparam integer SEC_DIVIDER       = 20;
    localparam [6:0]   OPEN_SEC          = 7'd3;
    localparam [6:0]   LOCKOUT_SEC       = 7'd4;
    localparam [6:0]   MSG_SEC           = 7'd2;
    localparam integer BLINK_HALF_CYCLES = 5;
    localparam [15:0]  INIT_PASSWORD     = 16'h0000;

    localparam [3:0] STATE_IDLE     = 4'd0;
    localparam [3:0] STATE_INPUT    = 4'd1;
    localparam [3:0] STATE_VERIFY   = 4'd2;
    localparam [3:0] STATE_OPEN     = 4'd3;
    localparam [3:0] STATE_ERROR    = 4'd4;
    localparam [3:0] STATE_ERR_WAIT = 4'd5;
    localparam [3:0] STATE_LOCKOUT  = 4'd6;
    localparam [3:0] STATE_CHG_NEW  = 4'd7;
    localparam [3:0] STATE_CHG_DONE = 4'd8;

    reg clk = 1'b0;
    always #(CLK_PERIOD / 2) clk = ~clk;

    reg        sys_rst       = 1'b0;
    reg        mode_chg_sync = 1'b0;
    reg        digit_pulse   = 1'b0;
    reg  [3:0] digit_val     = 4'd0;
    reg        confirm_pulse = 1'b0;
    reg        back_pulse    = 1'b0;

    wire [15:0] input_pwd;
    wire [2:0]  digit_cnt;
    wire [15:0] stored_pwd;
    wire        is_match;

    wire [3:0]  state;
    wire        push_digit;
    wire        pop_digit;
    wire        clear_input;
    wire        update_stored;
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

    password_register #(
        .INIT_PASSWORD (INIT_PASSWORD)
    ) u_pwd_reg (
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

    password_comparator u_pwd_cmp (
        .input_pwd  (input_pwd),
        .stored_pwd (stored_pwd),
        .is_match   (is_match)
    );

    safe_fsm u_fsm (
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

    timer_counter #(
        .SEC_DIVIDER       (SEC_DIVIDER),
        .OPEN_SEC          (OPEN_SEC),
        .LOCKOUT_SEC       (LOCKOUT_SEC),
        .MSG_SEC           (MSG_SEC),
        .BLINK_HALF_CYCLES (BLINK_HALF_CYCLES)
    ) u_timer (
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

    integer pass_cnt = 0;
    integer fail_tot = 0;

    task check_cond;
        input          cond;
        input [1023:0] msg;
        begin
            if (cond) begin
                pass_cnt = pass_cnt + 1;
                $display("[PASS] %0s", msg);
            end else begin
                fail_tot = fail_tot + 1;
                $display("[FAIL] %0s (time=%0t, state=%0d, digit_cnt=%0d, input=%04h, stored=%04h, fail=%0d, rem=%0d)",
                         msg, $time, state, digit_cnt, input_pwd, stored_pwd, fail_cnt, rem_sec);
            end
        end
    endtask

    task apply_reset;
        begin
            @(negedge clk);
            sys_rst       = 1'b1;
            mode_chg_sync = 1'b0;
            digit_pulse   = 1'b0;
            confirm_pulse = 1'b0;
            back_pulse    = 1'b0;
            digit_val     = 4'd0;
            repeat (2) @(posedge clk);
            @(negedge clk);
            sys_rst = 1'b0;
            #1;
        end
    endtask

    task send_digit;
        input [3:0] d;
        begin
            @(negedge clk);
            digit_val   = d;
            digit_pulse = 1'b1;
            @(posedge clk);
            @(negedge clk);
            digit_pulse = 1'b0;
            #1;
        end
    endtask

    task send_confirm;
        begin
            @(negedge clk);
            confirm_pulse = 1'b1;
            @(posedge clk);
            @(negedge clk);
            confirm_pulse = 1'b0;
            #1;
        end
    endtask

    task send_back;
        begin
            @(negedge clk);
            back_pulse = 1'b1;
            @(posedge clk);
            @(negedge clk);
            back_pulse = 1'b0;
            #1;
        end
    endtask

    task enter_4digits_and_confirm;
        input [3:0] d3;
        input [3:0] d2;
        input [3:0] d1;
        input [3:0] d0;
        begin
            send_digit(d3);
            send_digit(d2);
            send_digit(d1);
            send_digit(d0);
            send_confirm;
        end
    endtask

    integer cyc;
    reg saw_blink_hi;
    reg saw_blink_lo;
    reg saw_hb_hi;
    reg saw_hb_lo;
    reg lockout_disturbed;

    initial begin
        $display("=== Phase 2 Integration Testbench (tb_password_fsm) Start ===");

        // ---------------------------------------------------------------------
        // T1: Reset state & IDLE safety (is_match=1 at digit_cnt=0 cannot unlock)
        // ---------------------------------------------------------------------
        apply_reset;
        check_cond((state === STATE_IDLE) && (stored_pwd === 16'h0000) &&
                   (digit_cnt === 3'd0) && (fail_cnt === 2'd0) && (is_match === 1'b1),
                   "T1a: Reset enters IDLE with stored_pwd=0000, digit_cnt=0, fail_cnt=0");

        // Pressing '*' in IDLE (0 digits) must NOT unlock even though is_match==1
        send_confirm;
        check_cond((state === STATE_IDLE) && (fail_cnt === 2'd0),
                   "T1b: '*' in IDLE with 0 digits ignored even when is_match=1");

        // ---------------------------------------------------------------------
        // T2: Backspace correction, partial '*' ignore, valid 0000 -> OPEN -> IDLE
        // ---------------------------------------------------------------------
        send_digit(4'd0);
        send_digit(4'd9); // mistake
        check_cond((state === STATE_INPUT) && (input_pwd === 16'h0900) && (digit_cnt === 3'd2),
                   "T2a: Entering '0','9' moves to STATE_INPUT with input_pwd=0900");

        // Partial '*' with 2 digits must be ignored
        send_confirm;
        check_cond((state === STATE_INPUT) && (digit_cnt === 3'd2),
                   "T2b: '*' ignored when digit_cnt < 4");

        // Backspace removes '9' -> '0---', then enter '0','0','0' -> 0000
        send_back;
        check_cond((state === STATE_INPUT) && (input_pwd === 16'h0000) && (digit_cnt === 3'd1),
                   "T2c: Backspace deletes 2nd digit -> digit_cnt=1");

        // Backspace again at digit_cnt=1 returns to IDLE
        send_back;
        check_cond((state === STATE_IDLE) && (digit_cnt === 3'd0),
                   "T2d: Backspace at digit_cnt=1 returns to STATE_IDLE");

        // Enter valid 0000 + '*' -> VERIFY (1 clk) -> OPEN
        enter_4digits_and_confirm(4'd0, 4'd0, 4'd0, 4'd0);
        check_cond(state === STATE_VERIFY, "T2e: 4 digits + '*' enters STATE_VERIFY");

        @(posedge clk); #1;
        check_cond((state === STATE_OPEN) && (rem_sec === OPEN_SEC) &&
                   (digit_cnt === 3'd0) && (fail_cnt === 2'd0),
                   "T2f: Valid 0000 transitions VERIFY->OPEN with rem_sec=OPEN_SEC");

        // Wait exact OPEN duration (OPEN_SEC * SEC_DIVIDER cycles) -> auto-lock IDLE
        repeat (OPEN_SEC * SEC_DIVIDER) @(posedge clk);
        #1;
        check_cond((state === STATE_IDLE) && (rem_sec === 7'd0),
                   "T2g: OPEN auto-locks to IDLE after OPEN_SEC*SEC_DIVIDER cycles");

        // ---------------------------------------------------------------------
        // T3: 2 wrong attempts -> ERR_WAIT -> IDLE, then 1 correct resets fail_cnt
        // ---------------------------------------------------------------------
        enter_4digits_and_confirm(4'd1, 4'd1, 4'd1, 4'd1);
        @(posedge clk); #1; // VERIFY -> ERROR
        check_cond((state === STATE_ERROR) && (fail_cnt === 2'd1),
                   "T3a: 1st wrong pwd -> ERROR with fail_cnt=1");

        @(posedge clk); #1; // ERROR -> ERR_WAIT
        check_cond((state === STATE_ERR_WAIT) && (rem_sec === MSG_SEC) && (digit_cnt === 3'd0),
                   "T3b: ERROR -> ERR_WAIT with rem_sec=MSG_SEC and input cleared");

        repeat (MSG_SEC * SEC_DIVIDER) @(posedge clk);
        #1;
        check_cond((state === STATE_IDLE) && (fail_cnt === 2'd1),
                   "T3c: ERR_WAIT expires to IDLE preserving fail_cnt=1");

        // 2nd wrong attempt
        enter_4digits_and_confirm(4'd2, 4'd2, 4'd2, 4'd2);
        @(posedge clk); // VERIFY -> ERROR
        @(posedge clk); #1; // ERROR -> ERR_WAIT
        check_cond((state === STATE_ERR_WAIT) && (fail_cnt === 2'd2),
                   "T3d: 2nd wrong pwd -> ERR_WAIT with fail_cnt=2");

        repeat (MSG_SEC * SEC_DIVIDER) @(posedge clk);
        #1;
        check_cond((state === STATE_IDLE) && (fail_cnt === 2'd2),
                   "T3e: Back in IDLE with fail_cnt=2");

        // Valid attempt resets fail_cnt to 0
        enter_4digits_and_confirm(4'd0, 4'd0, 4'd0, 4'd0);
        @(posedge clk); #1;
        check_cond((state === STATE_OPEN) && (fail_cnt === 2'd0),
                   "T3f: Valid unlock after 2 fails resets fail_cnt to 0");

        repeat (OPEN_SEC * SEC_DIVIDER) @(posedge clk);
        #1;
        check_cond(state === STATE_IDLE, "T3g: Returned to IDLE after OPEN");

        // ---------------------------------------------------------------------
        // T4: 3 consecutive fails -> LOCKOUT, ignore inputs, alert_blink & recovery
        // ---------------------------------------------------------------------
        // Fail 1
        enter_4digits_and_confirm(4'd9, 4'd9, 4'd9, 4'd9);
        repeat (2 + MSG_SEC * SEC_DIVIDER) @(posedge clk); #1;
        // Fail 2
        enter_4digits_and_confirm(4'd8, 4'd8, 4'd8, 4'd8);
        repeat (2 + MSG_SEC * SEC_DIVIDER) @(posedge clk); #1;
        check_cond((state === STATE_IDLE) && (fail_cnt === 2'd2),
                   "T4a: Two consecutive fails accumulated (fail_cnt=2)");

        // Fail 3 -> LOCKOUT directly from ERROR
        enter_4digits_and_confirm(4'd7, 4'd7, 4'd7, 4'd7);
        @(posedge clk); #1; // VERIFY -> ERROR
        check_cond((state === STATE_ERROR) && (fail_cnt === 2'd3),
                   "T4b: 3rd wrong pwd -> ERROR with fail_cnt=3");

        @(posedge clk); #1; // ERROR -> LOCKOUT
        check_cond((state === STATE_LOCKOUT) && (rem_sec === LOCKOUT_SEC) && (alert_blink === 1'b1),
                   "T4c: 3rd fail enters LOCKOUT immediately with alert_blink=1");

        // Attempt digits, '*', '#', and mode_chg_sync toggle during LOCKOUT -> all ignored
        saw_blink_hi      = 1'b0;
        saw_blink_lo      = 1'b0;
        saw_hb_hi         = 1'b0;
        saw_hb_lo         = 1'b0;
        lockout_disturbed = 1'b0;

        @(negedge clk);
        mode_chg_sync = 1'b1;
        for (cyc = 0; cyc < (LOCKOUT_SEC * SEC_DIVIDER); cyc = cyc + 1) begin
            if (alert_blink === 1'b1) saw_blink_hi = 1'b1;
            if (alert_blink === 1'b0) saw_blink_lo = 1'b1;
            if (heartbeat   === 1'b1) saw_hb_hi    = 1'b1;
            if (heartbeat   === 1'b0) saw_hb_lo    = 1'b1;

            if (cyc == 4)  begin @(negedge clk); digit_val = 4'd0; digit_pulse = 1'b1; end
            if (cyc == 5)  begin @(negedge clk); digit_pulse = 1'b0; end
            if (cyc == 10) begin @(negedge clk); confirm_pulse = 1'b1; end
            if (cyc == 11) begin @(negedge clk); confirm_pulse = 1'b0; end
            if (cyc == 15) begin @(negedge clk); back_pulse = 1'b1; end
            if (cyc == 16) begin @(negedge clk); back_pulse = 1'b0; end
            if (cyc == 20) begin @(negedge clk); mode_chg_sync = 1'b0; end
            @(posedge clk); #1;

            if (cyc < (LOCKOUT_SEC * SEC_DIVIDER - 1)) begin
                if ((state !== STATE_LOCKOUT) || (fail_cnt !== 2'd3) || (digit_cnt !== 3'd0)) begin
                    lockout_disturbed = 1'b1;
                end
            end
        end

        check_cond(lockout_disturbed === 1'b0,
                   "T4d0: All keypad pulses and DIP_SW1 toggles ignored throughout LOCKOUT");
        check_cond((saw_blink_hi === 1'b1) && (saw_blink_lo === 1'b1),
                   "T4d: alert_blink toggled high and low during LOCKOUT");
        check_cond((saw_hb_hi === 1'b1) && (saw_hb_lo === 1'b1),
                   "T4e: heartbeat toggled high and low");
        check_cond((state === STATE_IDLE) && (fail_cnt === 2'd0) &&
                   (digit_cnt === 3'd0) && (alert_blink === 1'b0),
                   "T4f: LOCKOUT expires cleanly to IDLE with fail_cnt=0 and alert_blink=0 (no bleed)");

        // ---------------------------------------------------------------------
        // T5: 2-step authenticated password change (DIP_SW1 = 1)
        // ---------------------------------------------------------------------
        // T5a: Flip DIP_SW1 mid-entry cancels & clears buffer
        @(negedge clk); mode_chg_sync = 1'b0;
        send_digit(4'd1);
        send_digit(4'd2);
        @(negedge clk); mode_chg_sync = 1'b1;
        @(posedge clk); #1;
        check_cond((state === STATE_IDLE) && (digit_cnt === 3'd0) && (input_pwd === 16'h0000),
                   "T5a: Flipping DIP_SW1 mid-entry cancels input and returns to IDLE");

        // T5b: Wrong old password in change mode increments fail_cnt -> ERR_WAIT
        enter_4digits_and_confirm(4'd5, 4'd5, 4'd5, 4'd5);
        @(posedge clk); // VERIFY -> ERROR
        @(posedge clk); #1; // ERROR -> ERR_WAIT
        check_cond((state === STATE_ERR_WAIT) && (fail_cnt === 2'd1),
                   "T5b: Wrong old pwd in change mode increments fail_cnt to 1");
        repeat (MSG_SEC * SEC_DIVIDER) @(posedge clk); #1;

        // T5c: Valid old password (0000) enters CHG_NEW and resets fail_cnt=0
        enter_4digits_and_confirm(4'd0, 4'd0, 4'd0, 4'd0);
        @(posedge clk); #1; // VERIFY -> CHG_NEW
        check_cond((state === STATE_CHG_NEW) && (fail_cnt === 2'd0) && (digit_cnt === 3'd0),
                   "T5c: Valid old pwd with DIP_SW1=1 enters CHG_NEW and clears fail_cnt");

        // T5d: Turning DIP_SW1 OFF during CHG_NEW cancels without changing stored_pwd
        send_digit(4'd9);
        send_digit(4'd8);
        @(negedge clk); mode_chg_sync = 1'b0;
        @(posedge clk); #1;
        check_cond((state === STATE_IDLE) && (stored_pwd === 16'h0000) && (digit_cnt === 3'd0),
                   "T5d: Turning DIP_SW1=0 during CHG_NEW cancels & preserves stored_pwd=0000");

        // T5e: Full 2-step password change (0000 -> 2580) with backspace inside CHG_NEW
        @(negedge clk); mode_chg_sync = 1'b1;
        enter_4digits_and_confirm(4'd0, 4'd0, 4'd0, 4'd0);
        @(posedge clk); #1; // VERIFY -> CHG_NEW
        send_digit(4'd2);
        send_back;          // Backspace down to 0 digits must STAY in CHG_NEW!
        send_back;          // Extra backspace at 0 digits must also stay in CHG_NEW without underflow
        check_cond((state === STATE_CHG_NEW) && (digit_cnt === 3'd0),
                   "T5e: Backspace to 0 (and extra #) inside CHG_NEW stays in CHG_NEW");

        send_digit(4'd2);
        send_digit(4'd5);
        send_confirm;       // Partial '*' ignored in CHG_NEW
        check_cond((state === STATE_CHG_NEW) && (digit_cnt === 3'd2) && (stored_pwd === 16'h0000),
                   "T5f: Partial '*' ignored in CHG_NEW");

        send_digit(4'd8);
        send_digit(4'd0);
        send_digit(4'd9);   // 5th digit overflow must be ignored
        send_confirm;       // Saves 2580 -> CHG_DONE
        check_cond((state === STATE_CHG_DONE) && (stored_pwd === 16'h2580) &&
                   (digit_cnt === 3'd0) && (rem_sec === MSG_SEC),
                   "T5g: 4 digits + '*' in CHG_NEW saves stored_pwd=2580 and enters CHG_DONE");

        repeat (MSG_SEC * SEC_DIVIDER) @(posedge clk); #1;
        check_cond((state === STATE_IDLE) && (stored_pwd === 16'h2580),
                   "T5h: CHG_DONE expires cleanly to IDLE with stored_pwd=2580");

        // T5i: Switch back to verify mode; old 0000 fails, new 2580 unlocks!
        @(negedge clk); mode_chg_sync = 1'b0;
        enter_4digits_and_confirm(4'd0, 4'd0, 4'd0, 4'd0);
        @(posedge clk); // ERROR
        @(posedge clk); #1; // ERR_WAIT
        check_cond((state === STATE_ERR_WAIT) && (fail_cnt === 2'd1),
                   "T5i: Old password 0000 is rejected after password change");
        repeat (MSG_SEC * SEC_DIVIDER) @(posedge clk); #1;

        enter_4digits_and_confirm(4'd2, 4'd5, 4'd8, 4'd0);
        @(posedge clk); #1;
        check_cond((state === STATE_OPEN) && (fail_cnt === 2'd0),
                   "T5j: New password 2580 unlocks safe and clears fail_cnt");
        repeat (OPEN_SEC * SEC_DIVIDER) @(posedge clk); #1;

        // ---------------------------------------------------------------------
        // T6: Reset recovery from active CHG_NEW and LOCKOUT states
        // ---------------------------------------------------------------------
        // T6a: Enter CHG_NEW using current stored_pwd=2580, type partial digits, then reset
        @(negedge clk); mode_chg_sync = 1'b1;
        enter_4digits_and_confirm(4'd2, 4'd5, 4'd8, 4'd0);
        @(posedge clk); #1; // VERIFY -> CHG_NEW
        send_digit(4'd4);
        send_digit(4'd3);
        check_cond((state === STATE_CHG_NEW) && (digit_cnt === 3'd2) && (stored_pwd === 16'h2580),
                   "T6a: Active CHG_NEW state reached with 2 partial digits before reset");

        apply_reset;
        check_cond((state === STATE_IDLE) && (stored_pwd === 16'h0000) &&
                   (digit_cnt === 3'd0) && (fail_cnt === 2'd0),
                   "T6b: Reset from CHG_NEW restores IDLE, digit_cnt=0, and INIT_PASSWORD=0000");

        // T6c: Trigger LOCKOUT via 3 consecutive wrong attempts, then reset mid-lockout
        enter_4digits_and_confirm(4'd1, 4'd2, 4'd3, 4'd4);
        repeat (2 + MSG_SEC * SEC_DIVIDER) @(posedge clk); #1;
        enter_4digits_and_confirm(4'd5, 4'd6, 4'd7, 4'd8);
        repeat (2 + MSG_SEC * SEC_DIVIDER) @(posedge clk); #1;
        enter_4digits_and_confirm(4'd9, 4'd8, 4'd7, 4'd6);
        @(posedge clk); // VERIFY -> ERROR
        @(posedge clk); #1; // ERROR -> LOCKOUT
        check_cond((state === STATE_LOCKOUT) && (fail_cnt === 2'd3) &&
                   (rem_sec === LOCKOUT_SEC) && (alert_blink === 1'b1),
                   "T6c: Active LOCKOUT state reached with alert_blink=1 before reset");

        apply_reset;
        check_cond((state === STATE_IDLE) && (fail_cnt === 2'd0) &&
                   (rem_sec === 7'd0) && (alert_blink === 1'b0) && (digit_cnt === 3'd0),
                   "T6d: Reset from LOCKOUT clears state, fail_cnt, rem_sec, and alert_blink");

        $display("=== Phase 2 Summary: PASS=%0d, FAIL=%0d ===", pass_cnt, fail_tot);
        if (fail_tot == 0) begin
            $display("OVERALL RESULT: PASS");
        end else begin
            $display("OVERALL RESULT: FAIL");
        end
        $finish;
    end

endmodule
