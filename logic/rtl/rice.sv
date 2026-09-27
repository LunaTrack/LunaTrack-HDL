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
    u2 zigzag_sel;
    logic [consts::SQ_SIZE-consts::K-1:0] quotient;
    assign quotient = zigzag[consts::SQ_SIZE-1:consts::K];

    // Separate valid resets from payload FFs; a partial packed-struct reset
    // becomes a costly nonconstant asynchronous load in the AGM frontend.
    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin zigzag_valid <= 0; codeword.valid <= 0; end
        else begin zigzag_valid <= residual.valid; codeword.valid <= zigzag_valid; end

    always_ff @(posedge clk) begin
        zigzag <= (residual.res_q << 1) ^
                  {consts::SQ_SIZE{residual.res_q[consts::SQ_SIZE-1]}};
        zigzag_frame_end <= residual.frame_end;
        zigzag_sel <= residual.sel;
        codeword.frame_end <= zigzag_frame_end;
        codeword.sel <= zigzag_sel;
        if (quotient < Q_THRESH) begin
            codeword.d <= (16'd1 << consts::K) | u16'(zigzag[consts::K-1:0]);
            codeword.length <= size16'(quotient) + size16'(1 + consts::K);
        end else begin
            codeword.d <= u16'(zigzag);
            codeword.length <= 5'd16;
        end
    end
endmodule
