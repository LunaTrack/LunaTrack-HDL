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
    // The shared predictor and AHB writer now use SYSCLK; each camera still
    // owns exactly one logical line-buffer port and one FIFO port.
    tdp16_port_if linebufs[3]();
    tdp18_port_if dmafifos[3]();

    TDP16x256_SINGLE_N M9K1_CAM2_LINEBUF(
        .clk(sys_clock),
        .port(linebufs[2])
    );

    TDP16x256x2_NN M9K2_CAM01_LINEBUF(
        .clk_a(sys_clock),
        .port_a(linebufs[0]),
        .clk_b(sys_clock),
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

    pixel_if dpcm_pixels[3]();
    residual_if dpcm_residuals[3]();
    sqsize sys_residual_data[3];
    boolean sys_residual_valids[3];
    boolean sys_residual_frame_ends[3];
    boolean sys_residual_readys[3];
    u16 packed_outs[3];
    boolean packed_valids[3];
    boolean packed_frame_ends[3];

    boolean cam_stabilized;
    
    assign cam_stabilized = cam_stabilized_out_data & cam_stabilized_out_en;

    CAM_CAPTURE_ONLY cam0(
        .nRST(resetn),
        .cam_stabilized(cam_stabilized),
        .dvp(dvp0),
        .pixel(dpcm_pixels[0])
    );

    CAM_CAPTURE_ONLY cam1(
        .nRST(resetn),
        .cam_stabilized(cam_stabilized),
        .dvp(dvp1),
        .pixel(dpcm_pixels[1])
    );

    CAM_CAPTURE_ONLY cam2(
        .nRST(resetn),
        .cam_stabilized(cam_stabilized),
        .dvp(dvp2),
        .pixel(dpcm_pixels[2])
    );

    logic cambuf_ints[3];

    assign cambuf_int0_in = cambuf_ints[0];
    assign cambuf_int1_in = cambuf_ints[1];
    assign cambuf_int2_in = cambuf_ints[2];

    logic cam_frame_end_ints[3];
    assign cam_frame_end0_in = cam_frame_end_ints[0];
    assign cam_frame_end1_in = cam_frame_end_ints[1];
    assign cam_frame_end2_in = cam_frame_end_ints[2];

    // One SYSCLK predictor owns all line-buffer transactions, then feeds the
    // SYSCLK entropy codec directly. No image-domain PLL output is assumed.
    boolean ahb_input_readys[3];

    generate
        for (genvar i = 0; i < 3; i++) begin
            assign sys_residual_data[i] = dpcm_residuals[i].data;
            assign sys_residual_valids[i] = dpcm_residuals[i].valid;
            assign sys_residual_frame_ends[i] = dpcm_residuals[i].frame_end;
        end
    endgenerate

    SHARED_SPATIAL_MED_DPCM3 shared_dpcm(
        .nRST(resetn),
        .CLK(sys_clock),
        .pixel0(dpcm_pixels[0]),
        .pixel1(dpcm_pixels[1]),
        .pixel2(dpcm_pixels[2]),
        .mem0(linebufs[0]),
        .mem1(linebufs[1]),
        .mem2(linebufs[2]),
        .residual0(dpcm_residuals[0]),
        .residual1(dpcm_residuals[1]),
        .residual2(dpcm_residuals[2]),
        .residual_ready0(sys_residual_readys[0]),
        .residual_ready1(sys_residual_readys[1]),
        .residual_ready2(sys_residual_readys[2])
    );

    SHARED_RICE_PACKER3_SERIAL shared_dpcm_entropy(
        .nRST(resetn),
        .CLK(sys_clock),
        .residual_data(sys_residual_data),
        .residual_valid(sys_residual_valids),
        .residual_frame_end(sys_residual_frame_ends),
        .residual_ready(sys_residual_readys),
        .packed_data(packed_outs),
        .packed_valid(packed_valids),
        .packed_frame_end(packed_frame_ends),
        .packed_ready(ahb_input_readys)
    );

    AHB_MEM16x3_MASTER ahb_ctrl(
        .nRST(resetn),
        .SYSCLK(sys_clock),
        .datas(packed_outs),
        .data_valids(packed_valids),
        .frame_ends(packed_frame_ends),
        .data_readys(ahb_input_readys),
        .mems(dmafifos),
        .ahb(ahb),
        .interrupts_out(cambuf_ints),
        .frame_end_out(cam_frame_end_ints)
    );
endmodule
