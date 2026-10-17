// S0 position -> S1 shift 1/2 -> S2 shift 4/8 -> S3 shift 16 -> S4 merge.
// Accept one MSB-first codeword every clock, including the same camera.
// Streams remain continuous across frame ends; partial words are never padded.
// Frame boundaries are carried only by the in-band Rice delimiter.
module BITPACKER3_PIPELINE(
    input logic nrst,
    input logic clk,
    input var16_t codeword,
    output packed16_t packed_out
);
    logic [3:0] stage_valid;
    logic [3:0] bit_pos[3];
    u16 partial[3];

    typedef struct packed {
        u16 d;
        size16 total;
        u2 sel;
    } position_t;

    typedef struct packed {
        u32 bits;
        logic [2:0] shift;
        size16 total;
        u2 sel;
    } shift_t;

    typedef struct packed {
        u32 bits;
        size16 total;
        u2 sel;
    } aligned_t;

    position_t s0;
    shift_t s1, s2;
    aligned_t s3;

    logic [3:0] selected_pos;
    u16 selected_partial;

    always_comb begin
        selected_pos = 0;
        
        unique case (codeword.sel)
            2'd0: selected_pos = bit_pos[0];
            2'd1: selected_pos = bit_pos[1];
            2'd2: selected_pos = bit_pos[2];
        endcase

        selected_partial = 0;

        unique case (s3.sel)
            2'd0: selected_partial = partial[0];
            2'd1: selected_partial = partial[1];
            2'd2: selected_partial = partial[2];
        endcase
    end

    wire [4:0] input_total = {1'b0, selected_pos} + codeword.length;
    wire [15:0] merged = selected_partial | s3.bits[31:16];
    wire [4:0] shift_amount = 5'd0 - s0.total;
    wire word_complete = s3.total[4];

    // Local feedback avoids a camera-selection mux in each accumulator path.
    for (genvar cam = 0; cam < 3; cam++) begin : channels
        always_ff @(posedge clk or negedge nrst)
            if (!nrst) begin
                bit_pos[cam] <= 0;
            end else if (codeword.valid && codeword.sel == u2'(cam)) begin
                bit_pos[cam] <= input_total[3:0];
            end

        always_ff @(posedge clk or negedge nrst)
            if (!nrst) begin
                partial[cam] <= 0;
            end else if (stage_valid[3] && s3.sel == u2'(cam)) begin
                partial[cam] <= word_complete ? s3.bits[15:0] : (partial[cam] | s3.bits[31:16]);
            end
    end

    // Reset controls and persistent state; pipeline payload FFs are unreset.
    always_ff @(posedge clk or negedge nrst)
        if (!nrst) begin
            stage_valid <= 0;
            packed_out.valid <= 0;
        end else begin
            stage_valid <= {stage_valid[2:0], codeword.valid};
            packed_out.valid <= stage_valid[3] && word_complete;
        end

    u32 shift_low, shift_middle;

    always_comb begin
        shift_low = {16'd0, s0.d};
        if (shift_amount[0]) shift_low = shift_low << 1;
        if (shift_amount[1]) shift_low = shift_low << 2;

        shift_middle = s1.bits;
        if (s1.shift[0]) shift_middle = shift_middle << 4;
        if (s1.shift[1]) shift_middle = shift_middle << 8;
    end

    always_ff @(posedge clk) begin
        // S0: only the position adder. Rice zeroes payload bits above length,
        // so no per-bit mask is needed here.
        s0.d <= codeword.d;
        s0.total <= input_total;
        s0.sel <= codeword.sel;

        // S1: five-bit negation and two low shift levels.
        s1.bits <= shift_low;
        s1.shift <= shift_amount[4:2];
        s1.total <= s0.total;
        s1.sel <= s0.sel;

        // S2: two middle shift levels; retain only the high shift control.
        s2.bits <= shift_middle;
        s2.shift <= {2'd0, s1.shift[2]};
        s2.total <= s1.total;
        s2.sel <= s1.sel;

        // S3: the final shift level.
        s3.bits <= s2.shift[0] ? {s2.bits[15:0], 16'd0} : s2.bits;
        s3.total <= s2.total;
        s3.sel <= s2.sel;

        // S4: select and merge; no arithmetic or shifting in the feedback.
        packed_out.d <= merged;
        packed_out.sel <= s3.sel;
    end

`ifndef ALTA_SYN
    // Local guards only; the standalone bench checks stream and state history.
    always_ff @(posedge clk) if (nrst) begin
        if (codeword.valid) begin
            if ((codeword.sel < 3 && codeword.length >= 1 && codeword.length <= 16) !== 1'b1)
                $fatal(1, "BITPACKER3_PIPELINE: invalid input camera or length");
            if ((input_total != 0) !== 1'b1)
                $fatal(1, "BITPACKER3_PIPELINE: invalid total");
        end

        if (stage_valid[3]) begin
            if ((s3.sel < 3 && s3.total != 0) !== 1'b1)
                $fatal(1, "BITPACKER3_PIPELINE: invalid merge metadata");
            if ((s3.bits[15:0] & (16'hffff >> s3.total[3:0])) !== 16'd0)
                $fatal(1, "BITPACKER3_PIPELINE: nonzero unused partial bits");
        end
    end
`endif
endmodule

// Connect directly to DPCM3_PIPELINE.res_out. packed_out feeds PACKER16_32;
// packed_out.sel selects the camera. Consumer must accept every packed_out.valid cycle.
module ENTROPY3_PIPELINE(
    input logic nrst,
    input logic clk,
    input res_t residual,
    output packed16_t packed_out
);
    var16_t codeword;
    RICE3_PIPELINE rice(.nrst(nrst), .clk(clk), .residual(residual), .codeword(codeword));
    BITPACKER3_PIPELINE packer(.nrst(nrst), .clk(clk), .codeword(codeword), .packed_out(packed_out));
endmodule
