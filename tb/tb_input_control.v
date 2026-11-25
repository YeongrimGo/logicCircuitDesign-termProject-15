`timescale 1ns / 1ps

module tb_input_control;

    localparam integer DEBOUNCE_CYCLES = 4;

    reg clk;

    // Active-High DUT signals (BTN_ACTIVE_LOW = 0, SW_ACTIVE_LOW = 0)
    reg        rst_btn_ah;
    reg        confirm_btn_ah;
    reg  [3:0] sw_ah;
    wire       sys_rst_ah;
    wire [3:0] sw_sync_ah;
    wire       confirm_pulse_ah;

    // Active-Low DUT signals (BTN_ACTIVE_LOW = 1, SW_ACTIVE_LOW = 1)
    reg        rst_btn_al;
    reg        confirm_btn_al;
    reg  [3:0] sw_al;
    wire       sys_rst_al;
    wire [3:0] sw_sync_al;
    wire       confirm_pulse_al;

    integer pass_cnt;
    integer fail_cnt;
    integer pulse_cnt_ah;
    integer pulse_cnt_al;
    integer i;

    input_control #(
        .DEBOUNCE_CYCLES (DEBOUNCE_CYCLES),
        .BTN_ACTIVE_LOW  (1'b0),
        .SW_ACTIVE_LOW   (1'b0)
    ) u_dut_ah (
        .clk           (clk),
        .rst_btn       (rst_btn_ah),
        .confirm_btn   (confirm_btn_ah),
        .sw            (sw_ah),
        .sys_rst       (sys_rst_ah),
        .sw_sync       (sw_sync_ah),
        .confirm_pulse (confirm_pulse_ah)
    );

    input_control #(
        .DEBOUNCE_CYCLES (DEBOUNCE_CYCLES),
        .BTN_ACTIVE_LOW  (1'b1),
        .SW_ACTIVE_LOW   (1'b1)
    ) u_dut_al (
        .clk           (clk),
        .rst_btn       (rst_btn_al),
        .confirm_btn   (confirm_btn_al),
        .sw            (sw_al),
        .sys_rst       (sys_rst_al),
        .sw_sync       (sw_sync_al),
        .confirm_pulse (confirm_pulse_al)
    );

    // 50MHz clock (20ns period)
    initial begin
        clk = 1'b0;
    end
    always #10 clk = ~clk;

    // Count confirm_pulse occurrences on every rising clock edge
    always @(posedge clk) begin
        if (confirm_pulse_ah) begin
            pulse_cnt_ah = pulse_cnt_ah + 1;
        end
        if (confirm_pulse_al) begin
            pulse_cnt_al = pulse_cnt_al + 1;
        end
    end

    task check_cond;
        input         cond;
        input [511:0] msg;
        begin
            if (cond) begin
                pass_cnt = pass_cnt + 1;
                $display("[PASS] %0s (time=%0t)", msg, $time);
            end else begin
                fail_cnt = fail_cnt + 1;
                $display("[FAIL] %0s (time=%0t)", msg, $time);
            end
        end
    endtask

    initial begin
        pass_cnt       = 0;
        fail_cnt       = 0;
        pulse_cnt_ah   = 0;
        pulse_cnt_al   = 0;

        // Assert reset on both DUTs (Active-High: 1, Active-Low: 0)
        rst_btn_ah     = 1'b1;
        confirm_btn_ah = 1'b0;
        sw_ah          = 4'h0;

        rst_btn_al     = 1'b0;
        confirm_btn_al = 1'b1;
        sw_al          = 4'hF;

        repeat (4) @(posedge clk);
        #1;
        check_cond(sys_rst_ah === 1'b1, "T1a: Active-High sys_rst asserted");
        check_cond(sys_rst_al === 1'b1, "T1b: Active-Low sys_rst asserted");

        // Release reset and apply switch values
        @(negedge clk);
        rst_btn_ah = 1'b0;
        rst_btn_al = 1'b1;
        sw_ah      = 4'hA;
        sw_al      = ~4'h5; // Normalized should become 4'h5

        repeat (5) @(posedge clk);
        #1;
        check_cond(sys_rst_ah === 1'b0, "T1c: Active-High sys_rst released");
        check_cond(sys_rst_al === 1'b0, "T1d: Active-Low sys_rst released");
        check_cond(sw_sync_ah === 4'hA, "T1e: Active-High sw_sync == 4'hA");
        check_cond(sw_sync_al === 4'h5, "T1f: Active-Low sw_sync == 4'h5");

        // T2: Short chattering glitches (< DEBOUNCE_CYCLES, including exact boundary DEBOUNCE_CYCLES-1) must be ignored
        pulse_cnt_ah = 0;
        for (i = 0; i < 3; i = i + 1) begin
            @(negedge clk);
            confirm_btn_ah = 1'b1;
            repeat (DEBOUNCE_CYCLES - 1) @(posedge clk);
            @(negedge clk);
            confirm_btn_ah = 1'b0;
            repeat (2) @(posedge clk);
        end
        repeat (4) @(posedge clk);
        #1;
        check_cond(pulse_cnt_ah == 0, "T2: Chatter & boundary glitches ignored");

        // T3: Valid press + long hold must generate exactly 1-clock pulse
        pulse_cnt_ah = 0;
        @(negedge clk);
        confirm_btn_ah = 1'b1;
        repeat (15) @(posedge clk);
        #1;
        check_cond(pulse_cnt_ah == 1, "T3a: Valid press+hold -> 1 pulse");
        check_cond(confirm_pulse_ah === 1'b0, "T3b: No retrigger while held");

        // T4: Release with bounce, then second valid press -> 1 more pulse
        @(negedge clk);
        confirm_btn_ah = 1'b0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        confirm_btn_ah = 1'b1;
        repeat (1) @(posedge clk);
        @(negedge clk);
        confirm_btn_ah = 1'b0;
        repeat (8) @(posedge clk);

        @(negedge clk);
        pulse_cnt_ah   = 0;
        confirm_btn_ah = 1'b1;
        repeat (10) @(posedge clk);
        #1;
        check_cond(pulse_cnt_ah == 1, "T4: Second press after release -> 1");

        @(negedge clk);
        confirm_btn_ah = 1'b0;
        repeat (6) @(posedge clk);

        // T5: Active-Low confirm_btn (0 = pressed) bounce rejection + valid press
        @(negedge clk);
        pulse_cnt_al   = 0;
        confirm_btn_al = 1'b0;
        repeat (DEBOUNCE_CYCLES - 1) @(posedge clk);
        @(negedge clk);
        confirm_btn_al = 1'b1;
        repeat (4) @(posedge clk);
        #1;
        check_cond(pulse_cnt_al == 0, "T5a: Active-Low boundary glitch ignored");

        @(negedge clk);
        confirm_btn_al = 1'b0;
        repeat (15) @(posedge clk);
        #1;
        check_cond(pulse_cnt_al == 1, "T5b: Active-Low press+hold -> 1");

        // T6: Mid-press reset clears sw_sync and confirm_pulse on both DUTs
        @(negedge clk);
        confirm_btn_ah = 1'b1;
        confirm_btn_al = 1'b0;
        rst_btn_ah     = 1'b1;
        rst_btn_al     = 1'b0;
        repeat (4) @(posedge clk);
        #1;
        check_cond((sys_rst_ah === 1'b1) && (sw_sync_ah === 4'h0) && (confirm_pulse_ah === 1'b0),
                   "T6a: Active-High mid-press reset clears outputs");
        check_cond((sys_rst_al === 1'b1) && (sw_sync_al === 4'h0) && (confirm_pulse_al === 1'b0),
                   "T6b: Active-Low mid-press reset clears outputs");

        $display("========================================");
        $display("tb_input_control SUMMARY: PASS=%0d, FAIL=%0d", pass_cnt, fail_cnt);
        $display("========================================");
        $finish;
    end

endmodule
