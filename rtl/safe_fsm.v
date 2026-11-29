`timescale 1ns / 1ps

// =============================================================================
// Module: safe_fsm
// Description:
//   Main FSM controller for the 4-digit keypad electronic safe with 2-step
//   authenticated password change (DIP_SW1).
//
//   States (4-bit encoding):
//     STATE_IDLE     (0): Ready / 0 digits entered (Verify or Change Step 1)
//     STATE_INPUT    (1): Entering 1..4 digits (Verify or Change Step 1)
//     STATE_VERIFY   (2): 1-clock comparison of 4-digit input vs stored_pwd
//     STATE_OPEN     (3): Unlocked (servo open, OPEN_SEC countdown -> IDLE)
//     STATE_ERROR    (4): 1-clock fail_cnt decision (-> LOCKOUT or ERR_WAIT)
//     STATE_ERR_WAIT (5): Wrong password display (MSG_SEC countdown -> IDLE)
//     STATE_LOCKOUT  (6): 3 consecutive fails (LOCKOUT_SEC countdown -> IDLE)
//     STATE_CHG_NEW  (7): Change Step 2 (entering new 4-digit password)
//     STATE_CHG_DONE (8): Password changed confirmation (MSG_SEC -> IDLE)
// =============================================================================
module safe_fsm (
    input  wire       clk,
    input  wire       sys_rst,
    input  wire       mode_chg_sync,  // DIP_SW1: 0=verify, 1=2-step pwd change
    input  wire       digit_pulse,
    input  wire       confirm_pulse,  // '*' (KEY10)
    input  wire       back_pulse,     // '#' (KEY12)
    input  wire [2:0] digit_cnt,      // 0..4 from password_register
    input  wire       is_match,       // 16-bit equality from password_comparator
    input  wire [1:0] fail_cnt,       // 0..3 from timer_counter
    input  wire       open_done,
    input  wire       lockout_done,
    input  wire       msg_done,
    output reg  [3:0] state = 4'd0,
    output reg        push_digit,
    output reg        pop_digit,
    output reg        clear_input,
    output reg        update_stored,
    output reg        inc_fail,
    output reg        clear_fail,
    output reg        start_open,
    output reg        start_lockout,
    output reg        start_msg
);

    localparam [3:0] STATE_IDLE     = 4'd0;
    localparam [3:0] STATE_INPUT    = 4'd1;
    localparam [3:0] STATE_VERIFY   = 4'd2;
    localparam [3:0] STATE_OPEN     = 4'd3;
    localparam [3:0] STATE_ERROR    = 4'd4;
    localparam [3:0] STATE_ERR_WAIT = 4'd5;
    localparam [3:0] STATE_LOCKOUT  = 4'd6;
    localparam [3:0] STATE_CHG_NEW  = 4'd7;
    localparam [3:0] STATE_CHG_DONE = 4'd8;

    reg [3:0] next_state;
    reg       input_for_chg      = 1'b0;
    reg       next_input_for_chg;

    // -------------------------------------------------------------------------
    // State register (synchronous Active-High reset)
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (sys_rst) begin
            state         <= STATE_IDLE;
            input_for_chg <= 1'b0;
        end else begin
            state         <= next_state;
            input_for_chg <= next_input_for_chg;
        end
    end

    // -------------------------------------------------------------------------
    // Next-state & control output logic (pure combinational, latch-free)
    // -------------------------------------------------------------------------
    always @(*) begin
        next_state         = state;
        next_input_for_chg = input_for_chg;
        push_digit         = 1'b0;
        pop_digit          = 1'b0;
        clear_input        = 1'b0;
        update_stored      = 1'b0;
        inc_fail           = 1'b0;
        clear_fail         = 1'b0;
        start_open         = 1'b0;
        start_lockout      = 1'b0;
        start_msg          = 1'b0;

        case (state)
            STATE_IDLE: begin
                next_input_for_chg = mode_chg_sync;
                if (digit_pulse) begin
                    push_digit = 1'b1;
                    next_state = STATE_INPUT;
                end
            end

            STATE_INPUT: begin
                // If user flips DIP_SW1 mid-entry, cancel & clear to avoid mode confusion
                if (mode_chg_sync != input_for_chg) begin
                    clear_input        = 1'b1;
                    next_input_for_chg = mode_chg_sync;
                    next_state         = STATE_IDLE;
                end else if (back_pulse) begin
                    pop_digit = 1'b1;
                    if (digit_cnt <= 3'd1) begin
                        next_state = STATE_IDLE;
                    end
                end else if (confirm_pulse) begin
                    // '*' only triggers verification once all 4 digits are entered
                    if (digit_cnt == 3'd4) begin
                        next_state = STATE_VERIFY;
                    end
                end else if (digit_pulse) begin
                    if (digit_cnt < 3'd4) begin
                        push_digit = 1'b1;
                    end
                end
            end

            STATE_VERIFY: begin
                // Strictly gate is_match inside STATE_VERIFY with digit_cnt == 4
                if (is_match && (digit_cnt == 3'd4)) begin
                    clear_fail  = 1'b1;
                    clear_input = 1'b1;
                    if (input_for_chg) begin
                        if (mode_chg_sync) begin
                            // Step 1 authenticated: enter Step 2 (new password entry)
                            next_state = STATE_CHG_NEW;
                        end else begin
                            // DIP_SW1 turned OFF right at verify: cancel cleanly
                            next_state = STATE_IDLE;
                        end
                    end else begin
                        start_open = 1'b1;
                        next_state = STATE_OPEN;
                    end
                end else begin
                    inc_fail   = 1'b1;
                    next_state = STATE_ERROR;
                end
            end

            STATE_OPEN: begin
                if (open_done) begin
                    clear_input = 1'b1;
                    next_state  = STATE_IDLE;
                end
            end

            STATE_ERROR: begin
                // fail_cnt was incremented on VERIFY -> ERROR clock edge
                clear_input = 1'b1;
                if (fail_cnt >= 2'd3) begin
                    start_lockout = 1'b1;
                    next_state    = STATE_LOCKOUT;
                end else begin
                    start_msg  = 1'b1;
                    next_state = STATE_ERR_WAIT;
                end
            end

            STATE_ERR_WAIT: begin
                // Display "WRONG PASSWORD!" + fail count for MSG_SEC, then return IDLE
                if (msg_done) begin
                    clear_input = 1'b1;
                    next_state  = STATE_IDLE;
                end
            end

            STATE_LOCKOUT: begin
                // Completely ignore all keypad and DIP_SW1 inputs during lockout
                if (lockout_done) begin
                    clear_fail  = 1'b1;
                    clear_input = 1'b1;
                    next_state  = STATE_IDLE;
                end
            end

            STATE_CHG_NEW: begin
                // Step 2 of password change: enter new 4-digit password
                if (!mode_chg_sync) begin
                    // DIP_SW1 turned OFF mid-change: cancel without updating stored_pwd
                    clear_input = 1'b1;
                    next_state  = STATE_IDLE;
                end else if (back_pulse) begin
                    // Backspace stays in CHG_NEW even down to 0 digits
                    if (digit_cnt > 3'd0) begin
                        pop_digit = 1'b1;
                    end
                end else if (confirm_pulse) begin
                    if (digit_cnt == 3'd4) begin
                        update_stored = 1'b1;
                        clear_input   = 1'b1;
                        start_msg     = 1'b1;
                        next_state    = STATE_CHG_DONE;
                    end
                end else if (digit_pulse) begin
                    if (digit_cnt < 3'd4) begin
                        push_digit = 1'b1;
                    end
                end
            end

            STATE_CHG_DONE: begin
                // Display "PWD CHANGED!" for MSG_SEC, then return IDLE
                if (msg_done) begin
                    clear_input = 1'b1;
                    next_state  = STATE_IDLE;
                end
            end

            default: begin
                clear_input        = 1'b1;
                next_input_for_chg = 1'b0;
                next_state         = STATE_IDLE;
            end
        endcase
    end

endmodule
