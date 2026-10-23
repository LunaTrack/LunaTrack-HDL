module ahb_wrapper(
    input logic clk, nrst, word_valid, ready,
    input u32 word_data,
    input u2 word_sel,
    output logic hreadyout, hready, hsel, hwrite, overflow,
    output logic [1:0] htrans,
    output logic [2:0] hsize, hburst, interrupts,
    output u32 haddr, hwdata,
    output int unsigned channels, word_bytes, ring_words, chunk_words, fifo_capacity, base_addr
);
    packed32_t data32;
    ahb_master_if ahb();
    assign data32 = '{d:word_data, valid:word_valid, sel:word_sel};
    assign ahb.hreadyout = ready;
    assign ahb.hresp = 0;
    assign ahb.hrdata = 0;
    AHB_PIPELINE dut(.nrst(nrst), .clk(clk), .data32(data32), .ahb(ahb),
        .interrupts_out(interrupts), .overflow_out(overflow));
    assign hreadyout = ahb.hreadyout;
    assign hready = ahb.hready;
    assign hsel = ahb.hsel;
    assign hwrite = ahb.hwrite;
    assign htrans = ahb.htrans;
    assign hsize = ahb.hsize;
    assign hburst = ahb.hburst;
    assign haddr = ahb.haddr;
    assign hwdata = ahb.hwdata;
    assign channels = $size(dut.hoffset32);
    assign word_bytes = $bits(data32.d)/8;
    assign ring_words = dut.WORDS_PER_CHANNEL;
    assign chunk_words = dut.WORDS_PER_CHUNK;
    assign fifo_capacity = dut.FIFO_DEPTH;
    assign base_addr = ahb.haddr & ~((1 << $bits(dut.hoffset32_en))*word_bytes-1);
endmodule
