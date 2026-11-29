`timescale 1ns / 1ps

// =============================================================================
// Module: timer_counter
// Description:
//   - Manages consecutive failure counter (0..3, saturating).
//   - Countdown timer for OPEN (OPEN_SEC), LOCKOUT (LOCKOUT_SEC), and
//     ERR_WAIT / CHG_DONE message screens (MSG_SEC).
//   - Glitch-free expiration flags (open_done, lockout_done, msg_done).
//   - Warning LED blink generator strictly active inside STATE_LOCKOUT.
//   - 1 Hz heartbeat indicator for hardware clock bring-up verification.
// =============================================================================
module timer_counter #(
    parameter integer SEC_DIVIDER       = 1_000_000, // 1 s at 1 MHz
    parameter [6:0]   OPEN_SEC          = 7'd10,     // 10 s unlock duration
    parameter [6:0]   LOCKOUT_SEC       = 7'd15,     // 15 s lockout duration
    parameter [6:0]   MSG_SEC           = 7'd2,      // 2 s error / changed notice
    parameter integer BLINK_HALF_CYCLES = 250_000    // 2 Hz blink at 1 MHz
) (
    input  wire       clk,
    input  wire       sys_rst,
    input  wire [3:0] state,
    input  wire       inc_fail,
    input  wire       clear_fail,
    input  wire       start_open,
    input  wire       start_lockout,
    input  wire       start_msg,
    output reg  [1:0] fail_cnt    = 2'd0,
    output reg  [6:0] rem_sec     = 7'd0,
    output wire       open_done,
    output wire       lockout_done,
    output wire       msg_done,
    output reg        alert_blink = 1'b0,
    output reg        heartbeat   = 1'b0
);

    localparam [3:0] STATE_OPEN     = 4'd3;
    localparam [3:0] STATE_ERR_WAIT = 4'd5;
    localparam [3:0] STATE_LOCKOUT  = 4'd6;
    localparam [3:0] STATE_CHG_DONE = 4'd8;

    localparam [31:0] SEC_LIMIT    = (SEC_DIVIDER > 1) ? (SEC_DIVIDER - 1) : 32'd0;
    localparam [31:0] BLINK_LIMIT  = (BLINK_HALF_CYCLES > 1) ? (BLINK_HALF_CYCLES - 1) : 32'd0;
    localparam [31:0] HB_LIMIT     = ((SEC_DIVIDER / 2) > 1) ? ((SEC_DIVIDER / 2) - 1) : 32'd0;
    localparam [6:0]  OPEN_LOAD    = (OPEN_SEC > 7'd0)    ? OPEN_SEC    : 7'd1;
    localparam [6:0]  LOCKOUT_LOAD = (LOCKOUT_SEC > 7'd0) ? LOCKOUT_SEC : 7'd1;
    localparam [6:0]  MSG_LOAD     = (MSG_SEC > 7'd0)     ? MSG_SEC     : 7'd1;

    reg [31:0] subsec_cnt = 32'd0;
    reg [31:0] blink_cnt  = 32'd0;
    reg [31:0] hb_cnt     = 32'd0;

    wire is_msg_state   = (state == STATE_ERR_WAIT) || (state == STATE_CHG_DONE);
    wire is_timed_state = (state == STATE_OPEN) || (state == STATE_LOCKOUT) || is_msg_state;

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
    // 2. Countdown timer for OPEN / LOCKOUT / ERR_WAIT / CHG_DONE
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
        end else if (start_msg) begin
            rem_sec    <= MSG_LOAD;
            subsec_cnt <= 32'd0;
        end else if (is_timed_state) begin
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

    // Glitch-free expiration flags asserted on the exact final cycle of the timer
    assign open_done    = (state == STATE_OPEN)    && (rem_sec == 7'd1) && (subsec_cnt >= SEC_LIMIT);
    assign lockout_done = (state == STATE_LOCKOUT) && (rem_sec == 7'd1) && (subsec_cnt >= SEC_LIMIT);
    assign msg_done     = is_msg_state             && (rem_sec == 7'd1) && (subsec_cnt >= SEC_LIMIT);

    // -------------------------------------------------------------------------
    // 3. Lockout warning LED blink generator (strictly active inside LOCKOUT)
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (sys_rst) begin
            blink_cnt   <= 32'd0;
            alert_blink <= 1'b0;
        end else if (start_lockout) begin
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
    // 4. 1 Hz heartbeat generator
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
