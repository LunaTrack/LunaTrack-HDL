module lifecycle_wrapper(
    input logic clk, nrst, capture_ctrl,
    input logic [2:0] camera_mask, pc, vs, hs,
    input u8 data[3],
    output logic capture_status, pipeline_nrst,
    output logic [2:0] capture_gate, active, req,
    output u8 pixel_data[3],
    output fsize pixel_x[3],
    output logic [2:0] pixel_first_row, pixel_end,
    output int unsigned channels, frame_size
);
    assign channels = $bits(active);
    assign frame_size = consts::FRAME_SIZE;
    LIFECYCLE dut(.nrst(nrst), .sysclk(clk), .capture_ctrl(capture_ctrl),
        .camera_mask(camera_mask), .dvp_active(active), .capture_gate(capture_gate),
        .capture_status(capture_status), .pipeline_nrst(pipeline_nrst));
    for (genvar cam=0; cam<$bits(active); cam++) begin : cameras
        dvp_if camera();
        pixel_t pixel;
        assign camera.PCLK = pc[cam];
        assign camera.VSYNC = vs[cam];
        assign camera.HSYNC = hs[cam];
        assign camera.D = data[cam];
        DVP_CAPTURE capture(.nrst(nrst), .capture_gate(capture_gate[cam]),
            .dvp(camera), .pixel(pixel), .active(active[cam]));
        assign req[cam] = pixel.req_valid;
        assign pixel_data[cam] = pixel.data;
        assign pixel_x[cam] = pixel.x;
        assign pixel_first_row[cam] = pixel.yeq0;
        assign pixel_end[cam] = pixel.frame_end;
    end
endmodule
