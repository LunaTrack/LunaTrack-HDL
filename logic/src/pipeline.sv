module CAM_PIPELINE(
    input logic nRST,
    input logic SYSCLK,
    // input logic BUSCLK,

    input boolean cam_stabilized,

    output u16 bitpack_out,
    output boolean bitpack_frame_end,
    output boolean bitpack_valid,

    dvp_if dvp,
    tdp18_port_if dmafifo /* output */
);
    pixel_if pixel();

    DVP_CAPTURE dvp_cap(
        .nRST(nRST),
        .frame_stabilized(cam_stabilized),
        .dvp(dvp),
        .pixel(pixel)
    );

    tdp16_port_if linebuf();

    TDP16_18x256x2_NR_R M9K(
        // .clk_a(BUSCLK),
        .clk_a(SYSCLK),
        .port_a(linebuf),
        .clk_b(SYSCLK),
        .port_b(dmafifo)
    );

    residual_if res();

    SPATIAL_MED_DPCM_NEAR dpcm(
        .nRST(nRST),
        // .HSCLK(BUSCLK),
        .HSCLK(SYSCLK),
        .pixel(pixel),
        .mem(linebuf),
        .residual_out(res)
    );

    var16_if rice_codeword();

    RICE_VAR16 rice16(
        .nRST(nRST),
        // .CLK(BUSCLK),
        .CLK(SYSCLK),
        .residual(res),
        .output_data(rice_codeword)
    );

    BITPACKER16_VAR16 bitpacker16(
        .nRST(nRST),
        .var16(rice_codeword),
        .CLK(SYSCLK),
        .packed_data(bitpack_out),
        .packed_frame_end(bitpack_frame_end),
        .packed_valid(bitpack_valid)
    );
endmodule
