`timescale 1ns / 1ps

module servo_pwm #(
    parameter integer PWM_PERIOD_CYCLES = 20_000, // 20 ms (50 Hz) at 1 MHz
    parameter integer PWM_CLOSE_CYCLES  = 700,    // 0.7 ms (0 deg, HiTEC HS-322HD)
    parameter integer PWM_OPEN_CYCLES   = 1_500   // 1.5 ms (90 deg, HiTEC HS-322HD)
) (
    input  wire clk,
    input  wire sys_rst,
    input  wire open_en,
    output reg  pwm_out = 1'b0
);

    localparam [31:0] PERIOD_LIMIT = (PWM_PERIOD_CYCLES > 1) ? (PWM_PERIOD_CYCLES - 1) : 32'd0;
    localparam [31:0] CLOSE_TICKS  = (PWM_CLOSE_CYCLES  > 0) ? PWM_CLOSE_CYCLES        : 32'd0;
    localparam [31:0] OPEN_TICKS   = (PWM_OPEN_CYCLES   > 0) ? PWM_OPEN_CYCLES         : 32'd0;

    reg [31:0] cnt           = 32'd0;
    reg [31:0] pulse_latched = CLOSE_TICKS;

    wire [31:0] req_ticks;
    assign req_ticks = open_en ? OPEN_TICKS : CLOSE_TICKS;

    // Frame-synchronous registered PWM output (prevents mid-frame double-pulse glitches)
    always @(posedge clk) begin
        if (sys_rst) begin
            cnt           <= 32'd0;
            pulse_latched <= CLOSE_TICKS;
            pwm_out       <= 1'b0;
        end else begin
            if (cnt == 32'd0) begin
                pulse_latched <= req_ticks;
                pwm_out       <= (32'd0 < req_ticks);
            end else begin
                pwm_out       <= (cnt < pulse_latched);
            end

            if (cnt >= PERIOD_LIMIT) begin
                cnt <= 32'd0;
            end else begin
                cnt <= cnt + 32'd1;
            end
        end
    end

endmodule
