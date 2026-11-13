module entropy_wrapper(
    input logic clk, nrst, raw_mode,
    input int signed residual_q,
    input logic residual_valid, residual_frame_end, residual_frame_bad,
    input u2 residual_sel,
    input u16 raw_data,
    input size16 raw_length,
    input logic raw_valid,
    input u2 raw_sel,
    output u16 rice_data, packed_data,
    output size16 rice_length,
    output logic rice_valid, packed_valid,
    output u2 rice_sel, packed_sel,
    output int unsigned sq_size, rice_k, word_bits, channels
);
    res_t residual;
    var16_t rice_word, raw_word, pack_input;
    packed16_t packed_out;
    assign residual = '{res_q:squant'(residual_q), valid:residual_valid,
                        frame_end:residual_frame_end, frame_bad:residual_frame_bad, sel:residual_sel};
    assign raw_word = '{d:raw_data, length:raw_length, valid:raw_valid, sel:raw_sel};
    assign pack_input = raw_mode ? raw_word : rice_word;
    assign rice_data = rice_word.d;
    assign rice_length = rice_word.length;
    assign rice_valid = rice_word.valid;
    assign rice_sel = rice_word.sel;
    assign packed_data = packed_out.d;
    assign packed_valid = packed_out.valid;
    assign packed_sel = packed_out.sel;
    assign sq_size = consts::SQ_SIZE;
    assign rice_k = consts::K;
    assign word_bits = $bits(packed_out.d);
    assign channels = $size(packer.bit_pos);
    RICE3_PIPELINE rice(.nrst(nrst), .clk(clk), .residual(residual), .codeword(rice_word));
    BITPACKER3_PIPELINE packer(.nrst(nrst), .clk(clk), .codeword(pack_input), .packed_out(packed_out));
endmodule
