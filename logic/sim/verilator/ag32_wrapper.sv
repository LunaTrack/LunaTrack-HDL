`timescale 1ns/1ps

module ag32_wrapper(
    input logic clk,
    input logic nrst,
    input u32 word_data,
    input logic word_valid,
    input logic [1:0] word_sel,
    output wire hreadyout,
    output wire hready,
    output wire hsel,
    output wire [1:0] htrans,
    output wire [2:0] hsize,
    output wire [2:0] hburst,
    output wire hwrite,
    output wire hresp,
    output wire [31:0] haddr,
    output wire [31:0] hwdata,
    output wire [2:0] interrupts,
    output wire sdk_resetn,
    input int unsigned debug_sram_address,
    output wire [31:0] debug_sram_data,
    output logic overflow,
    output int unsigned channels, word_bytes, ring_words, chunk_words, fifo_capacity, base_addr, sram_words, slave_latency
);
    packed32_t word_in;
    ahb_master_if ahb();
    assign word_in = '{d:word_data, valid:word_valid, sel:word_sel};

    AHB_PIPELINE dut(.nrst(nrst), .clk(clk), .data32(word_in), .ahb(ahb),
        .interrupts_out(interrupts), .overflow_out(overflow));
    assign channels = $size(dut.hoffset32);
    assign word_bytes = $bits(word_in.d)/8;
    assign ring_words = dut.WORDS_PER_CHANNEL;
    assign chunk_words = dut.WORDS_PER_CHUNK;
    assign fifo_capacity = dut.FIFO_DEPTH;
    assign base_addr = ahb.haddr & ~((1 << $bits(dut.hoffset32_en))*word_bytes-1);
    assign sram_words = $size(ag32.sram);
    assign slave_latency = ag32.SLAVE_AHB_LATENCY;

    // The build supplies the SDK's self-contained slave/SRAM prefix. Keep its
    // latency, delayed writes, random SRAM initialization and lane masks intact.
    alta_rv32_top #(.verbose(0)) ag32(
        .sys_clk(clk),
        .slave_ahb_hsel(ahb.hsel),
        .slave_ahb_hready(ahb.hready),
        .slave_ahb_hreadyout(ahb.hreadyout),
        .slave_ahb_htrans(ahb.htrans),
        .slave_ahb_hsize(ahb.hsize),
        .slave_ahb_hburst(ahb.hburst),
        .slave_ahb_hwrite(ahb.hwrite),
        .slave_ahb_haddr(ahb.haddr),
        .slave_ahb_hwdata(ahb.hwdata),
        .slave_ahb_hresp(ahb.hresp),
        .slave_ahb_hrdata(ahb.hrdata),
        .mem_ahb_hready(), .mem_ahb_htrans(),
        .mem_ahb_hsize(), .mem_ahb_hburst(), .mem_ahb_hwrite(),
        .mem_ahb_haddr(), .mem_ahb_hwdata(),
        .mem_ahb_hreadyout(1'b1),
        .mem_ahb_hresp(1'b0),
        .mem_ahb_hrdata(32'd0),
        .gpio0_io_in(8'd0), .gpio0_io_out_data(), .gpio0_io_out_en(),
        .gpio1_io_in(8'd0), .gpio1_io_out_data(), .gpio1_io_out_en(),
        .gpio2_io_in(8'd0), .gpio2_io_out_data(), .gpio2_io_out_en(),
        .gpio3_io_in(8'd0), .gpio3_io_out_data(), .gpio3_io_out_en(),
        .gpio4_io_in(8'd0), .gpio4_io_out_data(), .gpio4_io_out_en(),
        .gpio5_io_in(8'd0), .gpio5_io_out_data(), .gpio5_io_out_en(),
        .gpio6_io_in(8'd0), .gpio6_io_out_data(), .gpio6_io_out_en(),
        .gpio7_io_in(8'd0), .gpio7_io_out_data(), .gpio7_io_out_en(),
        .gpio8_io_in(8'd0), .gpio8_io_out_data(), .gpio8_io_out_en(),
        .gpio9_io_in(8'd0), .gpio9_io_out_data(), .gpio9_io_out_en(),
        .ext_resetn(1'b1), .sys_ctrl_pllReady(1'b1),
        .resetn_out(sdk_resetn),
        .sys_ctrl_clkSource(), .sys_ctrl_hseEnable(), .sys_ctrl_hseBypass(),
        .sys_ctrl_pllEnable(), .sys_ctrl_sleep(), .sys_ctrl_stop(), .sys_ctrl_standby(),
        .dmactive(), .swj_JTAGNSW(), .swj_JTAGSTATE(), .swj_JTAGIR(),
        .ext_int(8'd0), .ext_dma_DMACBREQ(4'd0),
        .ext_dma_DMACLBREQ(4'd0), .ext_dma_DMACSREQ(4'd0),
        .ext_dma_DMACLSREQ(4'd0), .local_int(4'd0),
        .ext_dma_DMACCLR(), .ext_dma_DMACTC(),
        .test_mode(2'd0), .usb0_xcvr_clk(1'b0), .usb0_id(1'b0)
    );

    assign hreadyout = ahb.hreadyout;
    assign hready = ahb.hready;
    assign hsel = ahb.hsel;
    assign htrans = ahb.htrans;
    assign hsize = ahb.hsize;
    assign hburst = ahb.hburst;
    assign hwrite = ahb.hwrite;
    assign hresp = ahb.hresp;
    assign haddr = ahb.haddr;
    assign hwdata = ahb.hwdata;
    // Word index relative to 0x20000000, covering the entire 128 KiB SRAM.
    // This is deliberately read-only; C++ cannot alter the SDK's memory model.
    assign debug_sram_data = ag32.sram[debug_sram_address];
endmodule
