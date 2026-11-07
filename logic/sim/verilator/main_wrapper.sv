module main_wrapper(
    input logic clk, nrst, capture_ctrl, ready,
    input u8 camera_data[3],
    input logic [2:0] camera_mask, pc, vs, hs,
    output logic capture_status, pipeline_nrst, overflow,
    output logic [2:0] active, req,
    output logic hreadyout, hready, hsel, hwrite,
    output logic [1:0] htrans,
    output logic [2:0] hsize, hburst, interrupts,
    output u32 haddr, hwdata,
    output logic residual_valid, residual_end, residual_bad,
    output int signed residual_q,
    output u2 residual_sel,
    output int unsigned channels, frame_size, near_value, sq_size, rice_k,
    output int unsigned word_bits, half_bits, pixel_bits, word_bytes, ring_words, chunk_words, fifo_capacity, base_addr
);
    wire [7:0] camera_bus0=camera_data[0], camera_bus1=camera_data[1], camera_bus2=camera_data[2];
    wire [2:0] pclk_bus=pc, vsync_bus=vs, hsync_bus=hs;
    facial_v2 dut(
        .dvp0_d0(camera_bus0[0]),
        .dvp0_d1(camera_bus0[1]),
        .dvp0_d2(camera_bus0[2]),
        .dvp0_d3(camera_bus0[3]),
        .dvp0_d4(camera_bus0[4]),
        .dvp0_d5(camera_bus0[5]),
        .dvp0_d6(camera_bus0[6]),
        .dvp0_d7(camera_bus0[7]),
        .dvp0_pclk(pclk_bus[0]),
        .dvp0_vsync(vsync_bus[0]),
        .dvp0_hsync(hsync_bus[0]),
        .cambuf_int0_in(interrupts[0]),
        .dvp1_d0(camera_bus1[0]),
        .dvp1_d1(camera_bus1[1]),
        .dvp1_d2(camera_bus1[2]),
        .dvp1_d3(camera_bus1[3]),
        .dvp1_d4(camera_bus1[4]),
        .dvp1_d5(camera_bus1[5]),
        .dvp1_d6(camera_bus1[6]),
        .dvp1_d7(camera_bus1[7]),
        .dvp1_pclk(pclk_bus[1]),
        .dvp1_vsync(vsync_bus[1]),
        .dvp1_hsync(hsync_bus[1]),
        .cambuf_int1_in(interrupts[1]),
        .dvp2_d0(camera_bus2[0]),
        .dvp2_d1(camera_bus2[1]),
        .dvp2_d2(camera_bus2[2]),
        .dvp2_d3(camera_bus2[3]),
        .dvp2_d4(camera_bus2[4]),
        .dvp2_d5(camera_bus2[5]),
        .dvp2_d6(camera_bus2[6]),
        .dvp2_d7(camera_bus2[7]),
        .dvp2_pclk(pclk_bus[2]),
        .dvp2_vsync(vsync_bus[2]),
        .dvp2_hsync(hsync_bus[2]),
        .cambuf_int2_in(interrupts[2]),
        .capture_ctrl_out_data(capture_ctrl),
        .capture_ctrl_out_en(1'b1),
        .camera_mask0_out_data(camera_mask[0]),
        .camera_mask0_out_en(1'b1),
        .camera_mask1_out_data(camera_mask[1]),
        .camera_mask1_out_en(1'b1),
        .camera_mask2_out_data(camera_mask[2]),
        .camera_mask2_out_en(1'b1),
        .capture_status_in(capture_status),
        .ahb_ovf_in(overflow),
        .sys_clock(clk),
        .resetn(nrst),
        .dvp0_xclk_out_data(1'b0),
        .dvp0_xclk_out_en(1'b0),
        .stop(1'b0),
        .slave_ahb_hsel(hsel),
        .slave_ahb_hready(hready),
        .slave_ahb_htrans(htrans),
        .slave_ahb_hsize(hsize),
        .slave_ahb_hburst(hburst),
        .slave_ahb_hwrite(hwrite),
        .slave_ahb_haddr(haddr),
        .slave_ahb_hwdata(hwdata),
        .slave_ahb_hreadyout(ready),
        .slave_ahb_hresp(1'b0),
        .slave_ahb_hrdata(32'd0)
    );
    assign hreadyout = ready;
    assign pipeline_nrst = dut.main.pipeline_nrst;
    assign active = dut.main.dvp_active_vec;
    assign residual_valid = dut.main.residual.valid;
    assign residual_end = dut.main.residual.frame_end;
    assign residual_bad = dut.main.residual.frame_bad;
    assign residual_q = 32'($signed(dut.main.residual.res_q));
    assign residual_sel = dut.main.residual.sel;
    for (genvar c=0;c<$size(dut.main.pixels);c++) assign req[c]=dut.main.pixels[c].req_valid;
    assign channels = $size(dut.main.pixels);
    assign frame_size = consts::FRAME_SIZE;
    assign near_value = consts::NEAR;
    assign sq_size = consts::SQ_SIZE;
    assign rice_k = consts::K;
    assign word_bits = $bits(dut.main.packed32.d);
    assign half_bits = $bits(dut.main.packed16.d);
    assign pixel_bits = $bits(dut.main.pixels[0].data);
    assign word_bytes = word_bits/8;
    assign ring_words = dut.main.ahb_pipeline.WORDS_PER_CHANNEL;
    assign chunk_words = dut.main.ahb_pipeline.WORDS_PER_CHUNK;
    assign fifo_capacity = dut.main.ahb_pipeline.FIFO_DEPTH;
    assign base_addr = haddr & ~((1 << $bits(dut.main.ahb_pipeline.hoffset32_en))*word_bytes-1);
endmodule
