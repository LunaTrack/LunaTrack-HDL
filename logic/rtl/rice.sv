// DPCM3_PIPELINE has already serialized the residuals. Accept one per clock;
// isolate zig-zag from quotient/escape selection with an actual FF boundary.
module RICE3_PIPELINE(
    input logic nrst,
    input logic clk,
    input res_t residual,
    output var16_t codeword
);
    localparam int Q_THRESH = 16 - consts::SQ_SIZE;

    uquant zigzag;
    boolean zigzag_valid;
    boolean zigzag_frame_end;
    boolean zigzag_frame_bad;
    u2 zigzag_sel;
    
    logic [consts::SQ_SIZE-consts::K-1:0] quotient;
    assign quotient = zigzag[consts::SQ_SIZE-1:consts::K];

    // The terminating one followed by the K low bits of the zigzag. With K=0
    // there are no low bits, and zigzag[K-1:0] would be an invalid range.
    u16 rice_tail;
    generate
        if (consts::K == 0) begin : rice_tail_k0
            assign rice_tail = 16'd1;
        end else begin : rice_tail_k
            assign rice_tail = (16'd1 << consts::K) | u16'(zigzag[consts::K-1:0]);
        end
    endgenerate

    // Delimiter words still to emit, as a right-shifting thermometer: a good
    // frame ends with 3'b011 (0x0000 0x0001), a bad one with 3'b111
    // (0x0000 0x0000 0x0001). The last word is the one emitted at 3'b001.
    logic [2:0] marker_remaining[3];
    logic [2:0] marker_grant;
    wire marker_pending = |marker_grant;
    wire marker_emit = !zigzag_valid && marker_pending;
    wire u2 marker_sel = {marker_grant[2], marker_grant[1]};
    wire marker_last = (marker_grant[0] && !marker_remaining[0][1]) || (marker_grant[1] && !marker_remaining[1][1]) || (marker_grant[2] && !marker_remaining[2][1]);

    // Static priority is independent of metadata on invalid residual cycles.
    assign marker_grant[0] = marker_remaining[0] != 0;
    assign marker_grant[1] = !marker_grant[0] && marker_remaining[1] != 0;
    assign marker_grant[2] = !marker_grant[0] && !marker_grant[1] && marker_remaining[2] != 0;

    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin
            marker_remaining[0] <= 0;
            marker_remaining[1] <= 0;
            marker_remaining[2] <= 0;
        end else if (zigzag_valid && zigzag_frame_end) begin
            unique case (zigzag_sel)
                2'd0: marker_remaining[0] <= {zigzag_frame_bad, 2'b11};
                2'd1: marker_remaining[1] <= {zigzag_frame_bad, 2'b11};
                2'd2: marker_remaining[2] <= {zigzag_frame_bad, 2'b11};
            endcase
        end else if (!zigzag_valid) begin
            // 111 -> 011 -> 001 -> 000, without an arithmetic decrement.
            unique case (1'b1)
                marker_grant[0]: marker_remaining[0] <= {1'b0, marker_remaining[0][2:1]};
                marker_grant[1]: marker_remaining[1] <= {1'b0, marker_remaining[1][2:1]};
                marker_grant[2]: marker_remaining[2] <= {1'b0, marker_remaining[2][2:1]};
            endcase
        end

    // Separate valid resets from payload FFs; a partial packed-struct reset
    // becomes a costly nonconstant asynchronous load in the AGM frontend.
    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin
            zigzag_valid <= 0;
            codeword.valid <= 0;
        end else begin
            zigzag_valid <= residual.valid;
            codeword.valid <= zigzag_valid || marker_pending;
        end

    always_ff @(posedge clk) begin
        zigzag <= (residual.res_q << 1) ^ {consts::SQ_SIZE{residual.res_q[consts::SQ_SIZE-1]}};
        zigzag_frame_end <= residual.frame_end;
        zigzag_frame_bad <= residual.frame_bad;
        zigzag_sel <= residual.sel;

        // Recompute idle payload as before, avoiding a wide hold/enable mux.
        // marker_emit is false for every valid residual.
        if (marker_emit) begin
            codeword.sel <= marker_sel;
            codeword.d <= {15'd0, marker_last};
            codeword.length <= 5'd16;
        end else begin
            codeword.sel <= zigzag_sel;
            if (quotient < Q_THRESH) begin
                codeword.d <= rice_tail;
                codeword.length <= size16'(quotient) + size16'(1 + consts::K);
            end else begin
                codeword.d <= u16'(zigzag);
                codeword.length <= 5'd16;
            end
        end
    end
endmodule
