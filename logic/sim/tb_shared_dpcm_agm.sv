`timescale 1ns/1ps

// End-to-end stream regression for the shared SYSCLK DPCM/Rice architecture.
// The three PCLK sources are phase shifted and the outputs are checked by the
// existing compare_stream.js against the independent codec references.
module TB_SHARED_DPCM_AGM;
    localparam integer W = 224;
    localparam integer H = 224;

    logic pclk0 = 0, pclk1 = 1, pclk2 = 0;
    logic sysclk = 0, nrst = 0;
    real pclk_half_ns = 35.7142857;
    real sys_half_ns = 3.125;

    initial begin
        real pclk_mhz, sys_mhz;
        if ($value$plusargs("PCLK_MHZ=%f", pclk_mhz)) pclk_half_ns = 500.0 / pclk_mhz;
        if ($value$plusargs("SYS_MHZ=%f", sys_mhz)) sys_half_ns = 500.0 / sys_mhz;
    end
    always #(pclk_half_ns) pclk0 = ~pclk0;
    initial begin #(pclk_half_ns * 0.37); forever #(pclk_half_ns) pclk1 = ~pclk1; end
    initial begin #(pclk_half_ns * 0.73); forever #(pclk_half_ns) pclk2 = ~pclk2; end
    always #(sys_half_ns) sysclk = ~sysclk;

    dvp_if dvp0(); dvp_if dvp1(); dvp_if dvp2();
    assign dvp0.PCLK = pclk0;
    assign dvp1.PCLK = pclk1;
    assign dvp2.PCLK = pclk2;
    pixel_if pixels[3]();
    tdp16_port_if linebufs[3]();
    residual_if residuals[3]();

    TDP16x256_SINGLE_N linebuf0(.clk(sysclk), .port(linebufs[0]));
    TDP16x256_SINGLE_N linebuf1(.clk(sysclk), .port(linebufs[1]));
    TDP16x256_SINGLE_N linebuf2(.clk(sysclk), .port(linebufs[2]));

    logic cam_stabilized = 0;
    CAM_CAPTURE_ONLY cap0(.nRST(nrst), .cam_stabilized(cam_stabilized), .dvp(dvp0), .pixel(pixels[0]));
    CAM_CAPTURE_ONLY cap1(.nRST(nrst), .cam_stabilized(cam_stabilized), .dvp(dvp1), .pixel(pixels[1]));
    CAM_CAPTURE_ONLY cap2(.nRST(nrst), .cam_stabilized(cam_stabilized), .dvp(dvp2), .pixel(pixels[2]));

    sqsize residual_data[3];
    boolean residual_valid[3], residual_frame_end[3], residual_ready[3];
    generate
        for (genvar i = 0; i < 3; i++) begin
            assign residual_data[i] = residuals[i].data;
            assign residual_valid[i] = residuals[i].valid;
            assign residual_frame_end[i] = residuals[i].frame_end;
        end
    endgenerate

    SHARED_SPATIAL_MED_DPCM3 dpcm(
        .nRST(nrst), .CLK(sysclk),
        .pixel0(pixels[0]), .pixel1(pixels[1]), .pixel2(pixels[2]),
        .mem0(linebufs[0]), .mem1(linebufs[1]), .mem2(linebufs[2]),
        .residual0(residuals[0]), .residual1(residuals[1]), .residual2(residuals[2]),
        .residual_ready0(residual_ready[0]), .residual_ready1(residual_ready[1]),
        .residual_ready2(residual_ready[2])
    );

    u16 packed_data[3];
    boolean packed_valid[3], packed_frame_end[3];
    boolean packed_ready[3];
    assign packed_ready = '{default: 1};
    SHARED_RICE_PACKER3_SERIAL codec(
        .nRST(nrst), .CLK(sysclk),
        .residual_data(residual_data), .residual_valid(residual_valid),
        .residual_frame_end(residual_frame_end), .residual_ready(residual_ready),
        .packed_data(packed_data), .packed_valid(packed_valid),
        .packed_frame_end(packed_frame_end), .packed_ready(packed_ready)
    );

    logic [7:0] image0[0:W*H-1], image1[0:W*H-1], image2[0:W*H-1];
    reg [1023:0] image_file0, image_file1, image_file2;
    reg [1023:0] rtl_file0, rtl_file1, rtl_file2;
    reg [1023:0] residual_file0, residual_file1, residual_file2;
    integer fd0, fd1, fd2, residual_fd0, residual_fd1, residual_fd2;
    integer words0, words1, words2, ends0, ends1, ends2;

    initial begin
        image_file0 = "testdata/pgm/left_eye.hex";
        image_file1 = "testdata/pgm/right_eye.hex";
        image_file2 = "testdata/pgm/lower_face.hex";
        rtl_file0 = "shared_cam0.txt";
        rtl_file1 = "shared_cam1.txt";
        rtl_file2 = "shared_cam2.txt";
        residual_file0 = "shared_residual0.txt";
        residual_file1 = "shared_residual1.txt";
        residual_file2 = "shared_residual2.txt";
        if (!$value$plusargs("IMAGE0=%s", image_file0)) begin end
        if (!$value$plusargs("IMAGE1=%s", image_file1)) begin end
        if (!$value$plusargs("IMAGE2=%s", image_file2)) begin end
        if (!$value$plusargs("RTL0=%s", rtl_file0)) begin end
        if (!$value$plusargs("RTL1=%s", rtl_file1)) begin end
        if (!$value$plusargs("RTL2=%s", rtl_file2)) begin end
        if (!$value$plusargs("RES0=%s", residual_file0)) begin end
        if (!$value$plusargs("RES1=%s", residual_file1)) begin end
        if (!$value$plusargs("RES2=%s", residual_file2)) begin end
        $readmemh(image_file0, image0);
        $readmemh(image_file1, image1);
        $readmemh(image_file2, image2);
    end

    always @(negedge sysclk) if (nrst) begin
        if (residual_valid[0]) $fwrite(residual_fd0, "%02x %0d\n", residual_data[0], residual_frame_end[0]);
        if (residual_valid[1]) $fwrite(residual_fd1, "%02x %0d\n", residual_data[1], residual_frame_end[1]);
        if (residual_valid[2]) $fwrite(residual_fd2, "%02x %0d\n", residual_data[2], residual_frame_end[2]);
        if (packed_valid[0]) begin $fwrite(fd0, "%04x %0d\n", packed_data[0], packed_frame_end[0]); words0 = words0 + 1; if (packed_frame_end[0]) ends0 = ends0 + 1; end
        if (packed_valid[1]) begin $fwrite(fd1, "%04x %0d\n", packed_data[1], packed_frame_end[1]); words1 = words1 + 1; if (packed_frame_end[1]) ends1 = ends1 + 1; end
        if (packed_valid[2]) begin $fwrite(fd2, "%04x %0d\n", packed_data[2], packed_frame_end[2]); words2 = words2 + 1; if (packed_frame_end[2]) ends2 = ends2 + 1; end
    end

    task automatic send_frame0;
        integer x, y;
        begin
            dvp0.D = 0; dvp0.HSYNC = 0; dvp0.VSYNC = 1;
            repeat (3) @(posedge dvp0.PCLK); dvp0.VSYNC = 0;
            for (y = 0; y < H; y = y + 1) begin
                dvp0.HSYNC = 1;
                for (x = 0; x < W; x = x + 1) begin @(negedge dvp0.PCLK); dvp0.D = image0[y*W+x]; end
                @(negedge dvp0.PCLK); dvp0.HSYNC = 0; repeat (2) @(posedge dvp0.PCLK);
            end
            repeat (3) @(posedge dvp0.PCLK);
        end
    endtask
    task automatic send_frame1;
        integer x, y;
        begin
            dvp1.D = 0; dvp1.HSYNC = 0; dvp1.VSYNC = 1;
            repeat (3) @(posedge dvp1.PCLK); dvp1.VSYNC = 0;
            for (y = 0; y < H; y = y + 1) begin
                dvp1.HSYNC = 1;
                for (x = 0; x < W; x = x + 1) begin @(negedge dvp1.PCLK); dvp1.D = image1[y*W+x]; end
                @(negedge dvp1.PCLK); dvp1.HSYNC = 0; repeat (2) @(posedge dvp1.PCLK);
            end
            repeat (3) @(posedge dvp1.PCLK);
        end
    endtask
    task automatic send_frame2;
        integer x, y;
        begin
            dvp2.D = 0; dvp2.HSYNC = 0; dvp2.VSYNC = 1;
            repeat (3) @(posedge dvp2.PCLK); dvp2.VSYNC = 0;
            for (y = 0; y < H; y = y + 1) begin
                dvp2.HSYNC = 1;
                for (x = 0; x < W; x = x + 1) begin @(negedge dvp2.PCLK); dvp2.D = image2[y*W+x]; end
                @(negedge dvp2.PCLK); dvp2.HSYNC = 0; repeat (2) @(posedge dvp2.PCLK);
            end
            repeat (3) @(posedge dvp2.PCLK);
        end
    endtask

    initial begin
        fd0 = $fopen(rtl_file0, "w"); fd1 = $fopen(rtl_file1, "w"); fd2 = $fopen(rtl_file2, "w");
        residual_fd0 = $fopen(residual_file0, "w"); residual_fd1 = $fopen(residual_file1, "w"); residual_fd2 = $fopen(residual_file2, "w");
        if (fd0 == 0 || fd1 == 0 || fd2 == 0 || residual_fd0 == 0 || residual_fd1 == 0 || residual_fd2 == 0)
            $fatal(1, "could not open shared codec streams");
        words0 = 0; words1 = 0; words2 = 0; ends0 = 0; ends1 = 0; ends2 = 0;
        dvp0.D = 0; dvp0.HSYNC = 0; dvp0.VSYNC = 1;
        dvp1.D = 0; dvp1.HSYNC = 0; dvp1.VSYNC = 1;
        dvp2.D = 0; dvp2.HSYNC = 0; dvp2.VSYNC = 1;
        repeat (40) @(posedge sysclk);
        nrst = 1; cam_stabilized = 1;
        fork send_frame0; send_frame1; send_frame2; join
        repeat (60000) @(posedge sysclk);
        $fclose(fd0); $fclose(fd1); $fclose(fd2);
        $fclose(residual_fd0); $fclose(residual_fd1); $fclose(residual_fd2);
        if (words0 == 0 || words1 == 0 || words2 == 0) $fatal(1, "missing packed stream: %0d/%0d/%0d", words0, words1, words2);
        if (ends0 != 1 || ends1 != 1 || ends2 != 1) $fatal(1, "frame ends: %0d/%0d/%0d", ends0, ends1, ends2);
        $display("TB_SHARED_DPCM_AGM PASS: words=%0d/%0d/%0d", words0, words1, words2);
        $finish;
    end
endmodule
