`timescale 1ns / 1ps

module safe_fsm (
    input  wire       clk,
    input  wire       sys_rst,
    input  wire       confirm_pulse,
    input  wire       is_match,
    input  wire [1:0] fail_cnt,
    input  wire       open_done,
    input  wire       lockout_done,
    output reg  [2:0] state,
    output reg        load_upper,
    output reg        load_lower,
    output reg        clear_input,
    output reg        inc_fail,
    output reg        clear_fail,
    output reg        start_open,
    output reg        start_lockout
);

    localparam [2:0] IDLE    = 3'd0;
    localparam [2:0] INPUT_1 = 3'd1;
    localparam [2:0] INPUT_2 = 3'd2;
    localparam [2:0] VERIFY  = 3'd3;
    localparam [2:0] OPEN    = 3'd4;
    localparam [2:0] ERROR   = 3'd5;
    localparam [2:0] LOCKOUT = 3'd6;

    reg [2:0] next_state;

    // State register (synchronous Active-High reset)
    always @(posedge clk) begin
        if (sys_rst) begin
            state <= IDLE;
        end else begin
            state <= next_state;
        end
    end

    // Next-state and control output logic (pure combinational, latch-free)
    always @(*) begin
        next_state    = state;
        load_upper    = 1'b0;
        load_lower    = 1'b0;
        clear_input   = 1'b0;
        inc_fail      = 1'b0;
        clear_fail    = 1'b0;
        start_open    = 1'b0;
        start_lockout = 1'b0;

        case (state)
            IDLE: begin
                if (confirm_pulse) begin
                    load_upper = 1'b1;
                    next_state = INPUT_1;
                end
            end

            INPUT_1: begin
                if (confirm_pulse) begin
                    load_lower = 1'b1;
                    next_state = INPUT_2;
                end
            end

            INPUT_2: begin
                // 1-clock stabilization before evaluating comparator output
                next_state = VERIFY;
            end

            VERIFY: begin
                // is_match is evaluated strictly inside VERIFY
                if (is_match) begin
                    clear_fail = 1'b1;
                    start_open = 1'b1;
                    next_state = OPEN;
                end else begin
                    inc_fail   = 1'b1;
                    next_state = ERROR;
                end
            end

            OPEN: begin
                if (open_done) begin
                    clear_input = 1'b1;
                    next_state  = IDLE;
                end
            end

            ERROR: begin
                // fail_cnt was already incremented on VERIFY -> ERROR clock edge
                clear_input = 1'b1;
                if (fail_cnt >= 2'd3) begin
                    start_lockout = 1'b1;
                    next_state    = LOCKOUT;
                end else begin
                    next_state    = IDLE;
                end
            end

            LOCKOUT: begin
                // All confirm_pulse inputs are completely ignored during LOCKOUT
                if (lockout_done) begin
                    clear_fail  = 1'b1;
                    clear_input = 1'b1;
                    next_state  = IDLE;
                end
            end

            default: begin
                clear_input = 1'b1;
                next_state  = IDLE;
            end
        endcase
    end

endmodule
