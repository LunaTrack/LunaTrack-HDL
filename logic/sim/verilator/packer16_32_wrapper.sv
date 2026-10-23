module packer16_32_wrapper(
    input logic clk, nrst, valid,
    input u16 data,
    input u2 sel,
    output logic packed_valid,
    output u32 packed_data,
    output u2 packed_sel,
    output int unsigned half_bits, channels
);
    packed16_t in16;
    packed32_t out32;
    assign in16 = '{d:data, valid:valid, sel:sel};
    assign packed_valid = out32.valid;
    assign packed_data = out32.d;
    assign packed_sel = out32.sel;
    PACKER16_32 dut(.nrst(nrst), .clk(clk), .in16(in16), .out32(out32));
    assign half_bits = $bits(in16.d);
    assign channels = $size(dut.half);
endmodule
