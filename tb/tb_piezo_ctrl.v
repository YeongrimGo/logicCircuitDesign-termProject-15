`timescale 1ns / 1ps

// =============================================================================
// Testbench: tb_piezo_ctrl
// Description:
//   Phase 1 unit testbench for piezo_ctrl:
//     T1: Clean silence after reset (no spurious trigger)
//     T2: Digit input tick (push_digit -> C5, 3 units -> silence)
//     T3: Backspace tick (pop_digit -> E4, 3 units -> silence)
//     T4: Unlock Melody 1 (STATE_OPEN -> C4, E4, G4, C5 + rests, 1-shot only)
//     T5: Change Step 1 chime (STATE_CHG_NEW -> E4, G4) &
//         Password Changed Melody 2 (STATE_CHG_DONE -> G4, A4, G4, C5)
//     T6: Wrong-password warning (STATE_ERR_WAIT -> 4x short F4 beeps)
//     T7: Lockout warning (STATE_LOCKOUT -> exact same 4x F4 warning repeated 2x
//         = 8 bursts total with 8-unit inter-group gap, 1-shot only)
//     T8: Preemption (key tick interrupted by STATE_OPEN) & mid-playback reset
// =============================================================================
module tb_piezo_ctrl;

    localparam integer CLK_PERIOD = 20;
    localparam integer UNIT_CYC   = 40;

    // Scaled unique half-period limits (matching 1 MHz / PIEZO_TONE_DIV=50)
    localparam integer H_C4 = 18; // half-period = 19 clocks
    localparam integer H_E4 = 14; // half-period = 15 clocks
    localparam integer H_F4 = 13; // half-period = 14 clocks
    localparam integer H_G4 = 11; // half-period = 12 clocks
    localparam integer H_A4 = 10; // half-period = 11 clocks
    localparam integer H_C5 = 8;  // half-period = 9 clocks

    // FSM states
    localparam [3:0] STATE_IDLE     = 4'd0;
    localparam [3:0] STATE_INPUT    = 4'd1;
    localparam [3:0] STATE_OPEN     = 4'd3;
    localparam [3:0] STATE_ERR_WAIT = 4'd5;
    localparam [3:0] STATE_LOCKOUT  = 4'd6;
    localparam [3:0] STATE_CHG_NEW  = 4'd7;
    localparam [3:0] STATE_CHG_DONE = 4'd8;

    reg        clk        = 1'b0;
    reg        sys_rst    = 1'b0;
    reg  [3:0] state      = STATE_IDLE;
    reg        push_digit = 1'b0;
    reg        pop_digit  = 1'b0;
    wire       piezo;

    always #(CLK_PERIOD / 2) clk = ~clk;

    piezo_ctrl #(
        .PIEZO_UNIT_CYCLES (UNIT_CYC),
        .HALF_C4           (H_C4),
        .HALF_E4           (H_E4),
        .HALF_F4           (H_F4),
        .HALF_G4           (H_G4),
        .HALF_A4           (H_A4),
        .HALF_C5           (H_C5)
    ) dut (
        .clk        (clk),
        .sys_rst    (sys_rst),
        .state      (state),
        .push_digit (push_digit),
        .pop_digit  (pop_digit),
        .piezo      (piezo)
    );

    integer pass_cnt = 0;
    integer fail_tot = 0;

    // -------------------------------------------------------------------------
    // Helpers
    // -------------------------------------------------------------------------
    integer measured_high_w;
    integer measured_toggles;
    integer measured_high_cyc;

    task check_cond;
        input          cond;
        input [1023:0] msg;
        begin
            if (cond) begin
                pass_cnt = pass_cnt + 1;
                $display("[PASS] %0s", msg);
            end else begin
                fail_tot = fail_tot + 1;
                $display("[FAIL] %0s (time=%0t, piezo=%b, cur_snd=%0d, step=%0d, hi_w=%0d, tog=%0d)",
                         msg, $time, piezo, dut.cur_snd, dut.step_idx, measured_high_w, measured_toggles);
            end
        end
    endtask

    // Observe exactly `n_clks` cycles of piezo, recording:
    //   - measured_toggles  : total transitions
    //   - measured_high_cyc : total cycles where piezo == 1
    //   - measured_high_w   : width (in clocks) of the first complete HIGH half-period
    task observe_window;
        input integer n_clks;
        integer i;
        reg prev_p;
        integer cur_hi;
        reg got_first_hi;
        begin
            measured_toggles  = 0;
            measured_high_cyc = 0;
            measured_high_w   = 0;
            prev_p            = piezo;
            cur_hi            = 0;
            got_first_hi      = 1'b0;

            for (i = 0; i < n_clks; i = i + 1) begin
                if (piezo === 1'b1) begin
                    measured_high_cyc = measured_high_cyc + 1;
                    cur_hi            = cur_hi + 1;
                end else begin
                    if ((prev_p === 1'b1) && !got_first_hi) begin
                        measured_high_w = cur_hi;
                        got_first_hi    = 1'b1;
                    end
                    cur_hi = 0;
                end

                if (piezo !== prev_p) begin
                    measured_toggles = measured_toggles + 1;
                end
                prev_p = piezo;

                @(posedge clk);
                #1;
            end
        end
    endtask

    integer b;
    reg     all_bursts_ok;
    reg     all_gaps_silent;

    initial begin
        $display("=== Phase 1 Unit Testbench (tb_piezo_ctrl) Start ===");

        // ---------------------------------------------------------------------
        // T1: Reset & post-reset silence
        // ---------------------------------------------------------------------
        @(negedge clk);
        sys_rst    = 1'b1;
        state      = STATE_IDLE;
        push_digit = 1'b0;
        pop_digit  = 1'b0;
        repeat (3) @(posedge clk);
        @(negedge clk);
        sys_rst = 1'b0;
        @(posedge clk); #1;

        observe_window(2 * UNIT_CYC);
        check_cond((measured_high_cyc == 0) && (measured_toggles == 0) && (piezo === 1'b0),
                   "T1: Complete silence after reset with zero spurious output");

        // ---------------------------------------------------------------------
        // T2: Digit key tick (push_digit -> C5, half-period = H_C5 + 1 = 9, 3 units)
        // ---------------------------------------------------------------------
        @(negedge clk);
        state      = STATE_INPUT;
        push_digit = 1'b1;
        @(posedge clk); #1; // Triggers SND_KEY_DIGIT
        @(negedge clk);
        push_digit = 1'b0;

        observe_window(3 * UNIT_CYC);
        check_cond((measured_high_w == (H_C5 + 1)) && (measured_toggles >= 10),
                   "T2a: Digit key tick emits exact C5 half-period (9 clocks) for 3 units");

        observe_window(2 * UNIT_CYC);
        check_cond((measured_high_cyc == 0) && (piezo === 1'b0),
                   "T2b: Digit key tick returns cleanly to silence after 3 units");

        // ---------------------------------------------------------------------
        // T3: Backspace key tick (pop_digit -> E4, half-period = H_E4 + 1 = 15, 3 units)
        // ---------------------------------------------------------------------
        @(negedge clk);
        pop_digit = 1'b1;
        @(posedge clk); #1;
        @(negedge clk);
        pop_digit = 1'b0;

        observe_window(3 * UNIT_CYC);
        check_cond((measured_high_w == (H_E4 + 1)) && (measured_toggles >= 6),
                   "T3a: Backspace tick emits exact E4 half-period (15 clocks, distinct from C5)");

        observe_window(2 * UNIT_CYC);
        check_cond((measured_high_cyc == 0) && (piezo === 1'b0),
                   "T3b: Backspace tick returns cleanly to silence after 3 units");

        // ---------------------------------------------------------------------
        // T4: Unlock Melody 1 (STATE_OPEN -> C4(5), R(1), E4(5), R(1), G4(5), R(1), C5(12))
        // ---------------------------------------------------------------------
        @(negedge clk);
        state = STATE_OPEN;
        @(posedge clk); #1; // Triggers SND_OPEN

        observe_window(5 * UNIT_CYC);
        check_cond((measured_high_w == (H_C4 + 1)) && (measured_toggles >= 8),
                   "T4a: Melody 1 note 1 is C4 (19 clk half-period, full duration)");
        observe_window(1 * UNIT_CYC);
        check_cond(measured_high_cyc == 0, "T4b: Melody 1 gap 1 is strictly silent");

        observe_window(5 * UNIT_CYC);
        check_cond((measured_high_w == (H_E4 + 1)) && (measured_toggles >= 10),
                   "T4c: Melody 1 note 2 is E4 (15 clk half-period, full duration)");
        observe_window(1 * UNIT_CYC);
        check_cond(measured_high_cyc == 0, "T4d: Melody 1 gap 2 is strictly silent");

        observe_window(5 * UNIT_CYC);
        check_cond((measured_high_w == (H_G4 + 1)) && (measured_toggles >= 12),
                   "T4e: Melody 1 note 3 is G4 (12 clk half-period, full duration)");
        observe_window(1 * UNIT_CYC);
        check_cond(measured_high_cyc == 0, "T4f: Melody 1 gap 3 is strictly silent");

        observe_window(12 * UNIT_CYC);
        check_cond((measured_high_w == (H_C5 + 1)) && (measured_toggles >= 40),
                   "T4g: Melody 1 note 4 is C5 (9 clk half-period, full 12-unit duration)");

        // Hold STATE_OPEN to confirm 1-shot behavior (no re-trigger)
        observe_window(5 * UNIT_CYC);
        check_cond((measured_high_cyc == 0) && (piezo === 1'b0),
                   "T4h: Melody 1 stops cleanly and does not re-trigger while remaining in STATE_OPEN");

        // Re-entry test: STATE_OPEN -> STATE_IDLE -> STATE_OPEN must re-arm Melody 1
        @(negedge clk);
        state = STATE_IDLE;
        @(posedge clk); #1;
        @(negedge clk);
        state = STATE_OPEN;
        @(posedge clk); #1;
        observe_window(5 * UNIT_CYC);
        check_cond((measured_high_w == (H_C4 + 1)) && (measured_toggles >= 8),
                   "T4i: Re-entering STATE_OPEN after IDLE cleanly re-arms Melody 1");

        // ---------------------------------------------------------------------
        // T5: Change Step 1 chime (STATE_CHG_NEW -> E4, G4) &
        //     Password Changed Melody 2 (STATE_CHG_DONE -> G4, A4, G4, C5)
        // ---------------------------------------------------------------------
        @(negedge clk);
        state = STATE_CHG_NEW;
        @(posedge clk); #1;

        observe_window(4 * UNIT_CYC);
        check_cond((measured_high_w == (H_E4 + 1)) && (measured_toggles >= 8),
                   "T5a: CHG_NEW chime note 1 is E4 (full duration)");
        observe_window(1 * UNIT_CYC);
        check_cond(measured_high_cyc == 0, "T5b: CHG_NEW chime gap is silent");
        observe_window(6 * UNIT_CYC);
        check_cond((measured_high_w == (H_G4 + 1)) && (measured_toggles >= 16),
                   "T5c: CHG_NEW chime note 2 is G4 (full duration)");
        observe_window(2 * UNIT_CYC);
        check_cond(measured_high_cyc == 0, "T5d: CHG_NEW chime returns cleanly to silence");

        // Melody 2 (STATE_CHG_DONE)
        @(negedge clk);
        state = STATE_CHG_DONE;
        @(posedge clk); #1;

        observe_window(5 * UNIT_CYC);
        check_cond((measured_high_w == (H_G4 + 1)) && (measured_toggles >= 12),
                   "T5e: Melody 2 note 1 is G4 (full duration)");
        observe_window(1 * UNIT_CYC);
        check_cond(measured_high_cyc == 0, "T5f: Melody 2 gap 1 is silent");

        observe_window(5 * UNIT_CYC);
        check_cond((measured_high_w == (H_A4 + 1)) && (measured_toggles >= 14),
                   "T5g: Melody 2 note 2 is A4 (11 clk half-period, full duration)");
        observe_window(1 * UNIT_CYC);
        check_cond(measured_high_cyc == 0, "T5h: Melody 2 gap 2 is silent");

        observe_window(5 * UNIT_CYC);
        check_cond((measured_high_w == (H_G4 + 1)) && (measured_toggles >= 12),
                   "T5i: Melody 2 note 3 is G4 (full duration)");
        observe_window(1 * UNIT_CYC);
        check_cond(measured_high_cyc == 0, "T5j: Melody 2 gap 3 is silent");

        observe_window(12 * UNIT_CYC);
        check_cond((measured_high_w == (H_C5 + 1)) && (measured_toggles >= 40),
                   "T5k: Melody 2 note 4 is C5 (full 12-unit duration)");
        observe_window(3 * UNIT_CYC);
        check_cond(measured_high_cyc == 0, "T5l: Melody 2 finishes cleanly in silence");

        // ---------------------------------------------------------------------
        // T6: Wrong-password warning (STATE_ERR_WAIT -> 4x F4 beeps, 1 pass)
        // ---------------------------------------------------------------------
        @(negedge clk);
        state = STATE_ERR_WAIT;
        @(posedge clk); #1;

        all_bursts_ok   = 1'b1;
        all_gaps_silent = 1'b1;
        for (b = 0; b < 4; b = b + 1) begin
            observe_window(3 * UNIT_CYC);
            if ((measured_high_w != (H_F4 + 1)) || (measured_toggles < 6)) all_bursts_ok = 1'b0;
            if (b < 3) begin
                observe_window(2 * UNIT_CYC);
                if (measured_high_cyc != 0) all_gaps_silent = 1'b0;
            end
        end
        check_cond(all_bursts_ok && all_gaps_silent,
                   "T6a: Wrong-password warning emits 4x F4 bursts with 2-unit silent gaps");

        observe_window(10 * UNIT_CYC);
        check_cond((measured_high_cyc == 0) && (piezo === 1'b0),
                   "T6b: Wrong-password warning plays strictly 1 pass (no 2nd repeat)");

        // ---------------------------------------------------------------------
        // T7: Lockout warning (STATE_LOCKOUT -> exact same 4x F4 pattern x 2 passes)
        // ---------------------------------------------------------------------
        @(negedge clk);
        state = STATE_LOCKOUT;
        @(posedge clk); #1;

        // Pass 1 (4 bursts of F4)
        all_bursts_ok   = 1'b1;
        all_gaps_silent = 1'b1;
        for (b = 0; b < 4; b = b + 1) begin
            observe_window(3 * UNIT_CYC);
            if ((measured_high_w != (H_F4 + 1)) || (measured_toggles < 6)) all_bursts_ok = 1'b0;
            if (b < 3) begin
                observe_window(2 * UNIT_CYC);
                if (measured_high_cyc != 0) all_gaps_silent = 1'b0;
            end
        end
        check_cond(all_bursts_ok && all_gaps_silent,
                   "T7a: Lockout pass 1 matches wrong-password 4x F4 burst pattern");

        // Inter-pass silent gap (8 units)
        observe_window(8 * UNIT_CYC);
        check_cond(measured_high_cyc == 0,
                   "T7b: Lockout inter-pass pause (8 units) is strictly silent");

        // Pass 2 (4 bursts of F4)
        all_bursts_ok   = 1'b1;
        all_gaps_silent = 1'b1;
        for (b = 0; b < 4; b = b + 1) begin
            observe_window(3 * UNIT_CYC);
            if ((measured_high_w != (H_F4 + 1)) || (measured_toggles < 6)) all_bursts_ok = 1'b0;
            if (b < 3) begin
                observe_window(2 * UNIT_CYC);
                if (measured_high_cyc != 0) all_gaps_silent = 1'b0;
            end
        end
        check_cond(all_bursts_ok && all_gaps_silent,
                   "T7c: Lockout pass 2 repeats identical 4x F4 burst pattern");

        // Verify strict silence afterwards while staying in LOCKOUT
        observe_window(10 * UNIT_CYC);
        check_cond((measured_high_cyc == 0) && (piezo === 1'b0),
                   "T7d: Lockout warning stops cleanly after 2nd pass with no 3rd repeat");

        // ---------------------------------------------------------------------
        // T8: Preemption, simultaneous trigger priority, repeat_rem clear & reset
        // ---------------------------------------------------------------------
        // T8a: Key tick preempted mid-note by STATE_OPEN -> C4 starts immediately
        @(negedge clk);
        state      = STATE_INPUT;
        push_digit = 1'b1;
        @(posedge clk); #1;
        @(negedge clk);
        push_digit = 1'b0;

        observe_window(1 * UNIT_CYC);
        @(negedge clk);
        state = STATE_OPEN;
        @(posedge clk); #1;

        observe_window(5 * UNIT_CYC);
        check_cond((measured_high_w == (H_C4 + 1)) && (measured_toggles >= 8),
                   "T8a: STATE_OPEN immediately preempts ongoing key tick and starts Melody 1 (C4)");

        // T8b: Advance into known piezo==1 window of Note 2 (E4 clocks 15..29), then reset
        observe_window(1 * UNIT_CYC + 20);
        check_cond(piezo === 1'b1,
                   "T8b_pre: piezo is actively HIGH during Note 2 (E4) prior to sys_rst");
        @(negedge clk);
        sys_rst = 1'b1;
        state   = STATE_IDLE;
        @(posedge clk); #1;
        check_cond(piezo === 1'b0,
                   "T8b: sys_rst immediately forces piezo 1->0 mid-melody");

        @(negedge clk);
        sys_rst = 1'b0;
        @(posedge clk); #1;
        observe_window(5 * UNIT_CYC);
        check_cond((measured_high_cyc == 0) && (piezo === 1'b0),
                   "T8c: Remains completely silent after mid-melody reset release");

        // T8d: Simultaneous trigger priority: push_digit + pop_digit -> C5 wins
        @(negedge clk);
        push_digit = 1'b1;
        pop_digit  = 1'b1;
        @(posedge clk); #1;
        @(negedge clk);
        push_digit = 1'b0;
        pop_digit  = 1'b0;
        observe_window(3 * UNIT_CYC);
        check_cond((measured_high_w == (H_C5 + 1)) && (measured_toggles >= 10),
                   "T8d: Simultaneous push_digit & pop_digit gives priority to push_digit (C5)");

        // T8e: Simultaneous trigger priority: STATE_OPEN + push_digit -> Melody 1 (C4) wins
        @(negedge clk);
        state      = STATE_OPEN;
        push_digit = 1'b1;
        @(posedge clk); #1;
        @(negedge clk);
        push_digit = 1'b0;
        observe_window(5 * UNIT_CYC);
        check_cond((measured_high_w == (H_C4 + 1)) && (measured_toggles >= 8),
                   "T8e: Simultaneous STATE_OPEN & push_digit gives priority to Melody 1 (C4)");

        // T8f: Preempting active SND_LOCKOUT (repeat_rem=1) with SND_ERROR clears repeat_rem
        @(negedge clk);
        state = STATE_LOCKOUT;
        @(posedge clk); #1;
        observe_window(2 * UNIT_CYC); // Active inside lockout pass 1 (repeat_rem == 1)
        @(negedge clk);
        state = STATE_ERR_WAIT; // Preempt with 1-pass SND_ERROR
        @(posedge clk); #1;

        observe_window(18 * UNIT_CYC); // 1 pass of SND_ERROR completes cleanly
        observe_window(12 * UNIT_CYC); // Must stay strictly silent (no leaked 2nd pass)
        check_cond((measured_high_cyc == 0) && (piezo === 1'b0),
                   "T8f: Preempting LOCKOUT with ERR_WAIT clears repeat_rem (strictly 1 pass)");

        $display("=== Phase 1 Summary (tb_piezo_ctrl): PASS=%0d, FAIL=%0d ===", pass_cnt, fail_tot);
        if (fail_tot == 0) begin
            $display("OVERALL RESULT: PASS");
        end else begin
            $display("OVERALL RESULT: FAIL");
        end
        $finish;
    end

endmodule
