`timescale 1ns / 1ps

// =============================================================================
// Module: text_lcd_ctrl
// Description:
//   HD44780-compatible 16x2 Character Text LCD controller (8-bit write-only)
//   for the HBE-Combo II-DLD board (TLCD_RS, TLCD_RW=0, TLCD_E, TLCD_D[7:0]).
//
//   - Performs standard HD44780 8-bit 2-line initialization sequence:
//       Power-on wait -> 0x38 -> 0x38 -> 0x38 -> 0x0C -> 0x06 -> 0x01
//   - Continuously refreshes Line 1 (DDRAM 0x80) and Line 2 (DDRAM 0xC0)
//     without issuing Clear Display (0x01) during refresh (flicker-free).
//   - Snapshots both 16-char lines at the start of every frame to prevent
//     mid-frame text tearing when FSM state or debug_sync changes.
// =============================================================================
module text_lcd_ctrl #(
    parameter integer LCD_POWER_WAIT_CYCLES = 20_000, // 20 ms at 1 MHz
    parameter integer LCD_LONG_WAIT_CYCLES  = 5_000,  // 5 ms at 1 MHz (init / clear)
    parameter integer LCD_STEP_WAIT_CYCLES  = 200,    // 200 us at 1 MHz (cmd / char)
    parameter integer LCD_E_HALF_CYCLES     = 2       // 2 us setup / E-high / hold at 1 MHz
) (
    input  wire        clk,
    input  wire        sys_rst,
    input  wire [3:0]  state,
    input  wire        mode_chg_sync,
    input  wire        debug_sync,
    input  wire [15:0] stored_pwd,
    input  wire [1:0]  fail_cnt,
    input  wire [3:0]  rem_tens,
    input  wire [3:0]  rem_ones,
    output reg         lcd_rs   = 1'b0,
    output wire        lcd_rw,
    output reg         lcd_e    = 1'b0,
    output reg  [7:0]  lcd_data = 8'h00
);

    // FSM state encoding (must match safe_fsm.v)
    localparam [3:0] STATE_IDLE     = 4'd0;
    localparam [3:0] STATE_INPUT    = 4'd1;
    localparam [3:0] STATE_VERIFY   = 4'd2;
    localparam [3:0] STATE_OPEN     = 4'd3;
    localparam [3:0] STATE_ERROR    = 4'd4;
    localparam [3:0] STATE_ERR_WAIT = 4'd5;
    localparam [3:0] STATE_LOCKOUT  = 4'd6;
    localparam [3:0] STATE_CHG_NEW  = 4'd7;
    localparam [3:0] STATE_CHG_DONE = 4'd8;

    // Sub-FSM phases for HD44780 write timing
    localparam [2:0] PH_PWR_WAIT = 3'd0;
    localparam [2:0] PH_SETUP    = 3'd1;
    localparam [2:0] PH_PULSE    = 3'd2;
    localparam [2:0] PH_HOLD     = 3'd3;
    localparam [2:0] PH_WAIT     = 3'd4;

    localparam [31:0] PWR_LIMIT  = (LCD_POWER_WAIT_CYCLES > 1) ? (LCD_POWER_WAIT_CYCLES - 1) : 32'd0;
    localparam [31:0] LONG_LIMIT = (LCD_LONG_WAIT_CYCLES  > 1) ? (LCD_LONG_WAIT_CYCLES  - 1) : 32'd0;
    localparam [31:0] STEP_LIMIT = (LCD_STEP_WAIT_CYCLES  > 1) ? (LCD_STEP_WAIT_CYCLES  - 1) : 32'd0;
    localparam [31:0] E_LIMIT    = (LCD_E_HALF_CYCLES     > 1) ? (LCD_E_HALF_CYCLES     - 1) : 32'd0;

    // Write-only mode
    assign lcd_rw = 1'b0;

    // ASCII conversion helpers for digits
    wire [7:0] p3_asc = 8'h30 + {4'd0, stored_pwd[15:12]};
    wire [7:0] p2_asc = 8'h30 + {4'd0, stored_pwd[11:8]};
    wire [7:0] p1_asc = 8'h30 + {4'd0, stored_pwd[7:4]};
    wire [7:0] p0_asc = 8'h30 + {4'd0, stored_pwd[3:0]};
    wire [7:0] f_asc  = 8'h30 + {6'd0, fail_cnt};
    wire [7:0] th_asc = 8'h30 + {4'd0, rem_tens};
    wire [7:0] tl_asc = 8'h30 + {4'd0, rem_ones};

    // -------------------------------------------------------------------------
    // 1. Live 16x2 screen composition (combinational, exact 16 chars/line)
    // -------------------------------------------------------------------------
    reg [127:0] line1_live;
    reg [127:0] line2_live;

    always @(*) begin
        line1_live = "ENTER PASSWORD  ";
        line2_live = {"FAIL:", f_asc, "/3  *:OK  "};

        case (state)
            STATE_IDLE,
            STATE_INPUT,
            STATE_VERIFY: begin
                if (mode_chg_sync) begin
                    line1_live = "CHG:OLD PASSWORD";
                end else begin
                    line1_live = "ENTER PASSWORD  ";
                end

                if (debug_sync) begin
                    line2_live = {"FAIL:", f_asc, "/3 P:", p3_asc, p2_asc, p1_asc, p0_asc, " "};
                end else begin
                    line2_live = {"FAIL:", f_asc, "/3  *:OK  "};
                end
            end

            STATE_CHG_NEW: begin
                line1_live = "CHG:NEW PASSWORD";
                if (debug_sync) begin
                    line2_live = {"NEW      P:", p3_asc, p2_asc, p1_asc, p0_asc, " "};
                end else begin
                    line2_live = "*:SAVE   #:BACK ";
                end
            end

            STATE_CHG_DONE: begin
                line1_live = "PWD CHANGED!    ";
                if (debug_sync) begin
                    line2_live = {"NEW PWD: ", p3_asc, p2_asc, p1_asc, p0_asc, "   "};
                end else begin
                    line2_live = "SUCCESS!        ";
                end
            end

            STATE_OPEN: begin
                line1_live = "SAFE OPEN!      ";
                if (debug_sync) begin
                    line2_live = {"T:", th_asc, tl_asc, "s  PWD:", p3_asc, p2_asc, p1_asc, p0_asc, " "};
                end else begin
                    line2_live = {"CLOSE IN: ", th_asc, tl_asc, "s   "};
                end
            end

            STATE_ERROR,
            STATE_ERR_WAIT: begin
                line1_live = "WRONG PASSWORD! ";
                if (debug_sync) begin
                    line2_live = {"FAIL:", f_asc, "/3 P:", p3_asc, p2_asc, p1_asc, p0_asc, " "};
                end else begin
                    line2_live = {"FAIL COUNT: ", f_asc, "/3 "};
                end
            end

            STATE_LOCKOUT: begin
                line1_live = "LOCKED OUT!     ";
                if (debug_sync) begin
                    line2_live = {"W:", th_asc, tl_asc, "s  PWD:", p3_asc, p2_asc, p1_asc, p0_asc, " "};
                end else begin
                    line2_live = {"WAIT TIME: ", th_asc, tl_asc, "s  "};
                end
            end

            default: begin
                line1_live = "ENTER PASSWORD  ";
                line2_live = {"FAIL:", f_asc, "/3  *:OK  "};
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // 2. Frame-buffered text lines & sequence decoder
    //    seq_idx:
    //      0..5   : HD44780 init (0x38, 0x38, 0x38, 0x0C, 0x06, 0x01)
    //      6      : Set DDRAM Line 1 (0x80)  [snapshots line1_buf & line2_buf]
    //      7..22  : Line 1 characters [0..15]
    //      23     : Set DDRAM Line 2 (0xC0)
    //      24..39 : Line 2 characters [0..15] -> wraps back to 6
    // -------------------------------------------------------------------------
    reg [127:0] line1_buf = "ENTER PASSWORD  ";
    reg [127:0] line2_buf = "FAIL:0/3  *:OK  ";

    reg [2:0]   phase   = PH_PWR_WAIT;
    reg [5:0]   seq_idx = 6'd0;
    reg [31:0]  cnt     = 32'd0;

    reg         tx_rs;
    reg [7:0]   tx_data;
    reg         tx_long_wait;

    reg [3:0]   col_idx;
    reg [7:0]   l1_char;
    reg [7:0]   l2_char;

    always @(*) begin
        col_idx = 4'd0;
        if ((seq_idx >= 6'd7) && (seq_idx <= 6'd22)) begin
            col_idx = seq_idx - 6'd7;
        end else if ((seq_idx >= 6'd24) && (seq_idx <= 6'd39)) begin
            col_idx = seq_idx - 6'd24;
        end

        l1_char = 8'h20;
        case (col_idx)
            4'd0:    l1_char = line1_buf[127:120];
            4'd1:    l1_char = line1_buf[119:112];
            4'd2:    l1_char = line1_buf[111:104];
            4'd3:    l1_char = line1_buf[103:96];
            4'd4:    l1_char = line1_buf[95:88];
            4'd5:    l1_char = line1_buf[87:80];
            4'd6:    l1_char = line1_buf[79:72];
            4'd7:    l1_char = line1_buf[71:64];
            4'd8:    l1_char = line1_buf[63:56];
            4'd9:    l1_char = line1_buf[55:48];
            4'd10:   l1_char = line1_buf[47:40];
            4'd11:   l1_char = line1_buf[39:32];
            4'd12:   l1_char = line1_buf[31:24];
            4'd13:   l1_char = line1_buf[23:16];
            4'd14:   l1_char = line1_buf[15:8];
            4'd15:   l1_char = line1_buf[7:0];
            default: l1_char = 8'h20;
        endcase

        l2_char = 8'h20;
        case (col_idx)
            4'd0:    l2_char = line2_buf[127:120];
            4'd1:    l2_char = line2_buf[119:112];
            4'd2:    l2_char = line2_buf[111:104];
            4'd3:    l2_char = line2_buf[103:96];
            4'd4:    l2_char = line2_buf[95:88];
            4'd5:    l2_char = line2_buf[87:80];
            4'd6:    l2_char = line2_buf[79:72];
            4'd7:    l2_char = line2_buf[71:64];
            4'd8:    l2_char = line2_buf[63:56];
            4'd9:    l2_char = line2_buf[55:48];
            4'd10:   l2_char = line2_buf[47:40];
            4'd11:   l2_char = line2_buf[39:32];
            4'd12:   l2_char = line2_buf[31:24];
            4'd13:   l2_char = line2_buf[23:16];
            4'd14:   l2_char = line2_buf[15:8];
            4'd15:   l2_char = line2_buf[7:0];
            default: l2_char = 8'h20;
        endcase
    end

    always @(*) begin
        tx_rs        = 1'b0;
        tx_data      = 8'h38;
        tx_long_wait = 1'b0;

        case (seq_idx)
            6'd0: begin
                // Function Set: 8-bit, 2 lines, 5x8 font (long wait >= 4.1 ms)
                tx_rs        = 1'b0;
                tx_data      = 8'h38;
                tx_long_wait = 1'b1;
            end
            6'd1: begin
                tx_rs   = 1'b0;
                tx_data = 8'h38;
            end
            6'd2: begin
                tx_rs   = 1'b0;
                tx_data = 8'h38;
            end
            6'd3: begin
                // Display ON, Cursor OFF, Blink OFF
                tx_rs   = 1'b0;
                tx_data = 8'h0C;
            end
            6'd4: begin
                // Entry Mode Set: Increment, no shift
                tx_rs   = 1'b0;
                tx_data = 8'h06;
            end
            6'd5: begin
                // Clear Display (long wait >= 1.52 ms)
                tx_rs        = 1'b0;
                tx_data      = 8'h01;
                tx_long_wait = 1'b1;
            end
            6'd6: begin
                // Set DDRAM Address = 0x00 (Line 1, Col 0)
                tx_rs   = 1'b0;
                tx_data = 8'h80;
            end
            6'd23: begin
                // Set DDRAM Address = 0x40 (Line 2, Col 0)
                tx_rs   = 1'b0;
                tx_data = 8'hC0;
            end
            default: begin
                if ((seq_idx >= 6'd7) && (seq_idx <= 6'd22)) begin
                    tx_rs   = 1'b1;
                    tx_data = l1_char;
                end else if ((seq_idx >= 6'd24) && (seq_idx <= 6'd39)) begin
                    tx_rs   = 1'b1;
                    tx_data = l2_char;
                end else begin
                    tx_rs   = 1'b0;
                    tx_data = 8'h80;
                end
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // 3. HD44780 Bus Timing FSM
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (sys_rst) begin
            phase     <= PH_PWR_WAIT;
            seq_idx   <= 6'd0;
            cnt       <= 32'd0;
            lcd_rs    <= 1'b0;
            lcd_e     <= 1'b0;
            lcd_data  <= 8'h00;
            line1_buf <= "ENTER PASSWORD  ";
            line2_buf <= "FAIL:0/3  *:OK  ";
        end else begin
            case (phase)
                PH_PWR_WAIT: begin
                    lcd_e <= 1'b0;
                    if (cnt >= PWR_LIMIT) begin
                        cnt   <= 32'd0;
                        phase <= PH_SETUP;
                    end else begin
                        cnt <= cnt + 32'd1;
                    end
                end

                PH_SETUP: begin
                    // Snapshot both lines cleanly at the start of every refresh frame
                    if ((seq_idx == 6'd6) && (cnt == 32'd0)) begin
                        line1_buf <= line1_live;
                        line2_buf <= line2_live;
                    end
                    lcd_rs   <= tx_rs;
                    lcd_data <= tx_data;
                    lcd_e    <= 1'b0;
                    if (cnt >= E_LIMIT) begin
                        cnt   <= 32'd0;
                        phase <= PH_PULSE;
                    end else begin
                        cnt <= cnt + 32'd1;
                    end
                end

                PH_PULSE: begin
                    lcd_e <= 1'b1;
                    if (cnt >= E_LIMIT) begin
                        cnt   <= 32'd0;
                        phase <= PH_HOLD;
                    end else begin
                        cnt <= cnt + 32'd1;
                    end
                end

                PH_HOLD: begin
                    lcd_e <= 1'b0;
                    if (cnt >= E_LIMIT) begin
                        cnt   <= 32'd0;
                        phase <= PH_WAIT;
                    end else begin
                        cnt <= cnt + 32'd1;
                    end
                end

                PH_WAIT: begin
                    lcd_e <= 1'b0;
                    if (cnt >= (tx_long_wait ? LONG_LIMIT : STEP_LIMIT)) begin
                        cnt   <= 32'd0;
                        phase <= PH_SETUP;
                        if (seq_idx >= 6'd39) begin
                            seq_idx <= 6'd6; // Refresh loop (skip init & clear)
                        end else begin
                            seq_idx <= seq_idx + 6'd1;
                        end
                    end else begin
                        cnt <= cnt + 32'd1;
                    end
                end

                default: begin
                    phase   <= PH_PWR_WAIT;
                    seq_idx <= 6'd0;
                    cnt     <= 32'd0;
                    lcd_e   <= 1'b0;
                end
            endcase
        end
    end

endmodule
