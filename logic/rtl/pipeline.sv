module CAM_PIPELINE(
    input logic nRST,
    input logic BUSCLK,

    input boolean cam_stabilized,

    output u16 bitpack_out,
    output boolean bitpack_frame_end,
    output boolean bitpack_valid,

    dvp_if dvp,
    tdp16_port_if linebuf
);
    pixel_if pixel();

    DVP_CAPTURE dvp_cap(
        .nRST(nRST),
        .frame_stabilized(cam_stabilized),
        .dvp(dvp),
        .pixel(pixel)
    );

    residual_if res();

    SPATIAL_MED_DPCM_NEAR dpcm(
        .nRST(nRST),
        .HSCLK(BUSCLK),
        .pixel(pixel),
        .mem(linebuf),
        .residual_out(res)
    );

    var16_if rice_codeword();

    RICE_VAR16 rice16(
        .nRST(nRST),
        .CLK(BUSCLK),
        .residual(res),
        .output_data(rice_codeword)
    );

    BITPACKER16_VAR16 bitpacker16(
        .nRST(nRST),
        .var16(rice_codeword),
        .CLK(BUSCLK),
        .packed_data(bitpack_out),
        .packed_frame_end(bitpack_frame_end),
        .packed_valid(bitpack_valid)
    );
endmodule
// Capture and spatial prediction must remain per-camera: the synchronous
// line-buffer read and MED sequence need roughly six BUSCLK edges per pixel.
// This front end intentionally ends at the residual boundary so the entropy
// codec can be shared in the faster SYSCLK domain.
module CAM_DPCM_PIPELINE(
    input logic nRST,
    input logic BUSCLK,
    input boolean cam_stabilized,
    dvp_if dvp,
    tdp16_port_if linebuf,
    residual_if residual_out
);
    pixel_if pixel();

    DVP_CAPTURE dvp_cap(
        .nRST(nRST),
        .frame_stabilized(cam_stabilized),
        .dvp(dvp),
        .pixel(pixel)
    );

    SPATIAL_MED_DPCM_NEAR dpcm(
        .nRST(nRST),
        .HSCLK(BUSCLK),
        .pixel(pixel),
        .mem(linebuf),
        .residual_out(residual_out)
    );
endmodule


