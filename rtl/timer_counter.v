`timescale 1ns / 1ps

module timer_counter #(
    parameter integer SEC_DIVIDER       = 50_000_000,
    parameter [6:0]   OPEN_SEC          = 7'd5,
    parameter [6:0]   LOCKOUT_SEC       = 7'd15,
    parameter integer BLINK_HALF_CYCLES = 12_500_000
) (
    input  wire       clk,
    input  wire       sys_rst,
    input  wire [2:0] state,
    input  wire       inc_fail,
    input  wire       clear_fail,
    input  wire       start_open,
    input  wire       start_lockout,
    output reg  [1:0] fail_cnt,
    output reg  [6:0] rem_sec,
    output wire       open_done,
    output wire       lockout_done,
    output reg        alert_blink,
    output reg        heartbeat
);

    localparam [2:0] STATE_OPEN    = 3'd4;
    localparam [2:0] STATE_LOCKOUT = 3'd6;

    // 32-bit counters match integer parameter width cleanly (unused MSBs optimized by synthesis)
    localparam [31:0] SEC_LIMIT   = (SEC_DIVIDER > 1) ? (SEC_DIVIDER - 1) : 32'd0;
    localparam [31:0] BLINK_LIMIT = (BLINK_HALF_CYCLES > 1) ? (BLINK_HALF_CYCLES - 1) : 32'd0;
    localparam [31:0] HB_LIMIT    = ((SEC_DIVIDER / 2) > 1) ? ((SEC_DIVIDER / 2) - 1) : 32'd0;
    localparam [6:0]  OPEN_LOAD    = (OPEN_SEC > 7'd0) ? OPEN_SEC : 7'd1;
    localparam [6:0]  LOCKOUT_LOAD = (LOCKOUT_SEC > 7'd0) ? LOCKOUT_SEC : 7'd1;

    reg [31:0] subsec_cnt;
    reg [31:0] blink_cnt;
    reg [31:0] hb_cnt;

    // -------------------------------------------------------------------------
    // 1. Consecutive failure counter (saturates at 3)
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (sys_rst) begin
            fail_cnt <= 2'd0;
        end else if (clear_fail) begin
            fail_cnt <= 2'd0;
        end else if (inc_fail) begin
            if (fail_cnt < 2'd3) begin
                fail_cnt <= fail_cnt + 2'd1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 2. Open / Lockout remaining-seconds countdown timer
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (sys_rst) begin
            rem_sec    <= 7'd0;
            subsec_cnt <= 32'd0;
        end else if (start_open) begin
            rem_sec    <= OPEN_LOAD;
            subsec_cnt <= 32'd0;
        end else if (start_lockout) begin
            rem_sec    <= LOCKOUT_LOAD;
            subsec_cnt <= 32'd0;
        end else if ((state == STATE_OPEN) || (state == STATE_LOCKOUT)) begin
            if (rem_sec > 7'd0) begin
                if (subsec_cnt >= SEC_LIMIT) begin
                    subsec_cnt <= 32'd0;
                    rem_sec    <= rem_sec - 7'd1;
                end else begin
                    subsec_cnt <= subsec_cnt + 32'd1;
                end
            end else begin
                subsec_cnt <= 32'd0;
            end
        end else begin
            rem_sec    <= 7'd0;
            subsec_cnt <= 32'd0;
        end
    end

    // Glitch-free expiration flags asserted on the exact final clock of the timer
    assign open_done    = (state == STATE_OPEN)    && (rem_sec == 7'd1) && (subsec_cnt >= SEC_LIMIT);
    assign lockout_done = (state == STATE_LOCKOUT) && (rem_sec == 7'd1) && (subsec_cnt >= SEC_LIMIT);

    // -------------------------------------------------------------------------
    // 3. Lockout warning LED blink generator (active strictly in LOCKOUT)
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (sys_rst) begin
            blink_cnt   <= 32'd0;
            alert_blink <= 1'b0;
        end else if (start_lockout) begin
            // Turn on warning LED immediately upon entering LOCKOUT
            blink_cnt   <= 32'd0;
            alert_blink <= 1'b1;
        end else if ((state == STATE_LOCKOUT) && !lockout_done) begin
            if (blink_cnt >= BLINK_LIMIT) begin
                blink_cnt   <= 32'd0;
                alert_blink <= ~alert_blink;
            end else begin
                blink_cnt <= blink_cnt + 32'd1;
            end
        end else begin
            blink_cnt   <= 32'd0;
            alert_blink <= 1'b0;
        end
    end

    // -------------------------------------------------------------------------
    // 4. 1 Hz heartbeat generator (clock/divider bring-up indicator)
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (sys_rst) begin
            hb_cnt    <= 32'd0;
            heartbeat <= 1'b0;
        end else begin
            if (hb_cnt >= HB_LIMIT) begin
                hb_cnt    <= 32'd0;
                heartbeat <= ~heartbeat;
            end else begin
                hb_cnt <= hb_cnt + 32'd1;
            end
        end
    end

endmodule
