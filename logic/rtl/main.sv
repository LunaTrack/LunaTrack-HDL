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
    output tri0        capture_stopped_in,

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

    // Only DVP capture uses PCLK. The shared codec and DMA use SYSCLK.
    pixel_t pixels[3];
    wire cam_stabilized = cam_stabilized_out_data & cam_stabilized_out_en;

    logic capture_nrst;
    logic writer_nrst;
    logic stop_request;
    logic ahb_drain_done;
    logic capture_running;
    logic [1:0] capture_state;
    CAPTURE_LIFECYCLE lifecycle(
        .SYSCLK(sys_clock), .resetn(resetn), .cam_stabilized(cam_stabilized),
        .drain_done(ahb_drain_done), .capture_nrst(capture_nrst),
        .writer_nrst(writer_nrst), .stop_request(stop_request),
        .capture_running(capture_running), .capture_stopped(capture_stopped_in),
        .capture_state(capture_state)
    );

    DVP_CAPTURE capture0(.nRST(capture_nrst), .frame_stabilized(capture_running), .dvp(dvp0), .pixel(pixels[0]));
    DVP_CAPTURE capture1(.nRST(capture_nrst), .frame_stabilized(capture_running), .dvp(dvp1), .pixel(pixels[1]));
    DVP_CAPTURE capture2(.nRST(capture_nrst), .frame_stabilized(capture_running), .dvp(dvp2), .pixel(pixels[2]));

    sdp8_port_if line_read();
    sdp8_port_if line_write();
    SDP8x1024 linebuf(.clk_r(sys_clock), .port_r(line_read), .clk_w(sys_clock), .port_w(line_write));
    res_t residual;
    packed16_t packed_word;
    DPCM3_PIPELINE dpcm(.nrst(capture_nrst), .clk(sys_clock), .pixel_in(pixels),
        .mem_ro(line_read), .mem_wo(line_write), .res_out(residual));
    ENTROPY3_PIPELINE entropy(.nrst(capture_nrst), .clk(sys_clock), .residual(residual), .packed_out(packed_word));

    logic [2:0] cambuf_ints, cam_frame_end_ints;
    assign {cambuf_int2_in, cambuf_int1_in, cambuf_int0_in} = cambuf_ints;
    assign {cam_frame_end2_in, cam_frame_end1_in, cam_frame_end0_in} = cam_frame_end_ints;
    AHB_MEM32_PIPELINE ahb_ctrl(.nRST(writer_nrst), .SYSCLK(sys_clock),
        .stop_request(stop_request), .word_in(packed_word), .ahb(ahb),
        .interrupts_out(cambuf_ints), .frame_end_out(cam_frame_end_ints),
        .drain_done(ahb_drain_done));
endmodule
