`timescale 1ps/1ps

module entropy_wrapper(
    input logic clk, nrst, raw_mode,
    input logic signed [31:0] residual_q,
    input logic residual_valid, residual_frame_end,
    input logic [1:0] residual_sel,
    input logic [15:0] raw_data,
    input logic [4:0] raw_length,
    input logic raw_valid, raw_frame_end,
    input logic [1:0] raw_sel,
    output logic [15:0] rice_data, pack_data, packed_data,
    output logic [4:0] rice_length, pack_length,
    output logic rice_valid, rice_frame_end, pack_valid, pack_frame_end,
    output logic packed_valid, packed_frame_end,
    output logic [1:0] rice_sel, pack_sel, packed_sel,
    output logic [31:0] sq_size, rice_k
);
    res_t residual;
    var16_t rice_word, raw_word, pack_input;
    packed16_t packed_out;
    assign residual = {squant'(residual_q), residual_valid, residual_frame_end, residual_sel};
    assign raw_word = {raw_data, raw_length, raw_valid, raw_frame_end, raw_sel};
    assign pack_input = raw_mode ? raw_word : rice_word;
    assign {rice_data, rice_length, rice_valid, rice_frame_end, rice_sel} = rice_word;
    // C++ samples these probes before the rising edge: the packer consumes
    // the previous Rice result, not the result produced at that same edge.
    assign {pack_data, pack_length, pack_valid, pack_frame_end, pack_sel} = pack_input;
    assign {packed_data, packed_valid, packed_frame_end, packed_sel} = packed_out;
    assign sq_size = consts::SQ_SIZE;
    assign rice_k = consts::K;

    RICE3_PIPELINE rice(.nrst(nrst), .clk(clk), .residual(residual), .codeword(rice_word));
    BITPACKER3_PIPELINE packer(.nrst(nrst), .clk(clk), .codeword(pack_input), .packed_out(packed_out));
endmodule
