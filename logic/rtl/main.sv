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
    input              capture_ctrl_out_data,
    input              capture_ctrl_out_en,
    input              camera_mask0_out_data,
    input              camera_mask0_out_en,
    input              camera_mask1_out_data,
    input              camera_mask1_out_en,
    input              camera_mask2_out_data,
    input              camera_mask2_out_en,
    output tri0        cambuf_int0_in,
    output tri0        cambuf_int1_in,
    output tri0        cambuf_int2_in,
    output tri0        capture_status_in,
    output tri0        ahb_ovf_in,

    input              sys_clock,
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

    assign ahb.hreadyout    = slave_ahb_hreadyout;
    assign ahb.hresp        = slave_ahb_hresp;
    assign ahb.hrdata       = slave_ahb_hrdata;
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

    // Only DVP capture uses PCLK. The shared codec and DMA use SYSCLK.
    pixel_t pixels[3];

    logic[2:0] dvp_active_vec;
    logic[2:0] dvp_capture_gate;
    logic[2:0] camera_mask_vec;
    // Same order as dvp_active_vec: camera 0 is the high bit.
    assign camera_mask_vec = {
        camera_mask0_out_data & camera_mask0_out_en,
        camera_mask1_out_data & camera_mask1_out_en,
        camera_mask2_out_data & camera_mask2_out_en
    };
    logic pipeline_nrst;

    LIFECYCLE lifecycle(
        .nrst(resetn),
        .sysclk(sys_clock),
        .capture_ctrl(capture_ctrl_out_data & capture_ctrl_out_en),
        .camera_mask(camera_mask_vec),
        .dvp_active(dvp_active_vec),
        .capture_gate(dvp_capture_gate),
        .capture_status(capture_status_in),
        .pipeline_nrst(pipeline_nrst)
    );

    logic dvp_active0, dvp_active1, dvp_active2;
    assign dvp_active_vec = { dvp_active0, dvp_active1, dvp_active2 };

    DVP_CAPTURE capture0(.nrst(resetn), .capture_gate(dvp_capture_gate[2]), .dvp(dvp0), .pixel(pixels[0]), .active(dvp_active0));
    DVP_CAPTURE capture1(.nrst(resetn), .capture_gate(dvp_capture_gate[1]), .dvp(dvp1), .pixel(pixels[1]), .active(dvp_active1));
    DVP_CAPTURE capture2(.nrst(resetn), .capture_gate(dvp_capture_gate[0]), .dvp(dvp2), .pixel(pixels[2]), .active(dvp_active2));

    sdp8_port_if line_read();
    sdp8_port_if line_write();
    SDP8x1024 linebuf(.clk_r(sys_clock), .port_r(line_read), .clk_w(sys_clock), .port_w(line_write));
    
    res_t residual;

    DPCM3_PIPELINE dpcm(
        .nrst(pipeline_nrst),
        .clk(sys_clock), 
        .pixel_in(pixels),
        .mem_ro(line_read), .mem_wo(line_write), 
        .res_out(residual)
    );
    
    packed16_t packed16;

    ENTROPY3_PIPELINE entropy(
        .nrst(pipeline_nrst), 
        .clk(sys_clock), 
        .residual(residual), 
        .packed_out(packed16)
    );

    packed32_t packed32;

    PACKER16_32 packer16_32(
        .nrst(pipeline_nrst),
        .clk(sys_clock),
        .in16(packed16),
        .out32(packed32)
    );

    logic[2:0] cambuf_ints;
    
    assign { cambuf_int2_in, cambuf_int1_in, cambuf_int0_in } = cambuf_ints;

    AHB_PIPELINE ahb_pipeline(
        .nrst(pipeline_nrst),
        .clk(sys_clock),
        .data32(packed32),
        .ahb(ahb),
        .interrupts_out(cambuf_ints),
        .overflow_out(ahb_ovf_in)
    );
endmodule
