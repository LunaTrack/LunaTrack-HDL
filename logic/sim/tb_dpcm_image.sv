`timescale 1ns/1ps

// Legacy single-clock diagnostic. The active design separates BUSCLK and
// SYSCLK and is covered by TB_DPCM_SPLIT and TB_THREE_CAMERA_AGM. Keep this
// file only for debugging the pre-CDC codec chain; it is not active regression.
module TB_DPCM_IMAGE;
    localparam int W = 224;
    localparam int H = 224;

    logic sysclk = 0;
    real sys_half_ns = 3.90625;
    logic nrst = 1;
    always #(sys_half_ns) sysclk = ~sysclk;

    dvp_if dvp();
    pixel_if pixel();
    tdp16_port_if mem();
    residual_if residual();
    var16_if codeword();
    u16 packed_data;
    boolean packed_valid, packed_frame_end;
    boolean frame_stabilized = 0;

    logic [7:0] image [0:W*H-1];
    logic [7:0] line_mem [0:255];
    integer pclk_count = 0;
    integer residual_count = 0;
    integer packed_count = 0;
    integer codeword_count = 0;
    integer fd;
    logic pixel_req_seen = 0;
    reg [1023:0] image_file = "testdata/pgm/left_eye.hex";
    reg [1023:0] rtl_file = "testdata/pgm/left_eye.rtl.txt";

    initial begin
        real sys_mhz;
        if ($value$plusargs("SYS_MHZ=%f", sys_mhz))
            sys_half_ns = 500.0 / sys_mhz;
        if (!$value$plusargs("IMAGE=%s", image_file)) begin end
        if (!$value$plusargs("RTL=%s", rtl_file)) begin end
        $readmemh(image_file, image);
    end

    DVP_CAPTURE cap(
        .nRST(nrst), .frame_stabilized(frame_stabilized),
        .dvp(dvp), .pixel(pixel)
    );
    SPATIAL_MED_DPCM_NEAR dpcm(
        .nRST(nrst), .HSCLK(sysclk), .pixel(pixel),
        .mem(mem), .residual_out(residual)
    );
    RICE_VAR16 rice(
        .nRST(nrst), .CLK(sysclk), .residual(residual),
        .output_data(codeword)
    );
    BITPACKER16_VAR16 bitpacker(
        .nRST(nrst), .var16(codeword), .CLK(sysclk),
        .packed_data(packed_data), .packed_frame_end(packed_frame_end),
        .packed_valid(packed_valid)
    );

    // Behavioral equivalent of the synchronous line-buffer RAM port A.
    always_ff @(posedge sysclk) begin
        mem.dout <= line_mem[mem.addr];
        if (mem.wr_en) line_mem[mem.addr] <= mem.din[7:0];
    end

    always @(posedge sysclk) begin
        if (nrst && (pixel.req !== 1'bx) && (pixel.req !== pixel_req_seen) && (pclk_count < 16)) begin
            $display("PIX req=%b x0=%b y0=%b d=%02x", pixel.req, pixel.x0, pixel.y0, pixel.data);
            pclk_count = pclk_count + 1;
            pixel_req_seen = pixel.req;
        end
        if (nrst && residual.valid) residual_count = residual_count + 1;
        if (nrst && residual.valid && residual_count < 16)
            $display("RES[%0d] q=%02x dpcm(addr=%0d y0=%b X=%02x Xhat=%02x res=%0d recon=%02x)", residual_count, residual.data, dpcm.pixel_addr_reg, dpcm.yeq0, dpcm.X, dpcm.X_hat, dpcm.residual, dpcm.recon_pixel);
        if (nrst && codeword.valid) begin
            if (codeword_count < 16)
                $display("CODE[%0d] d=%02x len=%0d", codeword_count, codeword.d, codeword.length);
            codeword_count = codeword_count + 1;
        end
    end

    always @(negedge sysclk) begin
        if (nrst && packed_valid) begin
            $fwrite(fd, "%04x %0d\n", packed_data, packed_frame_end);
            packed_count = packed_count + 1;
        end
    end

    // 14-MHz camera source with two blanking cycles per row.
    initial begin
        dvp.PCLK = 0;
        forever #35.7142857 dvp.PCLK = ~dvp.PCLK;
    end

    task automatic send_frame;
        integer x, y;
        begin
            dvp.D = 0;
            dvp.HSYNC = 0;
            dvp.VSYNC = 1;
            repeat (3) @(posedge dvp.PCLK);
            dvp.VSYNC = 0;
            for (y = 0; y < H; y = y + 1) begin
                dvp.HSYNC = 1;
                for (x = 0; x < W; x = x + 1) begin
                    @(negedge dvp.PCLK);
                    dvp.D = image[y*W+x];
                end
                @(negedge dvp.PCLK);
                dvp.HSYNC = 0;
                repeat (2) @(posedge dvp.PCLK);
            end
            repeat (3) @(posedge dvp.PCLK);
        end
    endtask

    initial begin
        fd = $fopen(rtl_file, "w");
        // Force an actual edge so every asynchronous-reset block executes in
        // simulators that do not trigger always_ff at time-zero initialization.
        #0.1 nrst = 0;
        #100 nrst = 1;
        frame_stabilized = 1;
        send_frame();
        // Drain DPCM, Rice, and bitpacker after the final pixel.
        repeat (3000) @(posedge sysclk);
        $fclose(fd);
        $display("TB_DPCM_IMAGE residuals=%0d packed=%0d", residual_count, packed_count);
        if (residual_count != W*H) $error("DPCM lost pixels: got %0d expected %0d", residual_count, W*H);
        if (packed_count == 0) $error("No packed output");
        if (residual_count != W*H) $fatal;
        $finish;
    end
endmodule
