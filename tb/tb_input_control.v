`timescale 1ns / 1ps

// =============================================================================
// Testbench: tb_input_control
// Description:
//   Phase 1 unit testbench covering:
//     1) input_control (Active-High & Active-Low polarities):
//        - DIP switch 2-FF sync (rst_sw, mode_chg_sw, debug_sw)
//        - All 12 push buttons (KEY01..KEY12 -> 1..9, *, 0, #)
//        - Boundary glitch rejection (DEBOUNCE_CYCLES - 1)
//        - Exact 1-clock pulse width and hold non-retrigger
//        - Priority & mutual exclusivity on simultaneous presses
//        - Mid-press reset recovery
//     2) password_register & password_comparator:
//        - Reset initialization (INIT_PASSWORD = 16'h0000)
//        - Left-to-right 4-digit push and 5th-digit overflow ignore
//        - 1-digit backspace (4->3->2->1->0) and underflow ignore
//        - Reject update_stored when digit_cnt < 4
//        - Simultaneous update_stored + clear_input when digit_cnt == 4
//        - 16-bit comparator match / mismatch verification
// =============================================================================
module tb_input_control;

    localparam integer CLK_PERIOD      = 20;
    localparam integer DEBOUNCE_CYCLES = 4;

    reg clk = 1'b0;
    always #(CLK_PERIOD / 2) clk = ~clk;

    // -------------------------------------------------------------------------
    // DUT 1: Active-High input_control (board default)
    // -------------------------------------------------------------------------
    reg         ah_rst_sw      = 1'b0;
    reg         ah_mode_chg_sw = 1'b0;
    reg         ah_debug_sw    = 1'b0;
    reg  [11:0] ah_key_btn     = 12'd0;

    wire        ah_sys_rst;
    wire        ah_mode_chg_sync;
    wire        ah_debug_sync;
    wire        ah_digit_pulse;
    wire [3:0]  ah_digit_val;
    wire        ah_confirm_pulse;
    wire        ah_back_pulse;

    input_control #(
        .DEBOUNCE_CYCLES (DEBOUNCE_CYCLES),
        .BTN_ACTIVE_LOW  (1'b0),
        .SW_ACTIVE_LOW   (1'b0)
    ) dut_ah (
        .clk           (clk),
        .rst_sw        (ah_rst_sw),
        .mode_chg_sw   (ah_mode_chg_sw),
        .debug_sw      (ah_debug_sw),
        .key_btn       (ah_key_btn),
        .sys_rst       (ah_sys_rst),
        .mode_chg_sync (ah_mode_chg_sync),
        .debug_sync    (ah_debug_sync),
        .digit_pulse   (ah_digit_pulse),
        .digit_val     (ah_digit_val),
        .confirm_pulse (ah_confirm_pulse),
        .back_pulse    (ah_back_pulse)
    );

    // -------------------------------------------------------------------------
    // DUT 2: Active-Low input_control (polarity option check)
    // -------------------------------------------------------------------------
    reg         al_rst_sw      = 1'b1;
    reg         al_mode_chg_sw = 1'b1;
    reg         al_debug_sw    = 1'b1;
    reg  [11:0] al_key_btn     = 12'hFFF;

    wire        al_sys_rst;
    wire        al_mode_chg_sync;
    wire        al_debug_sync;
    wire        al_digit_pulse;
    wire [3:0]  al_digit_val;
    wire        al_confirm_pulse;
    wire        al_back_pulse;

    input_control #(
        .DEBOUNCE_CYCLES (DEBOUNCE_CYCLES),
        .BTN_ACTIVE_LOW  (1'b1),
        .SW_ACTIVE_LOW   (1'b1)
    ) dut_al (
        .clk           (clk),
        .rst_sw        (al_rst_sw),
        .mode_chg_sw   (al_mode_chg_sw),
        .debug_sw      (al_debug_sw),
        .key_btn       (al_key_btn),
        .sys_rst       (al_sys_rst),
        .mode_chg_sync (al_mode_chg_sync),
        .debug_sync    (al_debug_sync),
        .digit_pulse   (al_digit_pulse),
        .digit_val     (al_digit_val),
        .confirm_pulse (al_confirm_pulse),
        .back_pulse    (al_back_pulse)
    );

    // -------------------------------------------------------------------------
    // DUT 3: password_register + password_comparator
    // -------------------------------------------------------------------------
    reg         reg_sys_rst       = 1'b0;
    reg         reg_push_digit    = 1'b0;
    reg         reg_pop_digit     = 1'b0;
    reg         reg_clear_input   = 1'b0;
    reg         reg_update_stored = 1'b0;
    reg  [3:0]  reg_digit_in      = 4'd0;

    wire [15:0] reg_input_pwd;
    wire [2:0]  reg_digit_cnt;
    wire [15:0] reg_stored_pwd;
    wire        cmp_is_match;

    password_register #(
        .INIT_PASSWORD (16'h0000)
    ) dut_pwd_reg (
        .clk           (clk),
        .sys_rst       (reg_sys_rst),
        .push_digit    (reg_push_digit),
        .pop_digit     (reg_pop_digit),
        .clear_input   (reg_clear_input),
        .update_stored (reg_update_stored),
        .digit_in      (reg_digit_in),
        .input_pwd     (reg_input_pwd),
        .digit_cnt     (reg_digit_cnt),
        .stored_pwd    (reg_stored_pwd)
    );

    password_comparator dut_pwd_cmp (
        .input_pwd  (reg_input_pwd),
        .stored_pwd (reg_stored_pwd),
        .is_match   (cmp_is_match)
    );

    // -------------------------------------------------------------------------
    // Pulse counters & scoreboard
    // -------------------------------------------------------------------------
    integer pass_cnt = 0;
    integer fail_cnt = 0;

    integer ah_dig_cnt     = 0;
    integer ah_conf_cnt    = 0;
    integer ah_back_cnt    = 0;
    integer ah_overlap_cnt = 0;
    reg [3:0] ah_last_dig  = 4'hF;

    integer al_dig_cnt     = 0;
    integer al_conf_cnt    = 0;
    integer al_back_cnt    = 0;
    reg [3:0] al_last_dig  = 4'hF;

    always @(posedge clk) begin
        if (ah_digit_pulse) begin
            ah_dig_cnt  = ah_dig_cnt + 1;
            ah_last_dig = ah_digit_val;
        end
        if (ah_confirm_pulse) ah_conf_cnt = ah_conf_cnt + 1;
        if (ah_back_pulse)    ah_back_cnt = ah_back_cnt + 1;
        if (({1'b0, ah_digit_pulse} + {1'b0, ah_confirm_pulse} + {1'b0, ah_back_pulse}) > 2'd1) begin
            ah_overlap_cnt = ah_overlap_cnt + 1;
        end

        if (al_digit_pulse) begin
            al_dig_cnt  = al_dig_cnt + 1;
            al_last_dig = al_digit_val;
        end
        if (al_confirm_pulse) al_conf_cnt = al_conf_cnt + 1;
        if (al_back_pulse)    al_back_cnt = al_back_cnt + 1;
    end

    task check_cond;
        input          cond;
        input [1023:0] msg;
        begin
            if (cond) begin
                pass_cnt = pass_cnt + 1;
                $display("[PASS] %0s", msg);
            end else begin
                fail_cnt = fail_cnt + 1;
                $display("[FAIL] %0s (time=%0t)", msg, $time);
            end
        end
    endtask

    task clear_ah_counters;
        begin
            @(negedge clk);
            ah_dig_cnt     = 0;
            ah_conf_cnt    = 0;
            ah_back_cnt    = 0;
            ah_overlap_cnt = 0;
            ah_last_dig    = 4'hF;
        end
    endtask

    task clear_al_counters;
        begin
            @(negedge clk);
            al_dig_cnt  = 0;
            al_conf_cnt = 0;
            al_back_cnt = 0;
            al_last_dig = 4'hF;
        end
    endtask

    task press_ah_key;
        input integer idx;
        input integer hold_cycles;
        integer c;
        begin
            @(negedge clk);
            ah_key_btn[idx] = 1'b1;
            for (c = 0; c < hold_cycles; c = c + 1) @(posedge clk);
            @(negedge clk);
            ah_key_btn[idx] = 1'b0;
            repeat (DEBOUNCE_CYCLES + 4) @(posedge clk);
        end
    endtask

    task press_al_key;
        input integer idx;
        input integer hold_cycles;
        integer c;
        begin
            @(negedge clk);
            al_key_btn[idx] = 1'b0;
            for (c = 0; c < hold_cycles; c = c + 1) @(posedge clk);
            @(negedge clk);
            al_key_btn[idx] = 1'b1;
            repeat (DEBOUNCE_CYCLES + 4) @(posedge clk);
        end
    endtask

    task pwd_push;
        input [3:0] d;
        begin
            @(negedge clk);
            reg_digit_in   = d;
            reg_push_digit = 1'b1;
            @(posedge clk);
            @(negedge clk);
            reg_push_digit = 1'b0;
        end
    endtask

    task pwd_pop;
        begin
            @(negedge clk);
            reg_pop_digit = 1'b1;
            @(posedge clk);
            @(negedge clk);
            reg_pop_digit = 1'b0;
        end
    endtask

    integer k;

    initial begin
        $display("=== Phase 1 Unit Testbench (tb_input_control) Start ===");

        // ---------------------------------------------------------------------
        // T1: Reset & DIP switch synchronization (Active-High DUT)
        // ---------------------------------------------------------------------
        @(negedge clk);
        ah_rst_sw      = 1'b1;
        ah_mode_chg_sw = 1'b1;
        ah_debug_sw    = 1'b1;
        repeat (4) @(posedge clk);
        #1;
        check_cond(ah_sys_rst === 1'b1,       "T1a: AH sys_rst asserted on rst_sw=1");
        check_cond(ah_mode_chg_sync === 1'b0, "T1b: AH mode_chg_sync cleared during sys_rst");
        check_cond(ah_debug_sync === 1'b0,    "T1c: AH debug_sync cleared during sys_rst");

        @(negedge clk);
        ah_rst_sw = 1'b0;
        repeat (5) @(posedge clk);
        #1;
        check_cond(ah_sys_rst === 1'b0,       "T1d: AH sys_rst released");
        check_cond(ah_mode_chg_sync === 1'b1, "T1e: AH mode_chg_sync tracks DIP_SW1=1");
        check_cond(ah_debug_sync === 1'b1,    "T1f: AH debug_sync tracks DIP_SW2=1");

        @(negedge clk);
        ah_mode_chg_sw = 1'b0;
        ah_debug_sw    = 1'b0;
        repeat (4) @(posedge clk);
        #1;
        check_cond((ah_mode_chg_sync === 1'b0) && (ah_debug_sync === 1'b0),
                   "T1g: AH mode_chg_sync & debug_sync return to 0");

        // ---------------------------------------------------------------------
        // T2: Boundary glitch rejection (DEBOUNCE_CYCLES - 1) & exact accept (DEBOUNCE_CYCLES)
        // ---------------------------------------------------------------------
        clear_ah_counters;
        press_ah_key(0, DEBOUNCE_CYCLES - 1);
        press_ah_key(9, DEBOUNCE_CYCLES - 1);
        press_ah_key(11, DEBOUNCE_CYCLES - 1);
        check_cond((ah_dig_cnt == 0) && (ah_conf_cnt == 0) && (ah_back_cnt == 0),
                   "T2a: Boundary glitch (DEBOUNCE_CYCLES-1) rejected on all key types");

        clear_ah_counters;
        press_ah_key(2, DEBOUNCE_CYCLES); // KEY03 ('3') held exactly DEBOUNCE_CYCLES
        check_cond((ah_dig_cnt == 1) && (ah_last_dig === 4'd3) &&
                   (ah_conf_cnt == 0) && (ah_back_cnt == 0),
                   "T2b: Exact lower boundary (DEBOUNCE_CYCLES) accepted with 1 pulse");

        // ---------------------------------------------------------------------
        // T3: All 12 buttons mapping & exact 1-clock pulse (with long hold)
        // ---------------------------------------------------------------------
        for (k = 0; k < 9; k = k + 1) begin
            clear_ah_counters;
            press_ah_key(k, DEBOUNCE_CYCLES + 10);
            if ((ah_dig_cnt == 1) && (ah_last_dig === (k[3:0] + 4'd1)) &&
                (ah_conf_cnt == 0) && (ah_back_cnt == 0)) begin
                pass_cnt = pass_cnt + 1;
                $display("[PASS] T3_dig%0d: KEY%02d produces 1-clock digit_pulse=%0d", k + 1, k + 1, k + 1);
            end else begin
                fail_cnt = fail_cnt + 1;
                $display("[FAIL] T3_dig%0d: KEY%02d expected cnt=1 val=%0d, got cnt=%0d val=%0d",
                         k + 1, k + 1, k + 1, ah_dig_cnt, ah_last_dig);
            end
        end

        // KEY11 (index 10) -> digit 0
        clear_ah_counters;
        press_ah_key(10, DEBOUNCE_CYCLES + 10);
        check_cond((ah_dig_cnt == 1) && (ah_last_dig === 4'd0) &&
                   (ah_conf_cnt == 0) && (ah_back_cnt == 0),
                   "T3_dig0: KEY11 produces 1-clock digit_pulse with digit_val=0");

        // KEY10 (index 9) -> '*' confirm_pulse
        clear_ah_counters;
        press_ah_key(9, DEBOUNCE_CYCLES + 10);
        check_cond((ah_conf_cnt == 1) && (ah_dig_cnt == 0) && (ah_back_cnt == 0),
                   "T3_star: KEY10 (*) produces 1-clock confirm_pulse");

        // KEY12 (index 11) -> '#' back_pulse
        clear_ah_counters;
        press_ah_key(11, DEBOUNCE_CYCLES + 10);
        check_cond((ah_back_cnt == 1) && (ah_dig_cnt == 0) && (ah_conf_cnt == 0),
                   "T3_hash: KEY12 (#) produces 1-clock back_pulse");

        // ---------------------------------------------------------------------
        // T4: Simultaneous press mutual exclusivity & priority (# > * > digit)
        // ---------------------------------------------------------------------
        clear_ah_counters;
        @(negedge clk);
        ah_key_btn = 12'b1010_0000_0001; // KEY12(#) + KEY10(*) + KEY01(1)
        repeat (DEBOUNCE_CYCLES + 6) @(posedge clk);
        @(negedge clk);
        ah_key_btn = 12'd0;
        repeat (DEBOUNCE_CYCLES + 4) @(posedge clk);
        check_cond((ah_overlap_cnt == 0) && (ah_back_cnt == 1) &&
                   (ah_conf_cnt == 0) && (ah_dig_cnt == 0),
                   "T4a: Simultaneous # + * + 1 emits only back_pulse (no overlap)");

        clear_ah_counters;
        @(negedge clk);
        ah_key_btn = 12'b0010_0000_0010; // KEY10(*) + KEY02(2)
        repeat (DEBOUNCE_CYCLES + 6) @(posedge clk);
        @(negedge clk);
        ah_key_btn = 12'd0;
        repeat (DEBOUNCE_CYCLES + 4) @(posedge clk);
        check_cond((ah_overlap_cnt == 0) && (ah_conf_cnt == 1) &&
                   (ah_dig_cnt == 0) && (ah_back_cnt == 0),
                   "T4b: Simultaneous * + 2 emits only confirm_pulse (no overlap)");

        // ---------------------------------------------------------------------
        // T5: Mid-press reset suppresses pulse even when key is held > DEBOUNCE_CYCLES
        // ---------------------------------------------------------------------
        clear_ah_counters;
        @(negedge clk);
        ah_key_btn[4] = 1'b1; // KEY05 ('5') pressed
        repeat (2) @(posedge clk);
        @(negedge clk);
        ah_rst_sw = 1'b1;     // Assert reset while key stays held continuously
        repeat (DEBOUNCE_CYCLES + 2) @(posedge clk); // Total key hold > DEBOUNCE_CYCLES
        @(negedge clk);
        ah_key_btn[4] = 1'b0; // Release key while reset is still asserted
        repeat (2) @(posedge clk);
        @(negedge clk);
        ah_rst_sw = 1'b0;
        repeat (DEBOUNCE_CYCLES + 4) @(posedge clk);
        check_cond((ah_dig_cnt == 0) && (ah_conf_cnt == 0) && (ah_back_cnt == 0),
                   "T5a: Mid-press reset cleanly suppresses pulse during >DEBOUNCE_CYCLES hold");

        clear_ah_counters;
        press_ah_key(4, DEBOUNCE_CYCLES + 4);
        check_cond((ah_dig_cnt == 1) && (ah_last_dig === 4'd5),
                   "T5b: Subsequent valid press after mid-press reset succeeds cleanly");

        // ---------------------------------------------------------------------
        // T6: Active-Low polarity DUT verification
        // ---------------------------------------------------------------------
        @(negedge clk);
        al_rst_sw      = 1'b0; // Active-Low reset asserted
        al_mode_chg_sw = 1'b0;
        al_debug_sw    = 1'b0;
        repeat (4) @(posedge clk);
        #1;
        check_cond(al_sys_rst === 1'b1, "T6a: AL sys_rst asserted on rst_sw=0");

        @(negedge clk);
        al_rst_sw = 1'b1; // Release Active-Low reset
        repeat (5) @(posedge clk);
        #1;
        check_cond((al_sys_rst === 1'b0) && (al_mode_chg_sync === 1'b1) && (al_debug_sync === 1'b1),
                   "T6b: AL switches normalize to Active-High");

        clear_al_counters;
        press_al_key(6, DEBOUNCE_CYCLES + 6); // KEY07 -> '7'
        press_al_key(9, DEBOUNCE_CYCLES + 6); // KEY10 -> '*'
        press_al_key(11, DEBOUNCE_CYCLES + 6); // KEY12 -> '#'
        check_cond((al_dig_cnt == 1) && (al_last_dig === 4'd7) &&
                   (al_conf_cnt == 1) && (al_back_cnt == 1),
                   "T6c: AL push buttons decode digit 7, *, # cleanly");

        // ---------------------------------------------------------------------
        // T7: password_register & password_comparator full verification
        // ---------------------------------------------------------------------
        @(negedge clk);
        reg_sys_rst = 1'b1;
        repeat (2) @(posedge clk);
        @(negedge clk);
        reg_sys_rst = 1'b0;
        #1;
        check_cond((reg_stored_pwd === 16'h0000) && (reg_input_pwd === 16'h0000) &&
                   (reg_digit_cnt === 3'd0) && (cmp_is_match === 1'b1),
                   "T7a: Reset initializes stored_pwd=0000, input_pwd=0000, digit_cnt=0");

        // Underflow backspace at digit_cnt=0
        pwd_pop;
        #1;
        check_cond((reg_digit_cnt === 3'd0) && (reg_input_pwd === 16'h0000),
                   "T7b: Backspace at digit_cnt=0 safely ignored");

        // Push 1, 2, 3 left-to-right
        pwd_push(4'd1);
        #1;
        check_cond((reg_digit_cnt === 3'd1) && (reg_input_pwd === 16'h1000) && (cmp_is_match === 1'b0),
                   "T7c: Push '1' -> input_pwd=1000, digit_cnt=1, mismatch");

        pwd_push(4'd2);
        pwd_push(4'd3);
        #1;
        check_cond((reg_digit_cnt === 3'd3) && (reg_input_pwd === 16'h1230),
                   "T7d: Push '2','3' -> input_pwd=1230, digit_cnt=3");

        // Reject update_stored when digit_cnt < 4
        @(negedge clk);
        reg_update_stored = 1'b1;
        @(posedge clk);
        @(negedge clk);
        reg_update_stored = 1'b0;
        #1;
        check_cond(reg_stored_pwd === 16'h0000,
                   "T7e: update_stored ignored when digit_cnt < 4");

        // Push 4th digit '4', then attempt 5th digit '9' (must ignore)
        pwd_push(4'd4);
        pwd_push(4'd9);
        #1;
        check_cond((reg_digit_cnt === 3'd4) && (reg_input_pwd === 16'h1234),
                   "T7f: Push '4' completes 1234; 5th digit '9' ignored");

        // Backspace all the way 4 -> 3 -> 2 -> 1 -> 0 (1234 -> 1230 -> 1200 -> 1000 -> 0000)
        pwd_pop;
        #1;
        check_cond((reg_digit_cnt === 3'd3) && (reg_input_pwd === 16'h1230),
                   "T7g: Backspace 4->3 clears 4th digit (1230)");
        pwd_pop;
        #1;
        check_cond((reg_digit_cnt === 3'd2) && (reg_input_pwd === 16'h1200),
                   "T7h: Backspace 3->2 clears 3rd digit (1200)");
        pwd_pop;
        #1;
        check_cond((reg_digit_cnt === 3'd1) && (reg_input_pwd === 16'h1000),
                   "T7i: Backspace 2->1 clears 2nd digit (1000)");
        pwd_pop;
        #1;
        check_cond((reg_digit_cnt === 3'd0) && (reg_input_pwd === 16'h0000),
                   "T7j: Backspace 1->0 clears 1st digit (0000)");

        // Push 1, 2, 7, 8 then commit via simultaneous update_stored + clear_input
        pwd_push(4'd1);
        pwd_push(4'd2);
        pwd_push(4'd7);
        pwd_push(4'd8);
        #1;
        check_cond((reg_digit_cnt === 3'd4) && (reg_input_pwd === 16'h1278),
                   "T7k: Push '1','2','7','8' after full backspace -> 1278");

        @(negedge clk);
        reg_update_stored = 1'b1;
        reg_clear_input   = 1'b1;
        @(posedge clk);
        @(negedge clk);
        reg_update_stored = 1'b0;
        reg_clear_input   = 1'b0;
        #1;
        check_cond((reg_stored_pwd === 16'h1278) && (reg_input_pwd === 16'h0000) &&
                   (reg_digit_cnt === 3'd0) && (cmp_is_match === 1'b0),
                   "T7l: Simultaneous update_stored+clear_input saves 1278 and clears buffer");

        // Re-enter 1278 -> verify comparator match, then standalone clear_input
        pwd_push(4'd1);
        pwd_push(4'd2);
        pwd_push(4'd7);
        pwd_push(4'd8);
        #1;
        check_cond((reg_input_pwd === 16'h1278) && (cmp_is_match === 1'b1),
                   "T7m: Re-entering 1278 matches updated stored_pwd=1278");

        @(negedge clk);
        reg_clear_input = 1'b1;
        @(posedge clk);
        @(negedge clk);
        reg_clear_input = 1'b0;
        #1;
        check_cond((reg_input_pwd === 16'h0000) && (reg_digit_cnt === 3'd0) && (reg_stored_pwd === 16'h1278),
                   "T7n: Standalone clear_input clears input_pwd while preserving stored_pwd");

        // Verify sys_rst restores stored_pwd back to INIT_PASSWORD (16'h0000)
        @(negedge clk);
        reg_sys_rst = 1'b1;
        @(posedge clk);
        @(negedge clk);
        reg_sys_rst = 1'b0;
        #1;
        check_cond((reg_stored_pwd === 16'h0000) && (reg_input_pwd === 16'h0000) && (reg_digit_cnt === 3'd0),
                   "T7o: sys_rst restores stored_pwd back to INIT_PASSWORD (0000)");

        $display("=== Phase 1 Summary: PASS=%0d, FAIL=%0d ===", pass_cnt, fail_cnt);
        if (fail_cnt == 0) begin
            $display("OVERALL RESULT: PASS");
        end else begin
            $display("OVERALL RESULT: FAIL");
        end
        $finish;
    end

endmodule
