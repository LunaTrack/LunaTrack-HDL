`timescale 1ns/1ps

// Only wiring and named probes live here. C++ owns every stimulus and check.
module main_wrapper(
    input logic clk, nrst, stabilized, ready,
    input logic [7:0] camera_data [0:2],
    input logic [2:0] pc, vs, hs,
    output wire [2:0] ints, frames,
    output wire capture_stopped,
    output wire [1:0] capture_state,
    output wire hsel, hready, hwrite,
    output wire [1:0] htrans,
    output wire [2:0] hsize, hburst,
    output wire [31:0] haddr, hwdata,
    output wire med_sample, context_commit, live_use,
    output wire [1:0] med_sel, commit_sel, live_sel,
    output wire [7:0] med_a, x_recon,
    output wire [2:0] cdc_load,
    output wire line_read_en, line_write_en,
    output wire [9:0] line_read_addr, line_write_addr,
    output wire residual_valid, residual_frame_end,
    output wire [1:0] residual_sel,
    output wire [consts::SQ_SIZE-1:0] residual_q,
    output wire packed_valid,
    output wire [15:0] packed_data,
    output wire [1:0] packed_sel,
    output wire packed_frame_end,
    // Read-only capture/CDC observability; validity is the request toggle.
    output wire [2:0] capture_req, cdc_req, cdc_req_ff1, cdc_req_ff2, cdc_req_sync,
    output wire [7:0] capture_data [0:2], capture_x [0:2],
    output wire [2:0] capture_yeq0, capture_frame_end,
    output wire [7:0] cdc_data [0:2], cdc_x [0:2],
    output wire [2:0] cdc_yeq0, cdc_frame_end,
    // FIFO reset owns pointers and valids, never the unreset payload.
    output wire [8:0] fifo_wr_ptr, fifo_rd_ptr,
    output wire [2:0] fifo_pending_valid,
    output wire fifo_enqueue_valid, fifo_read_wait0, fifo_read_wait1, fifo_read_delivery,
    output wire fifo_fetch_valid, fifo_dispatch_valid, fifo_command_valid,
    output wire [1:0] fifo_bus_state,
    output wire fifo_reset_clean
);
    // MAIN's package-compatible inouts are externally driven camera inputs.
    wire [7:0] camera_bus0 = camera_data[0];
    wire [7:0] camera_bus1 = camera_data[1];
    wire [7:0] camera_bus2 = camera_data[2];
    wire [2:0] pclk_bus = pc, vsync_bus = vs, hsync_bus = hs;

    MAIN dut(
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
        .cambuf_int0_in(ints[0]),
        .capture_stopped_in(capture_stopped),
        .cam_frame_end0_in(frames[0]),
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
        .cambuf_int1_in(ints[1]),
        .cam_frame_end1_in(frames[1]),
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
        .cambuf_int2_in(ints[2]),
        .cam_frame_end2_in(frames[2]),
        .cam_stabilized_out_data(stabilized),
        .cam_stabilized_out_en(1'b1),
        .sys_clock(clk),
        .resetn(nrst),
        .slave_ahb_hsel(hsel),
        .slave_ahb_hready(hready),
        .slave_ahb_hwrite(hwrite),
        .slave_ahb_htrans(htrans),
        .slave_ahb_hsize(hsize),
        .slave_ahb_hburst(hburst),
        .slave_ahb_haddr(haddr),
        .slave_ahb_hwdata(hwdata),
        .slave_ahb_hreadyout(ready),
        .slave_ahb_hresp(1'b0),
        .slave_ahb_hrdata(32'b0)
    );

    assign med_sample = dut.dpcm.lbuf_valid;
    assign med_sel = dut.dpcm.sel1;
    assign med_a = dut.dpcm.med_predictor.a;
    assign context_commit = dut.dpcm.dpcm_valid;
    assign commit_sel = dut.dpcm.sel3;
    assign x_recon = dut.dpcm.x_recon;
    assign live_use = dut.dpcm.med_valid;
    assign live_sel = dut.dpcm.sel2;
    for (genvar cam = 0; cam < 3; cam++) begin : watch_cdc
        pixel_t slot_pixel;
        assign slot_pixel = dut.dpcm.cdc_instances[cam].cdc.pixel_sync;
        assign cdc_load[cam] = slot_pixel.req_valid !=
                             dut.dpcm.cdc_instances[cam].cdc.req_ff2;
        assign capture_req[cam] = dut.pixels[cam].req_valid;
        assign capture_data[cam] = dut.pixels[cam].data;
        assign capture_x[cam] = dut.pixels[cam].x;
        assign capture_yeq0[cam] = dut.pixels[cam].yeq0;
        assign capture_frame_end[cam] = dut.pixels[cam].frame_end;
        assign cdc_req[cam] = dut.dpcm.cdc_instances[cam].cdc.pixel.req_valid;
        assign cdc_req_ff1[cam] = dut.dpcm.cdc_instances[cam].cdc.req_ff1;
        assign cdc_req_ff2[cam] = dut.dpcm.cdc_instances[cam].cdc.req_ff2;
        assign cdc_req_sync[cam] = slot_pixel.req_valid;
        assign cdc_data[cam] = slot_pixel.data;
        assign cdc_x[cam] = slot_pixel.x;
        assign cdc_yeq0[cam] = slot_pixel.yeq0;
        assign cdc_frame_end[cam] = slot_pixel.frame_end;
    end
    assign line_read_en = dut.line_read.rw_en;
    assign line_read_addr = dut.line_read.addr;
    assign line_write_en = dut.line_write.rw_en;
    assign line_write_addr = dut.line_write.addr;
    assign residual_valid = dut.residual.valid;
    assign residual_frame_end = dut.residual.frame_end;
    assign residual_sel = dut.residual.sel;
    assign residual_q = dut.residual.res_q;
    assign packed_valid = dut.packed_word.valid;
    assign packed_data = dut.packed_word.d;
    assign packed_sel = dut.packed_word.sel;
    assign packed_frame_end = dut.packed_word.frame_end;
    assign capture_state = dut.capture_state;
    assign fifo_wr_ptr = dut.ahb_ctrl.wr_ptr;
    assign fifo_rd_ptr = dut.ahb_ctrl.rd_ptr;
    assign fifo_pending_valid = {dut.ahb_ctrl.pending_valid2,
                                dut.ahb_ctrl.pending_valid1, dut.ahb_ctrl.pending_valid0};
    assign fifo_enqueue_valid = dut.ahb_ctrl.enqueue_valid;
    assign fifo_read_wait0 = dut.ahb_ctrl.read_wait0;
    assign fifo_read_wait1 = dut.ahb_ctrl.read_wait1;
    assign fifo_read_delivery = dut.ahb_ctrl.read_delivery;
    assign fifo_fetch_valid = dut.ahb_ctrl.fetch_valid;
    assign fifo_dispatch_valid = dut.ahb_ctrl.dispatch_valid;
    assign fifo_command_valid = dut.ahb_ctrl.command_valid;
    assign fifo_bus_state = dut.ahb_ctrl.bus_state;
    assign fifo_reset_clean = fifo_wr_ptr == 0 && fifo_rd_ptr == 0 &&
                             fifo_pending_valid == 0 && !fifo_enqueue_valid &&
                             !fifo_read_wait0 && !fifo_read_wait1 && !fifo_read_delivery &&
                             !fifo_fetch_valid && !fifo_dispatch_valid && !fifo_command_valid &&
                             fifo_bus_state == 0 && ints == 0 && frames == 0;
endmodule
