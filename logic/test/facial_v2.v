// Headless FPGA test image wrapper.
// The external board contract intentionally matches logic/facial_v2.v so the
// generated board.v and the MCU mem_ahb wiring remain unchanged.
module facial_v2 (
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
  output tri0        cam_frame_end0_in,
  output tri0        cam_frame_end1_in,
  output tri0        cam_frame_end2_in,
  input              cam_stabilized_out_data,
  input              cam_stabilized_out_en,
  output tri0        capture_stopped_in,
  output tri0        cambuf_int0_in,
  output tri0        cambuf_int1_in,
  output tri0        cambuf_int2_in,
  input              dvp0_xclk_out_data,
  input              dvp0_xclk_out_en,
  input              sys_clock,
  input              resetn,
  input              stop,
  input       [1:0]  mem_ahb_htrans,
  input              mem_ahb_hready,
  input              mem_ahb_hwrite,
  input       [31:0] mem_ahb_haddr,
  input       [2:0]  mem_ahb_hsize,
  input       [2:0]  mem_ahb_hburst,
  input       [31:0] mem_ahb_hwdata,
  output tri1        mem_ahb_hreadyout,
  output tri0        mem_ahb_hresp,
  output tri0 [31:0] mem_ahb_hrdata,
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
  input       [31:0] slave_ahb_hrdata,
  output tri0 [3:0]  ext_dma_DMACBREQ,
  output tri0 [3:0]  ext_dma_DMACLBREQ,
  output tri0 [3:0]  ext_dma_DMACSREQ,
  output tri0 [3:0]  ext_dma_DMACLSREQ,
  input       [3:0]  ext_dma_DMACCLR,
  input       [3:0]  ext_dma_DMACTC,
  output tri0 [3:0]  local_int
);
    wire cam_stabilized = cam_stabilized_out_data & cam_stabilized_out_en;
    wire [31:0] xclk_period;

    assign dvp0_xclk = dvp0_xclk_out_en ? dvp0_xclk_out_data : 1'bz;
    assign ext_dma_DMACBREQ = 4'd0;
    assign ext_dma_DMACLBREQ = 4'd0;
    assign ext_dma_DMACSREQ = 4'd0;
    assign ext_dma_DMACLSREQ = 4'd0;
    assign local_int = 4'd0;

    XCLK_PERIOD_MONITOR xclk_monitor(
        .SYSCLK(sys_clock),
        .nRST(resetn),
        .XCLK(dvp0_xclk_out_data),
        .XCLK_EN(dvp0_xclk_out_en),
        .period_cycles(xclk_period)
    );

    HEADLESS_MAIN test_main(
        .sys_clock(sys_clock),
        .resetn(resetn),
        .cam_stabilized(cam_stabilized),
        .xclk_period(xclk_period),
        .mem_ahb_htrans(mem_ahb_htrans),
        .mem_ahb_hready(mem_ahb_hready),
        .mem_ahb_hwrite(mem_ahb_hwrite),
        .mem_ahb_haddr(mem_ahb_haddr),
        .mem_ahb_hsize(mem_ahb_hsize),
        .mem_ahb_hwdata(mem_ahb_hwdata),
        .mem_ahb_hreadyout(mem_ahb_hreadyout),
        .mem_ahb_hresp(mem_ahb_hresp),
        .mem_ahb_hrdata(mem_ahb_hrdata),
        .capture_stopped_in(capture_stopped_in),
        .cambuf_int0_in(cambuf_int0_in),
        .cambuf_int1_in(cambuf_int1_in),
        .cambuf_int2_in(cambuf_int2_in),
        .cam_frame_end0_in(cam_frame_end0_in),
        .cam_frame_end1_in(cam_frame_end1_in),
        .cam_frame_end2_in(cam_frame_end2_in),
        .slave_ahb_hsel(slave_ahb_hsel),
        .slave_ahb_hready(slave_ahb_hready),
        .slave_ahb_htrans(slave_ahb_htrans),
        .slave_ahb_hsize(slave_ahb_hsize),
        .slave_ahb_hburst(slave_ahb_hburst),
        .slave_ahb_hwrite(slave_ahb_hwrite),
        .slave_ahb_haddr(slave_ahb_haddr),
        .slave_ahb_hwdata(slave_ahb_hwdata),
        .slave_ahb_hreadyout(slave_ahb_hreadyout),
        .slave_ahb_hresp(slave_ahb_hresp),
        .slave_ahb_hrdata(slave_ahb_hrdata)
    );

    wire unused = stop ^ mem_ahb_hready ^ mem_ahb_hwrite ^
                  mem_ahb_hwdata[0] ^ ext_dma_DMACCLR[0] ^ ext_dma_DMACTC[0];
endmodule
