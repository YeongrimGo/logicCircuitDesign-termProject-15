`timescale 1ns / 1ps

module tb_password_fsm;

    localparam integer CLK_PERIOD        = 20; // 50 MHz
    localparam [7:0]   INIT_PWD          = 8'h00;
    localparam integer SIM_SEC_DIVIDER   = 10;
    localparam [6:0]   SIM_OPEN_SEC      = 7'd3;
    localparam [6:0]   SIM_LOCKOUT_SEC   = 7'd5;
    localparam integer SIM_BLINK_HALF    = 4;

    localparam [2:0] IDLE    = 3'd0;
    localparam [2:0] INPUT_1 = 3'd1;
    localparam [2:0] INPUT_2 = 3'd2;
    localparam [2:0] VERIFY  = 3'd3;
    localparam [2:0] OPEN    = 3'd4;
    localparam [2:0] ERROR   = 3'd5;
    localparam [2:0] LOCKOUT = 3'd6;

    reg        clk;
    reg        sys_rst;
    reg        confirm_pulse;
    reg  [3:0] sw_in;

    wire [7:0] input_pwd;
    wire [7:0] stored_pwd;
    wire       is_match;

    wire [2:0] state;
    wire       load_upper;
    wire       load_lower;
    wire       clear_input;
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

    integer err_cnt;
    integer cyc;
    reg     saw_blink_high;
    reg     saw_blink_low;
    reg     saw_hb_high;
    reg     saw_hb_low;

    // -------------------------------------------------------------------------
    // DUT instantiation (Phase 1 + Phase 2 core datapath & control)
    // -------------------------------------------------------------------------
    password_register #(
        .INIT_PASSWORD(INIT_PWD)
    ) u_pwd_reg (
        .clk        (clk),
        .sys_rst    (sys_rst),
        .load_upper (load_upper),
        .load_lower (load_lower),
        .clear_input(clear_input),
        .sw_in      (sw_in),
        .input_pwd  (input_pwd),
        .stored_pwd (stored_pwd)
    );

    password_comparator u_pwd_cmp (
        .input_pwd (input_pwd),
        .stored_pwd(stored_pwd),
        .is_match  (is_match)
    );

    safe_fsm u_fsm (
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

    timer_counter #(
        .SEC_DIVIDER      (SIM_SEC_DIVIDER),
        .OPEN_SEC         (SIM_OPEN_SEC),
        .LOCKOUT_SEC      (SIM_LOCKOUT_SEC),
        .BLINK_HALF_CYCLES(SIM_BLINK_HALF)
    ) u_timer (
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

    // Clock generation
    initial clk = 1'b0;
    always #(CLK_PERIOD / 2) clk = ~clk;

    // Helper tasks
    task check_cond;
        input         cond;
        input [639:0] msg;
        begin
            if (cond) begin
                $display("[PASS] %0s (t=%0t)", msg, $time);
            end else begin
                $display("[FAIL] %0s (t=%0t, state=%0d, fail_cnt=%0d, rem_sec=%0d, input_pwd=%02h)",
                         msg, $time, state, fail_cnt, rem_sec, input_pwd);
                err_cnt = err_cnt + 1;
            end
        end
    endtask

    task apply_reset;
        begin
            @(negedge clk);
            sys_rst       = 1'b1;
            confirm_pulse = 1'b0;
            sw_in         = 4'h0;
            repeat (2) @(posedge clk);
            @(negedge clk);
            sys_rst       = 1'b0;
            @(posedge clk);
            #1;
        end
    endtask

    task pulse_confirm;
        input [3:0] nibble;
        begin
            @(negedge clk);
            sw_in         = nibble;
            confirm_pulse = 1'b1;
            @(posedge clk);
            @(negedge clk);
            confirm_pulse = 1'b0;
            #1;
        end
    endtask

    task enter_password;
        input [7:0] pwd;
        begin
            // 1st click: IDLE -> INPUT_1
            pulse_confirm(pwd[7:4]);
            // 2nd click: INPUT_1 -> INPUT_2
            pulse_confirm(pwd[3:0]);
            // Wait 1 clock: INPUT_2 -> VERIFY
            @(posedge clk);
            #1;
            // Wait 1 clock: VERIFY -> OPEN or ERROR
            @(posedge clk);
            #1;
        end
    endtask

    initial begin
        err_cnt        = 0;
        sys_rst        = 1'b1;
        confirm_pulse  = 1'b0;
        sw_in          = 4'h0;
        saw_blink_high = 1'b0;
        saw_blink_low  = 1'b0;
        saw_hb_high    = 1'b0;
        saw_hb_low     = 1'b0;

        $display("============================================================");
        $display("  Phase 2 Unit Test: tb_password_fsm (INIT_PASSWORD=8'h00)");
        $display("============================================================");

        // ---------------------------------------------------------------------
        // Test 0: Synchronous reset state & is_match gating in IDLE
        // ---------------------------------------------------------------------
        apply_reset();
        check_cond((state == IDLE) && (fail_cnt == 2'd0) && (rem_sec == 7'd0) &&
                   (input_pwd == 8'h00) && (stored_pwd == 8'h00) && (alert_blink == 1'b0),
                   "T0: Reset initializes IDLE, fail_cnt=0, rem_sec=0, pwd=00");

        // Even though input_pwd == stored_pwd == 8'h00 (is_match == 1),
        // FSM must stay in IDLE without confirm_pulse
        repeat (3) @(posedge clk);
        #1;
        check_cond((is_match == 1'b1) && (state == IDLE),
                   "T0b: is_match=1 in IDLE does not spuriously unlock");

        // ---------------------------------------------------------------------
        // Test 1: Correct password (8'h00) -> OPEN -> exact OPEN_SEC -> IDLE
        // ---------------------------------------------------------------------
        // Step-by-step state progression check
        pulse_confirm(4'h0);
        check_cond((state == INPUT_1) && (input_pwd[7:4] == 4'h0),
                   "T1a: 1st confirm transitions IDLE -> INPUT_1");

        pulse_confirm(4'h0);
        check_cond((state == INPUT_2) && (input_pwd == 8'h00),
                   "T1b: 2nd confirm transitions INPUT_1 -> INPUT_2");

        @(posedge clk);
        #1;
        check_cond((state == VERIFY) && (is_match == 1'b1),
                   "T1c: INPUT_2 auto-transitions to VERIFY after 1 clock");

        @(posedge clk);
        #1;
        check_cond((state == OPEN) && (rem_sec == SIM_OPEN_SEC) && (fail_cnt == 2'd0),
                   "T1d: VERIFY match transitions to OPEN with rem_sec=OPEN_SEC");

        // OPEN lasts exactly SIM_OPEN_SEC * SIM_SEC_DIVIDER clocks (30 clocks).
        // We are currently at cycle 1 of OPEN; advance 29 clocks to reach the last cycle.
        repeat (SIM_OPEN_SEC * SIM_SEC_DIVIDER - 1) @(posedge clk);
        #1;
        check_cond((state == OPEN) && (rem_sec == 7'd1) && (open_done == 1'b1),
                   "T1e: Final OPEN cycle asserts open_done with rem_sec=1");

        // 1 more clock should auto-lock to IDLE
        @(posedge clk);
        #1;
        check_cond((state == IDLE) && (rem_sec == 7'd0) && (open_done == 1'b0),
                   "T1f: Auto-lock returns to IDLE on next clock");

        // ---------------------------------------------------------------------
        // Test 2: 2 wrong attempts -> 1 correct attempt resets fail_cnt to 0
        // ---------------------------------------------------------------------
        enter_password(8'hA5);
        check_cond((state == ERROR) && (fail_cnt == 2'd1),
                   "T2a: 1st wrong pwd (A5) -> ERROR with fail_cnt=1");
        @(posedge clk);
        #1;
        check_cond((state == IDLE) && (fail_cnt == 2'd1) && (input_pwd == 8'h00),
                   "T2b: ERROR (fail_cnt<3) returns to IDLE and clears input_pwd");

        enter_password(8'h5A);
        check_cond((state == ERROR) && (fail_cnt == 2'd2),
                   "T2c: 2nd wrong pwd (5A) -> ERROR with fail_cnt=2");
        @(posedge clk);
        #1;
        check_cond((state == IDLE) && (fail_cnt == 2'd2),
                   "T2d: 2nd ERROR returns to IDLE keeping fail_cnt=2");

        // Correct password after 2 failures must reset fail_cnt to 0
        enter_password(8'h00);
        check_cond((state == OPEN) && (fail_cnt == 2'd0) && (rem_sec == SIM_OPEN_SEC),
                   "T2e: Correct pwd after 2 fails -> OPEN & fail_cnt reset to 0");

        // Wait for auto-lock back to IDLE
        repeat (SIM_OPEN_SEC * SIM_SEC_DIVIDER) @(posedge clk);
        #1;
        check_cond(state == IDLE, "T2f: Returned to IDLE after OPEN timeout");

        // ---------------------------------------------------------------------
        // Test 3: 3 consecutive wrong attempts -> LOCKOUT -> ignore input -> recover
        // ---------------------------------------------------------------------
        enter_password(8'h11);
        @(posedge clk); #1;
        check_cond((state == IDLE) && (fail_cnt == 2'd1), "T3a: Consecutive wrong #1 -> fail_cnt=1");

        enter_password(8'h22);
        @(posedge clk); #1;
        check_cond((state == IDLE) && (fail_cnt == 2'd2), "T3b: Consecutive wrong #2 -> fail_cnt=2");

        enter_password(8'h33);
        check_cond((state == ERROR) && (fail_cnt == 2'd3),
                   "T3c: Consecutive wrong #3 -> ERROR with fail_cnt=3");

        @(posedge clk);
        #1;
        check_cond((state == LOCKOUT) && (rem_sec == SIM_LOCKOUT_SEC) &&
                   (input_pwd == 8'h00) && (alert_blink == 1'b1),
                   "T3d: ERROR (fail_cnt=3) enters LOCKOUT, clears input, starts blink");

        // During LOCKOUT (50 clocks total; currently at cycle 1),
        // inject confirm_pulse with valid/invalid nibbles and verify complete ignore + blink toggle
        saw_blink_high = alert_blink;
        saw_blink_low  = ~alert_blink;
        saw_hb_high    = heartbeat;
        saw_hb_low     = ~heartbeat;

        for (cyc = 1; cyc < (SIM_LOCKOUT_SEC * SIM_SEC_DIVIDER); cyc = cyc + 1) begin
            @(negedge clk);
            if ((cyc == 5) || (cyc == 12) || (cyc == 25) || (cyc == 38)) begin
                sw_in         = 4'hF;
                confirm_pulse = 1'b1;
            end else begin
                sw_in         = 4'h0;
                confirm_pulse = 1'b0;
            end
            @(posedge clk);
            #1;
            if (alert_blink) saw_blink_high = 1'b1;
            else             saw_blink_low  = 1'b1;
            if (heartbeat)   saw_hb_high    = 1'b1;
            else             saw_hb_low     = 1'b1;

            if ((state != LOCKOUT) || (input_pwd != 8'h00)) begin
                $display("[FAIL] T3e: LOCKOUT violated at cyc=%0d (state=%0d, input_pwd=%02h)",
                         cyc, state, input_pwd);
                err_cnt = err_cnt + 1;
            end
        end

        @(negedge clk);
        confirm_pulse = 1'b0;
        #1;
        check_cond((state == LOCKOUT) && (rem_sec == 7'd1) && (lockout_done == 1'b1),
                   "T3e: Final LOCKOUT cycle asserts lockout_done while ignoring inputs");
        check_cond(saw_blink_high && saw_blink_low,
                   "T3f: alert_blink toggled between High and Low during LOCKOUT");
        check_cond(saw_hb_high && saw_hb_low,
                   "T3f2: heartbeat toggled between High and Low continuously");

        // 1 more clock should exit LOCKOUT to IDLE and reset fail_cnt to 0
        @(posedge clk);
        #1;
        check_cond((state == IDLE) && (fail_cnt == 2'd0) &&
                   (rem_sec == 7'd0) && (alert_blink == 1'b0),
                   "T3g: LOCKOUT timeout recovers to IDLE with fail_cnt=0 & blink=0");

        // ---------------------------------------------------------------------
        // Test 4: Reset recovery from LOCKOUT
        // ---------------------------------------------------------------------
        enter_password(8'h44); @(posedge clk); #1;
        enter_password(8'h55); @(posedge clk); #1;
        enter_password(8'h66); @(posedge clk); #1;
        check_cond(state == LOCKOUT, "T4a: Re-entered LOCKOUT for reset test");

        apply_reset();
        check_cond((state == IDLE) && (fail_cnt == 2'd0) &&
                   (rem_sec == 7'd0) && (alert_blink == 1'b0),
                   "T4b: Synchronous reset immediately recovers from LOCKOUT to IDLE");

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
