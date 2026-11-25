`timescale 1ns / 1ps

module display_control #(
    parameter integer SCAN_DIV_CYCLES   = 1_000,  // 1 ms/digit at 1 MHz (125 Hz full 8-digit scan)
    parameter [0:0]   SEG_ACTIVE_LOW    = 1'b0,   // Combo II-DLD: Active-High segment data (1=ON)
    parameter [0:0]   DIGIT_ACTIVE_LOW  = 1'b1,   // Combo II-DLD: Active-Low 8-Array common (0=select)
    parameter [0:0]   DIGIT_ORDER_REV   = 1'b0,   // S0=rightmost(D0) .. S7=leftmost(D7)
    parameter integer PWM_PERIOD_CYCLES = 20_000, // 20 ms (50 Hz) at 1 MHz
    parameter integer PWM_CLOSE_CYCLES  = 700,    // 0.7 ms (0 deg, HiTEC HS-322HD)
    parameter integer PWM_OPEN_CYCLES   = 1_500   // 1.5 ms (90 deg, HiTEC HS-322HD)
) (
    input  wire       clk,
    input  wire       sys_rst,
    input  wire [2:0] state,
    input  wire [1:0] fail_cnt,
    input  wire [6:0] rem_sec,
    input  wire       alert_blink,
    input  wire       heartbeat,
    output reg  [7:0] led,
    output wire [7:0] seg_data, // [0]=A, [1]=B, [2]=C, [3]=D, [4]=E, [5]=F, [6]=G, [7]=DP
    output wire [7:0] seg_sel,  // [0]=S0 .. [7]=S7
    output wire       servo_pwm
);

    // FSM state encoding (must match safe_fsm.v)
    localparam [2:0] STATE_IDLE    = 3'd0;
    localparam [2:0] STATE_INPUT_1 = 3'd1;
    localparam [2:0] STATE_INPUT_2 = 3'd2;
    localparam [2:0] STATE_VERIFY  = 3'd3;
    localparam [2:0] STATE_OPEN    = 3'd4;
    localparam [2:0] STATE_ERROR   = 3'd5;
    localparam [2:0] STATE_LOCKOUT = 3'd6;

    // Internal character codes for 7-Segment decoder
    localparam [4:0] CH_0     = 5'd0;
    localparam [4:0] CH_1     = 5'd1;
    localparam [4:0] CH_2     = 5'd2;
    localparam [4:0] CH_3     = 5'd3;
    localparam [4:0] CH_4     = 5'd4;
    localparam [4:0] CH_5     = 5'd5;
    localparam [4:0] CH_6     = 5'd6;
    localparam [4:0] CH_7     = 5'd7;
    localparam [4:0] CH_8     = 5'd8;
    localparam [4:0] CH_9     = 5'd9;
    localparam [4:0] CH_L     = 5'd10;
    localparam [4:0] CH_O     = 5'd11;
    localparam [4:0] CH_C     = 5'd12;
    localparam [4:0] CH_I     = 5'd13;
    localparam [4:0] CH_n     = 5'd14;
    localparam [4:0] CH_P     = 5'd15;
    localparam [4:0] CH_E     = 5'd16;
    localparam [4:0] CH_r     = 5'd17;
    localparam [4:0] CH_b     = 5'd18;
    localparam [4:0] CH_F     = 5'd19;
    localparam [4:0] CH_BLANK = 5'd20;

    localparam [31:0] SCAN_LIMIT = (SCAN_DIV_CYCLES > 1) ? (SCAN_DIV_CYCLES - 1) : 32'd0;

    reg [31:0] scan_cnt  = 32'd0;
    reg [2:0]  digit_idx = 3'd0;

    reg [6:0]  rem_ones;
    reg [3:0]  tens;
    reg [3:0]  ones;
    reg [4:0]  d7, d6, d5, d4, d3, d2, d1, d0;
    reg [4:0]  cur_char;
    reg [7:0]  seg_raw;

    wire [2:0] phys_idx;
    wire [7:0] digit_onehot;
    wire       open_en;

    // -------------------------------------------------------------------------
    // 1. LED indicator mapping (Active-High on Combo II-DLD)
    // -------------------------------------------------------------------------
    always @(*) begin
        led      = 8'h00;
        led[0]   = (state == STATE_OPEN);
        led[1]   = (state == STATE_LOCKOUT) && alert_blink;
        led[2]   = (state == STATE_INPUT_1);
        led[3]   = (state == STATE_IDLE);
        led[6:4] = state;
        led[7]   = heartbeat;
    end

    // -------------------------------------------------------------------------
    // 2. Division-free BCD conversion for rem_sec (0..99, clamped at 99)
    // -------------------------------------------------------------------------
    always @(*) begin
        rem_ones = 7'd0;
        tens     = 4'd0;
        ones     = 4'd0;
        if (rem_sec >= 7'd100) begin
            tens     = 4'd9;
            rem_ones = 7'd9;
        end else if (rem_sec >= 7'd90) begin
            tens     = 4'd9;
            rem_ones = rem_sec - 7'd90;
        end else if (rem_sec >= 7'd80) begin
            tens     = 4'd8;
            rem_ones = rem_sec - 7'd80;
        end else if (rem_sec >= 7'd70) begin
            tens     = 4'd7;
            rem_ones = rem_sec - 7'd70;
        end else if (rem_sec >= 7'd60) begin
            tens     = 4'd6;
            rem_ones = rem_sec - 7'd60;
        end else if (rem_sec >= 7'd50) begin
            tens     = 4'd5;
            rem_ones = rem_sec - 7'd50;
        end else if (rem_sec >= 7'd40) begin
            tens     = 4'd4;
            rem_ones = rem_sec - 7'd40;
        end else if (rem_sec >= 7'd30) begin
            tens     = 4'd3;
            rem_ones = rem_sec - 7'd30;
        end else if (rem_sec >= 7'd20) begin
            tens     = 4'd2;
            rem_ones = rem_sec - 7'd20;
        end else if (rem_sec >= 7'd10) begin
            tens     = 4'd1;
            rem_ones = rem_sec - 7'd10;
        end else begin
            tens     = 4'd0;
            rem_ones = rem_sec;
        end
        ones = rem_ones[3:0];
    end

    // -------------------------------------------------------------------------
    // 3. 8-Digit display buffer selection (D7=leftmost .. D0=rightmost)
    // -------------------------------------------------------------------------
    always @(*) begin
        d7 = CH_BLANK;
        d6 = CH_BLANK;
        d5 = CH_BLANK;
        d4 = CH_BLANK;
        d3 = CH_BLANK;
        d2 = CH_BLANK;
        d1 = CH_BLANK;
        d0 = CH_BLANK;

        case (state)
            STATE_IDLE: begin
                // L O C _ _ _ F <fail>
                d7 = CH_L;
                d6 = CH_O;
                d5 = CH_C;
                d1 = CH_F;
                d0 = {3'b000, fail_cnt};
            end

            STATE_INPUT_1: begin
                // I n P 1 _ _ F <fail>
                d7 = CH_I;
                d6 = CH_n;
                d5 = CH_P;
                d4 = CH_1;
                d1 = CH_F;
                d0 = {3'b000, fail_cnt};
            end

            STATE_INPUT_2,
            STATE_VERIFY: begin
                // I n P 2 _ _ F <fail>
                d7 = CH_I;
                d6 = CH_n;
                d5 = CH_P;
                d4 = CH_2;
                d1 = CH_F;
                d0 = {3'b000, fail_cnt};
            end

            STATE_OPEN: begin
                // O P E n _ _ <tens><ones>
                d7 = CH_O;
                d6 = CH_P;
                d5 = CH_E;
                d4 = CH_n;
                d1 = {1'b0, tens};
                d0 = {1'b0, ones};
            end

            STATE_ERROR: begin
                // E r r _ _ _ F <fail>
                d7 = CH_E;
                d6 = CH_r;
                d5 = CH_r;
                d1 = CH_F;
                d0 = {3'b000, fail_cnt};
            end

            STATE_LOCKOUT: begin
                // b L O C _ _ <tens><ones>
                d7 = CH_b;
                d6 = CH_L;
                d5 = CH_O;
                d4 = CH_C;
                d1 = {1'b0, tens};
                d0 = {1'b0, ones};
            end

            default: begin
                d7 = CH_BLANK;
                d6 = CH_BLANK;
                d5 = CH_BLANK;
                d4 = CH_BLANK;
                d3 = CH_BLANK;
                d2 = CH_BLANK;
                d1 = CH_BLANK;
                d0 = CH_BLANK;
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // 4. 8-Array 7-Segment multiplexing scanner
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (sys_rst) begin
            scan_cnt  <= 32'd0;
            digit_idx <= 3'd0;
        end else if (scan_cnt >= SCAN_LIMIT) begin
            scan_cnt  <= 32'd0;
            digit_idx <= digit_idx + 3'd1;
        end else begin
            scan_cnt  <= scan_cnt + 32'd1;
        end
    end

    always @(*) begin
        cur_char = CH_BLANK;
        case (digit_idx)
            3'd0:    cur_char = d0;
            3'd1:    cur_char = d1;
            3'd2:    cur_char = d2;
            3'd3:    cur_char = d3;
            3'd4:    cur_char = d4;
            3'd5:    cur_char = d5;
            3'd6:    cur_char = d6;
            3'd7:    cur_char = d7;
            default: cur_char = CH_BLANK;
        endcase
    end

    // Active-High 7-Segment encoder: seg_raw = {DP, G, F, E, D, C, B, A}
    always @(*) begin
        seg_raw = 8'b0000_0000;
        case (cur_char)
            CH_0:     seg_raw = 8'b0011_1111; // A,B,C,D,E,F
            CH_1:     seg_raw = 8'b0000_0110; // B,C
            CH_2:     seg_raw = 8'b0101_1011; // A,B,D,E,G
            CH_3:     seg_raw = 8'b0100_1111; // A,B,C,D,G
            CH_4:     seg_raw = 8'b0110_0110; // B,C,F,G
            CH_5:     seg_raw = 8'b0110_1101; // A,C,D,F,G
            CH_6:     seg_raw = 8'b0111_1101; // A,C,D,E,F,G
            CH_7:     seg_raw = 8'b0000_0111; // A,B,C
            CH_8:     seg_raw = 8'b0111_1111; // A,B,C,D,E,F,G
            CH_9:     seg_raw = 8'b0110_1111; // A,B,C,D,F,G
            CH_L:     seg_raw = 8'b0011_1000; // D,E,F
            CH_O:     seg_raw = 8'b0011_1111; // A,B,C,D,E,F
            CH_C:     seg_raw = 8'b0011_1001; // A,D,E,F
            CH_I:     seg_raw = 8'b0011_0000; // E,F
            CH_n:     seg_raw = 8'b0101_0100; // C,E,G
            CH_P:     seg_raw = 8'b0111_0011; // A,B,E,F,G
            CH_E:     seg_raw = 8'b0111_1001; // A,D,E,F,G
            CH_r:     seg_raw = 8'b0101_0000; // E,G
            CH_b:     seg_raw = 8'b0111_1100; // C,D,E,F,G
            CH_F:     seg_raw = 8'b0111_0001; // A,E,F,G
            CH_BLANK: seg_raw = 8'b0000_0000; // All OFF
            default:  seg_raw = 8'b0000_0000;
        endcase
    end

    assign phys_idx     = DIGIT_ORDER_REV ? (3'd7 - digit_idx) : digit_idx;
    assign digit_onehot = (8'b0000_0001 << phys_idx);

    assign seg_data     = SEG_ACTIVE_LOW   ? ~seg_raw      : seg_raw;
    assign seg_sel      = DIGIT_ACTIVE_LOW ? ~digit_onehot : digit_onehot;

    // -------------------------------------------------------------------------
    // 5. Servo Motor PWM sub-module (open_en = 1 only in OPEN state)
    // -------------------------------------------------------------------------
    assign open_en = (state == STATE_OPEN);

    servo_pwm #(
        .PWM_PERIOD_CYCLES(PWM_PERIOD_CYCLES),
        .PWM_CLOSE_CYCLES (PWM_CLOSE_CYCLES),
        .PWM_OPEN_CYCLES  (PWM_OPEN_CYCLES)
    ) u_servo_pwm (
        .clk    (clk),
        .sys_rst(sys_rst),
        .open_en(open_en),
        .pwm_out(servo_pwm)
    );

endmodule
