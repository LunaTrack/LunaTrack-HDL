module MAIN(
    // sadly this long thing needs to be here
    // main is verilog 2005. not systemverilog. cant use interfaces
    inout              dvp0_d0,
    inout              dvp0_d1,
    inout              dvp0_d2,
    inout              dvp0_d3,
    inout              dvp0_d4,
    inout              dvp0_d5,
    inout              dvp0_d6,
    inout              dvp0_d7,
    inout              dvp0_hsync,
    inout              dvp0_pclk,
    inout              dvp0_vsync,
    inout              dvp0_xclk,
    inout              dvp1_d0,
    inout              dvp1_d1,
    inout              dvp1_d2,
    inout              dvp1_d3,
    inout              dvp1_d4,
    inout              dvp1_d5,
    inout              dvp1_d6,
    inout              dvp1_d7,
    inout              dvp1_hsync,
    inout              dvp1_pclk,
    inout              dvp1_vsync,
    inout              dvp1_xclk,
    inout              dvp2_d0,
    inout              dvp2_d1,
    inout              dvp2_d2,
    inout              dvp2_d3,
    inout              dvp2_d4,
    inout              dvp2_d5,
    inout              dvp2_d6,
    inout              dvp2_d7,
    inout              dvp2_hsync,
    inout              dvp2_pclk,
    inout              dvp2_vsync,
    inout              dvp2_xclk,
    inout              parlio_clk,
    inout              parlio_d0,
    inout              parlio_d1,
    inout              parlio_d2,
    inout              parlio_d3,
    inout              parlio_d4,
    inout              parlio_d5,
    inout              parlio_d6,
    inout              parlio_d7,
    inout              parlio_valid,
    input              cam_stabilized_out_data,
    input              cam_stabilized_out_en,
    output tri0        cambuf_int0_in,
    output tri0        cambuf_int1_in,
    output tri0        cambuf_int2_in,
    output tri0        cam_frame_end0_in,
    output tri0        cam_frame_end1_in,
    output tri0        cam_frame_end2_in,

    input              sys_clock,
    input              bus_clock,
    input              resetn,
    output tri0        slave_ahb_hsel,
    output tri1        slave_ahb_hready,
    input              slave_ahb_hreadyout,
    output tri0 [1:0]  slave_ahb_htrans,
    output tri0 [2:0]  slave_ahb_hsize,
    output tri0 [2:0]  slave_ahb_hburst,
    output tri0        slave_ahb_hwrite,
    output tri0 [31:0] slave_ahb_haddr,
    output tri0 [31:0] slave_ahb_hwdata,
    input              slave_ahb_hresp,
    input       [31:0] slave_ahb_hrdata
);
    ahb_master_if ahb();

    assign ahb.hreadyout = slave_ahb_hreadyout;
    assign ahb.hresp     = slave_ahb_hresp;
    assign ahb.hrdata    = slave_ahb_hrdata;
    assign slave_ahb_hsel   = ahb.hsel;
    assign slave_ahb_hready = ahb.hready;
    assign slave_ahb_htrans = ahb.htrans;
    assign slave_ahb_hsize  = ahb.hsize;
    assign slave_ahb_hburst = ahb.hburst;
    assign slave_ahb_hwrite = ahb.hwrite;
    assign slave_ahb_haddr  = ahb.haddr;
    assign slave_ahb_hwdata = ahb.hwdata;

    dvp_if dvp0();

	assign dvp0.D = { dvp0_d7, dvp0_d6, dvp0_d5, dvp0_d4, dvp0_d3, dvp0_d2, dvp0_d1, dvp0_d0 };
	assign dvp0.PCLK = dvp0_pclk;
	assign dvp0.VSYNC = dvp0_vsync;
	assign dvp0.HSYNC = dvp0_hsync;

    dvp_if dvp1();

	assign dvp1.D = { dvp1_d7, dvp1_d6, dvp1_d5, dvp1_d4, dvp1_d3, dvp1_d2, dvp1_d1, dvp1_d0 };
	assign dvp1.PCLK = dvp1_pclk;
	assign dvp1.VSYNC = dvp1_vsync;
	assign dvp1.HSYNC = dvp1_hsync;

    dvp_if dvp2();

	assign dvp2.D = { dvp2_d7, dvp2_d6, dvp2_d5, dvp2_d4, dvp2_d3, dvp2_d2, dvp2_d1, dvp2_d0 };
	assign dvp2.PCLK = dvp2_pclk;
	assign dvp2.VSYNC = dvp2_vsync;
	assign dvp2.HSYNC = dvp2_hsync;

    // Fully domain-separated M9K experiment:
    //   M9K1: cam2 line buffer (A)
    //   M9K2: cam0/cam1 line buffers (A/B)
    //   M9K3: cam2 AHB FIFO (A)
    //   M9K4: cam0/cam1 AHB FIFOs (A/B)
    // This avoids forcing one physical M9K to serve both the BUSCLK DPCM
    // logic and the SYSCLK AHB logic for any camera.
    tdp16_port_if linebufs[3]();
    tdp18_port_if dmafifos[3]();

    TDP16x256_SINGLE_N M9K1_CAM2_LINEBUF(
        .clk(bus_clock),
        .port(linebufs[2])
    );

    TDP16x256x2_NN M9K2_CAM01_LINEBUF(
        .clk_a(bus_clock),
        .port_a(linebufs[0]),
        .clk_b(bus_clock),
        .port_b(linebufs[1])
    );

    TDP18x256_SINGLE_R M9K3_CAM2_FIFO(
        .clk(sys_clock),
        .port(dmafifos[2])
    );

    TDP18x256x2_RR M9K4_CAM01_FIFO(
        .clk_a(sys_clock),
        .port_a(dmafifos[0]),
        .clk_b(sys_clock),
        .port_b(dmafifos[1])
    );

    u16 bitpack_outs[3];
    boolean bitpack_valids[3];
    boolean bitpack_frame_ends[3];

    boolean cam_stabilized;
    
    assign cam_stabilized = cam_stabilized_out_data & cam_stabilized_out_en;

    CAM_PIPELINE cam0(
        .nRST(resetn),
        .BUSCLK(bus_clock),
        .cam_stabilized(cam_stabilized),
        .bitpack_out(bitpack_outs[0]),
        .bitpack_frame_end(bitpack_frame_ends[0]),
        .bitpack_valid(bitpack_valids[0]),
        .dvp(dvp0),
        .linebuf(linebufs[0])
    );

    CAM_PIPELINE cam1(
        .nRST(resetn),
        .BUSCLK(bus_clock),
        .cam_stabilized(cam_stabilized),
        .bitpack_out(bitpack_outs[1]),
        .bitpack_frame_end(bitpack_frame_ends[1]),
        .bitpack_valid(bitpack_valids[1]),
        .dvp(dvp1),
        .linebuf(linebufs[1])
    );

    CAM_PIPELINE cam2(
        .nRST(resetn),
        .BUSCLK(bus_clock),
        .cam_stabilized(cam_stabilized),
        .bitpack_out(bitpack_outs[2]),
        .bitpack_frame_end(bitpack_frame_ends[2]),
        .bitpack_valid(bitpack_valids[2]),
        .dvp(dvp2),
        .linebuf(linebufs[2])
    );

    logic cambuf_ints[3];

    assign cambuf_int0_in = cambuf_ints[0];
    assign cambuf_int1_in = cambuf_ints[1];
    assign cambuf_int2_in = cambuf_ints[2];

    logic cam_frame_end_ints[3];
    assign cam_frame_end0_in = cam_frame_end_ints[0];
    assign cam_frame_end1_in = cam_frame_end_ints[1];
    assign cam_frame_end2_in = cam_frame_end_ints[2];

    // Packed words are produced in BUSCLK and consumed by the AHB controller
    // in SYSCLK. Each channel uses a bundled-data toggle CDC, so no one-cycle
    // BUSCLK pulse is sampled directly by the faster SYSCLK clock.
    u16 sys_bitpack_outs[3];
    boolean sys_bitpack_valids[3];
    boolean sys_bitpack_frame_ends[3];
    boolean ahb_input_readys[3];

    generate
        for (genvar i = 0; i < 3; i++) begin
            BUS_TO_SYS_WORD_CDC packed_word_cdc(
                .nRST(resetn),
                .BUSCLK(bus_clock),
                .SYSCLK(sys_clock),
                .bus_data(bitpack_outs[i]),
                .bus_frame_end(bitpack_frame_ends[i]),
                .bus_valid(bitpack_valids[i]),
                .sys_data(sys_bitpack_outs[i]),
                .sys_frame_end(sys_bitpack_frame_ends[i]),
                .sys_valid(sys_bitpack_valids[i]),
                .sys_ready(ahb_input_readys[i])
            );
        end
    endgenerate

    AHB_MEM16x3_MASTER ahb_ctrl(
        .nRST(resetn),
        .SYSCLK(sys_clock),
        .datas(sys_bitpack_outs),
        .data_valids(sys_bitpack_valids),
        .frame_ends(sys_bitpack_frame_ends),
        .data_readys(ahb_input_readys),
        .mems(dmafifos),
        .ahb(ahb),
        .interrupts_out(cambuf_ints),
        .frame_end_out(cam_frame_end_ints)
    );
endmodule
