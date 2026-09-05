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

    tdp18_port_if dmafifos[3]();

    u16 bitpack_outs[3];
    boolean bitpack_valids[3];
    boolean bitpack_frame_ends[3];

    boolean cam_stabilized;
    
    assign cam_stabilized = cam_stabilized_out_data & cam_stabilized_out_en;

    CAM_PIPELINE cam0(
        .nRST(resetn),
        .SYSCLK(sys_clock),
        // .BUSCLK(bus_clock),
        .cam_stabilized(cam_stabilized),
        .bitpack_out(bitpack_outs[0]),
        .bitpack_frame_end(bitpack_frame_ends[0]),
        .bitpack_valid(bitpack_valids[0]),
        .dvp(dvp0),
        .dmafifo(dmafifos[0])
    );

    CAM_PIPELINE cam1(
        .nRST(resetn),
        .SYSCLK(sys_clock),
        // .BUSCLK(bus_clock),
        .cam_stabilized(cam_stabilized),
        .bitpack_out(bitpack_outs[1]),
        .bitpack_frame_end(bitpack_frame_ends[1]),
        .bitpack_valid(bitpack_valids[1]),
        .dvp(dvp1),
        .dmafifo(dmafifos[1])
    );

    CAM_PIPELINE cam2(
        .nRST(resetn),
        .SYSCLK(sys_clock),
        // .BUSCLK(bus_clock),
        .cam_stabilized(cam_stabilized),
        .bitpack_out(bitpack_outs[2]),
        .bitpack_frame_end(bitpack_frame_ends[2]),
        .bitpack_valid(bitpack_valids[2]),
        .dvp(dvp2),
        .dmafifo(dmafifos[2])
    );

    logic cambuf_ints[3];

    assign cambuf_int0_in = cambuf_ints[0];
    assign cambuf_int1_in = cambuf_ints[1];
    assign cambuf_int2_in = cambuf_ints[2];

    logic cam_frame_end_ints[3];
    assign cam_frame_end0_in = cam_frame_end_ints[0];
    assign cam_frame_end1_in = cam_frame_end_ints[1];
    assign cam_frame_end2_in = cam_frame_end_ints[2];

    AHB_MEM16x3_MASTER ahb_ctrl(
        .nRST(resetn),
        .SYSCLK(sys_clock),
        .datas(bitpack_outs),
        .data_valids(bitpack_valids),
        .frame_ends(bitpack_frame_ends),
        .mems(dmafifos),
        .ahb(ahb),
        .interrupts_out(cambuf_ints),
        .frame_end_out(cam_frame_end_ints)
    );
endmodule
