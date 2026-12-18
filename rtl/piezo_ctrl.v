`timescale 1ns / 1ps

// =============================================================================
// Module: piezo_ctrl
// Description:
//   Passive PIEZO melody & sound-effect controller for HBE-Combo II-DLD
//   (PIEZO pin Y21, 50% duty square-wave drive).
//
//   Event-driven 1-shot sound patterns (1 unit = PIEZO_UNIT_CYCLES, 20 ms @ 1 MHz):
//     1) SND_OPEN     (STATE_OPEN entry)     : Melody 1  C4-E4-G4-C5 (600 ms)
//     2) SND_CHG_DONE (STATE_CHG_DONE entry) : Melody 2  G4-A4-G4-C5 (600 ms)
//     3) SND_ERROR    (STATE_ERR_WAIT entry) : Warning   4x short F4 beeps (360 ms)
//     4) SND_LOCKOUT  (STATE_LOCKOUT entry)  : Same 4x F4 warning repeated 2x (880 ms)
//     5) SND_CHG_STEP (STATE_CHG_NEW entry)  : Confirm   E4-G4 2-note chime (220 ms)
//     6) SND_KEY_DIGIT (push_digit pulse)    : High tick C5 (60 ms)
//     7) SND_KEY_BACK  (pop_digit pulse)     : Low tick  E4 (60 ms)
//
//   Note half-period formula (6th week guide, Korean octave numbering:
//   4-octave C4 = 523.25 Hz .. 5-octave C5 = 1046.50 Hz, i.e. SPN C5..C6):
//     HALF_TICKS = floor(CLK_FREQ_HZ / (2 * f_note)) - 1
//   When idle or resting, piezo is held strictly at 1'b0.
// =============================================================================
module piezo_ctrl #(
    parameter integer PIEZO_UNIT_CYCLES = 20_000, // 20 ms base unit at 1 MHz
    parameter integer HALF_C4           = 954,    // 523.56 Hz (target 523.25 Hz)
    parameter integer HALF_E4           = 757,    // 659.63 Hz (target 659.26 Hz)
    parameter integer HALF_F4           = 714,    // 699.30 Hz (target 698.46 Hz)
    parameter integer HALF_G4           = 636,    // 784.93 Hz (target 783.99 Hz)
    parameter integer HALF_A4           = 567,    // 880.28 Hz (target 880.00 Hz)
    parameter integer HALF_C5           = 476     // 1048.22 Hz (target 1046.50 Hz)
) (
    input  wire       clk,
    input  wire       sys_rst,
    input  wire [3:0] state,
    input  wire       push_digit,
    input  wire       pop_digit,
    output reg        piezo = 1'b0
);

    // FSM state encoding (must match safe_fsm.v)
    localparam [3:0] STATE_IDLE     = 4'd0;
    localparam [3:0] STATE_OPEN     = 4'd3;
    localparam [3:0] STATE_ERR_WAIT = 4'd5;
    localparam [3:0] STATE_LOCKOUT  = 4'd6;
    localparam [3:0] STATE_CHG_NEW  = 4'd7;
    localparam [3:0] STATE_CHG_DONE = 4'd8;

    // Sound pattern IDs
    localparam [2:0] SND_NONE      = 3'd0;
    localparam [2:0] SND_OPEN      = 3'd1;
    localparam [2:0] SND_CHG_DONE  = 3'd2;
    localparam [2:0] SND_ERROR     = 3'd3;
    localparam [2:0] SND_LOCKOUT   = 3'd4;
    localparam [2:0] SND_CHG_STEP  = 3'd5;
    localparam [2:0] SND_KEY_DIGIT = 3'd6;
    localparam [2:0] SND_KEY_BACK  = 3'd7;

    // Note IDs
    localparam [2:0] NOTE_REST = 3'd0;
    localparam [2:0] NOTE_C4   = 3'd1;
    localparam [2:0] NOTE_E4   = 3'd2;
    localparam [2:0] NOTE_F4   = 3'd3;
    localparam [2:0] NOTE_G4   = 3'd4;
    localparam [2:0] NOTE_A4   = 3'd5;
    localparam [2:0] NOTE_C5   = 3'd6;

    // Safe clamped timing limits
    localparam [31:0] UNIT_LIMIT = (PIEZO_UNIT_CYCLES > 1) ? (PIEZO_UNIT_CYCLES - 1) : 32'd0;
    localparam [31:0] H_C4       = (HALF_C4 >= 1) ? HALF_C4 : 32'd1;
    localparam [31:0] H_E4       = (HALF_E4 >= 1) ? HALF_E4 : 32'd1;
    localparam [31:0] H_F4       = (HALF_F4 >= 1) ? HALF_F4 : 32'd1;
    localparam [31:0] H_G4       = (HALF_G4 >= 1) ? HALF_G4 : 32'd1;
    localparam [31:0] H_A4       = (HALF_A4 >= 1) ? HALF_A4 : 32'd1;
    localparam [31:0] H_C5       = (HALF_C5 >= 1) ? HALF_C5 : 32'd1;

    // State edge-detection & sequencer registers
    reg [3:0]  prev_state = STATE_IDLE;
    reg [2:0]  cur_snd    = SND_NONE;
    reg [2:0]  step_idx   = 3'd0;
    reg        repeat_rem = 1'b0;
    reg [31:0] unit_cnt   = 32'd0;
    reg [3:0]  dur_cnt    = 4'd0;
    reg [31:0] tone_cnt   = 32'd0;

    // Entry edge wires (strictly 1-clock pulses on FSM state entry)
    wire enter_lockout = (state == STATE_LOCKOUT)  && (prev_state != STATE_LOCKOUT);
    wire enter_err     = (state == STATE_ERR_WAIT) && (prev_state != STATE_ERR_WAIT);
    wire enter_open    = (state == STATE_OPEN)     && (prev_state != STATE_OPEN);
    wire enter_chgdone = (state == STATE_CHG_DONE) && (prev_state != STATE_CHG_DONE);
    wire enter_chgnew  = (state == STATE_CHG_NEW)  && (prev_state != STATE_CHG_NEW);

    // Trigger priority encoder
    reg       trig_valid;
    reg [2:0] trig_snd;
    reg       trig_rep;

    always @(*) begin
        trig_valid = 1'b0;
        trig_snd   = SND_NONE;
        trig_rep   = 1'b0;

        if (enter_lockout) begin
            trig_valid = 1'b1;
            trig_snd   = SND_LOCKOUT;
            trig_rep   = 1'b1; // Play 4-beep warning twice
        end else if (enter_err) begin
            trig_valid = 1'b1;
            trig_snd   = SND_ERROR;
            trig_rep   = 1'b0; // Play 4-beep warning once
        end else if (enter_open) begin
            trig_valid = 1'b1;
            trig_snd   = SND_OPEN;
            trig_rep   = 1'b0;
        end else if (enter_chgdone) begin
            trig_valid = 1'b1;
            trig_snd   = SND_CHG_DONE;
            trig_rep   = 1'b0;
        end else if (enter_chgnew) begin
            trig_valid = 1'b1;
            trig_snd   = SND_CHG_STEP;
            trig_rep   = 1'b0;
        end else if (push_digit) begin
            trig_valid = 1'b1;
            trig_snd   = SND_KEY_DIGIT;
            trig_rep   = 1'b0;
        end else if (pop_digit) begin
            trig_valid = 1'b1;
            trig_snd   = SND_KEY_BACK;
            trig_rep   = 1'b0;
        end
    end

    // -------------------------------------------------------------------------
    // Melody / Sound-effect step ROM (pure combinational, latch-free)
    // -------------------------------------------------------------------------
    reg [2:0] step_note;
    reg [3:0] step_dur;
    reg       step_last;
    reg       step_loop;

    always @(*) begin
        step_note = NOTE_REST;
        step_dur  = 4'd1;
        step_last = 1'b1;
        step_loop = 1'b0;

        case (cur_snd)
            SND_OPEN: begin
                // Melody 1: C4 -> E4 -> G4 -> C5 (door-lock unlock arpeggio)
                step_last = 1'b0;
                case (step_idx)
                    3'd0: begin step_note = NOTE_C4;   step_dur = 4'd5; end
                    3'd1: begin step_note = NOTE_REST; step_dur = 4'd1; end
                    3'd2: begin step_note = NOTE_E4;   step_dur = 4'd5; end
                    3'd3: begin step_note = NOTE_REST; step_dur = 4'd1; end
                    3'd4: begin step_note = NOTE_G4;   step_dur = 4'd5; end
                    3'd5: begin step_note = NOTE_REST; step_dur = 4'd1; end
                    3'd6: begin step_note = NOTE_C5;   step_dur = 4'd12; step_last = 1'b1; end
                    default: begin step_note = NOTE_REST; step_dur = 4'd1; step_last = 1'b1; end
                endcase
            end

            SND_CHG_DONE: begin
                // Melody 2: G4 -> A4 -> G4 -> C5 (password saved confirmation)
                step_last = 1'b0;
                case (step_idx)
                    3'd0: begin step_note = NOTE_G4;   step_dur = 4'd5; end
                    3'd1: begin step_note = NOTE_REST; step_dur = 4'd1; end
                    3'd2: begin step_note = NOTE_A4;   step_dur = 4'd5; end
                    3'd3: begin step_note = NOTE_REST; step_dur = 4'd1; end
                    3'd4: begin step_note = NOTE_G4;   step_dur = 4'd5; end
                    3'd5: begin step_note = NOTE_REST; step_dur = 4'd1; end
                    3'd6: begin step_note = NOTE_C5;   step_dur = 4'd12; step_last = 1'b1; end
                    default: begin step_note = NOTE_REST; step_dur = 4'd1; step_last = 1'b1; end
                endcase
            end

            SND_ERROR,
            SND_LOCKOUT: begin
                // Shared 4-beep short warning ("ti-ti-ti-ti"):
                //   SND_ERROR   (repeat_rem=0) -> plays once  (steps 0..6)
                //   SND_LOCKOUT (repeat_rem=1) -> plays twice (steps 0..7 -> loop -> 0..6)
                step_last = 1'b0;
                case (step_idx)
                    3'd0: begin step_note = NOTE_F4;   step_dur = 4'd3; end
                    3'd1: begin step_note = NOTE_REST; step_dur = 4'd2; end
                    3'd2: begin step_note = NOTE_F4;   step_dur = 4'd3; end
                    3'd3: begin step_note = NOTE_REST; step_dur = 4'd2; end
                    3'd4: begin step_note = NOTE_F4;   step_dur = 4'd3; end
                    3'd5: begin step_note = NOTE_REST; step_dur = 4'd2; end
                    3'd6: begin
                        step_note = NOTE_F4;
                        step_dur  = 4'd3;
                        step_last = ~repeat_rem;
                    end
                    3'd7: begin
                        step_note = NOTE_REST;
                        step_dur  = 4'd8;
                        step_loop = 1'b1;
                    end
                    default: begin step_note = NOTE_REST; step_dur = 4'd1; step_last = 1'b1; end
                endcase
            end

            SND_CHG_STEP: begin
                // Short 2-note chime confirming old password verified (entering CHG_NEW)
                step_last = 1'b0;
                case (step_idx)
                    3'd0: begin step_note = NOTE_E4;   step_dur = 4'd4; end
                    3'd1: begin step_note = NOTE_REST; step_dur = 4'd1; end
                    3'd2: begin step_note = NOTE_G4;   step_dur = 4'd6; step_last = 1'b1; end
                    default: begin step_note = NOTE_REST; step_dur = 4'd1; step_last = 1'b1; end
                endcase
            end

            SND_KEY_DIGIT: begin
                // Short high key-press tick (60 ms)
                step_note = NOTE_C5;
                step_dur  = 4'd3;
                step_last = 1'b1;
            end

            SND_KEY_BACK: begin
                // Short low backspace tick (60 ms)
                step_note = NOTE_E4;
                step_dur  = 4'd3;
                step_last = 1'b1;
            end

            default: begin
                step_note = NOTE_REST;
                step_dur  = 4'd1;
                step_last = 1'b1;
            end
        endcase
    end

    // Note ID -> half-period tick lookup
    reg [31:0] tone_half_limit;
    always @(*) begin
        tone_half_limit = H_C4;
        case (step_note)
            NOTE_C4: tone_half_limit = H_C4;
            NOTE_E4: tone_half_limit = H_E4;
            NOTE_F4: tone_half_limit = H_F4;
            NOTE_G4: tone_half_limit = H_G4;
            NOTE_A4: tone_half_limit = H_A4;
            NOTE_C5: tone_half_limit = H_C5;
            default: tone_half_limit = H_C4;
        endcase
    end

    wire step_advance = (cur_snd != SND_NONE) &&
                        (unit_cnt >= UNIT_LIMIT) &&
                        (({1'b0, dur_cnt} + 5'd1) >= {1'b0, step_dur});

    // -------------------------------------------------------------------------
    // Sequencer & 50%-duty square-wave tone generator
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (sys_rst) begin
            prev_state <= STATE_IDLE;
            cur_snd    <= SND_NONE;
            step_idx   <= 3'd0;
            repeat_rem <= 1'b0;
            unit_cnt   <= 32'd0;
            dur_cnt    <= 4'd0;
            tone_cnt   <= 32'd0;
            piezo      <= 1'b0;
        end else begin
            prev_state <= state;

            if (trig_valid) begin
                // New event immediately starts/preempts current sound cleanly
                cur_snd    <= trig_snd;
                step_idx   <= 3'd0;
                repeat_rem <= trig_rep;
                unit_cnt   <= 32'd0;
                dur_cnt    <= 4'd0;
                tone_cnt   <= 32'd0;
                piezo      <= 1'b0;
            end else if (cur_snd != SND_NONE) begin
                // 1) Duration / step progression
                if (unit_cnt >= UNIT_LIMIT) begin
                    unit_cnt <= 32'd0;
                    if (({1'b0, dur_cnt} + 5'd1) >= {1'b0, step_dur}) begin
                        dur_cnt <= 4'd0;
                        if (step_last) begin
                            cur_snd    <= SND_NONE;
                            step_idx   <= 3'd0;
                            repeat_rem <= 1'b0;
                        end else if (step_loop) begin
                            step_idx   <= 3'd0;
                            repeat_rem <= 1'b0;
                        end else begin
                            step_idx <= step_idx + 3'd1;
                        end
                    end else begin
                        dur_cnt <= dur_cnt + 4'd1;
                    end
                end else begin
                    unit_cnt <= unit_cnt + 32'd1;
                end

                // 2) Square-wave tone toggle (forced 0 on REST or step boundary)
                if (step_advance || (step_note == NOTE_REST)) begin
                    tone_cnt <= 32'd0;
                    piezo    <= 1'b0;
                end else if (tone_cnt >= tone_half_limit) begin
                    tone_cnt <= 32'd0;
                    piezo    <= ~piezo;
                end else begin
                    tone_cnt <= tone_cnt + 32'd1;
                end
            end else begin
                unit_cnt <= 32'd0;
                dur_cnt  <= 4'd0;
                tone_cnt <= 32'd0;
                piezo    <= 1'b0;
            end
        end
    end

endmodule
