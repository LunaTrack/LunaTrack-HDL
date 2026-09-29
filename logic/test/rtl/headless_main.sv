module HEADLESS_MAIN(
    input              sys_clock,
    input              resetn,
    input              cam_stabilized,
    output logic       cambuf_int0_in,
    output logic       cambuf_int1_in,
    output logic       cambuf_int2_in,
    output logic       cam_frame_end0_in,
    output logic       cam_frame_end1_in,
    output logic       cam_frame_end2_in,
    output logic       slave_ahb_hsel,
    output logic       slave_ahb_hready,
    output logic [1:0] slave_ahb_htrans,
    output logic [2:0] slave_ahb_hsize,
    output logic [2:0] slave_ahb_hburst,
    output logic       slave_ahb_hwrite,
    output logic [31:0] slave_ahb_haddr,
    output logic [31:0] slave_ahb_hwdata,
    input              slave_ahb_hresp,
    input       [31:0] slave_ahb_hrdata
);
    ahb_master_if ahb();
    packed16_t word_in;
    logic [2:0] chunk_events;
    logic [2:0] frame_events;

    // The headless SRAM probe uses the normal board SRAM window in a
    // zero-wait configuration. Keeping this test-only target always ready
    // removes the MCU AHB backpressure feedback path from the diagnostic
    // image; production transport retains the real HREADYOUT input.
    assign ahb.hreadyout = 1'b1;
    assign ahb.hresp = slave_ahb_hresp;
    assign ahb.hrdata = slave_ahb_hrdata;
    assign slave_ahb_hsel = ahb.hsel;
    assign slave_ahb_hready = ahb.hready;
    assign slave_ahb_htrans = ahb.htrans;
    assign slave_ahb_hsize = ahb.hsize;
    assign slave_ahb_hburst = ahb.hburst;
    assign slave_ahb_hwrite = ahb.hwrite;
    assign slave_ahb_haddr = ahb.haddr;
    assign slave_ahb_hwdata = ahb.hwdata;
    assign cambuf_int0_in = chunk_events[0];
    assign cambuf_int1_in = chunk_events[1];
    assign cambuf_int2_in = chunk_events[2];
    assign cam_frame_end0_in = frame_events[0];
    assign cam_frame_end1_in = frame_events[1];
    assign cam_frame_end2_in = frame_events[2];

    LFSR_TEST_PRODUCER producer(
        .SYSCLK(sys_clock),
        .nRST(resetn),
        .cam_stabilized(cam_stabilized),
        .word_out(word_in)
    );

    AHB_MEM16_PIPELINE #(
        .CHUNK_BYTES(1400),
        .CHUNK_COUNT(15)
    ) ahb_pipeline(
        .nRST(resetn),
        .SYSCLK(sys_clock),
        .word_in(word_in),
        .ahb(ahb),
        .interrupts_out(chunk_events),
        .frame_end_out(frame_events)
    );
endmodule
