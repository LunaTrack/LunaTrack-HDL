`timescale 1ns/1ps

// Three-camera integration regression for the active 160/80 MHz topology.
// Each camera uses a separate image and PCLK phase, while the three streams
// share the domain-separated M9K arrangement and AHB master. The captured
// streams are compared against codec references after simulation exits.
module TB_THREE_CAMERA_AGM;
    localparam integer W = 224;
    localparam integer H = 224;

    logic pclk0 = 0, pclk1 = 1, pclk2 = 0;
    logic busclk = 0, sysclk = 0, nrst = 0;
    real pclk_half_ns = 35.7142857;
    real bus_half_ns = 6.25;
    real sys_half_ns = 3.125;

    initial begin
        real pclk_mhz, bus_mhz, sys_mhz;
        if ($value$plusargs("PCLK_MHZ=%f", pclk_mhz))
            pclk_half_ns = 500.0 / pclk_mhz;
        if ($value$plusargs("BUS_MHZ=%f", bus_mhz))
            bus_half_ns = 500.0 / bus_mhz;
        if ($value$plusargs("SYS_MHZ=%f", sys_mhz))
            sys_half_ns = 500.0 / sys_mhz;
    end

    always #(pclk_half_ns) pclk0 = ~pclk0;
    initial begin
        #(pclk_half_ns * 0.37);
        forever #(pclk_half_ns) pclk1 = ~pclk1;
    end
    initial begin
        #(pclk_half_ns * 0.73);
        forever #(pclk_half_ns) pclk2 = ~pclk2;
    end
    always #(bus_half_ns) busclk = ~busclk;
    always #(sys_half_ns) sysclk = ~sysclk;

    dvp_if dvp0();
    dvp_if dvp1();
    dvp_if dvp2();
    assign dvp0.PCLK = pclk0;
    assign dvp1.PCLK = pclk1;
    assign dvp2.PCLK = pclk2;

    logic [7:0] image0[0:W*H-1];
    logic [7:0] image1[0:W*H-1];
    logic [7:0] image2[0:W*H-1];
    reg [1023:0] image_file0, image_file1, image_file2;
    reg [1023:0] rtl_file0, rtl_file1, rtl_file2;

    initial begin
        image_file0 = "testdata/pgm/left_eye.hex";
        image_file1 = "testdata/pgm/right_eye.hex";
        image_file2 = "testdata/pgm/lower_face.hex";
        rtl_file0 = "testdata/pgm/left_eye.three_camera.txt";
        rtl_file1 = "testdata/pgm/right_eye.three_camera.txt";
        rtl_file2 = "testdata/pgm/lower_face.three_camera.txt";

        if (!$value$plusargs("IMAGE0=%s", image_file0)) begin end
        if (!$value$plusargs("IMAGE1=%s", image_file1)) begin end
        if (!$value$plusargs("IMAGE2=%s", image_file2)) begin end
        if (!$value$plusargs("RTL0=%s", rtl_file0)) begin end
        if (!$value$plusargs("RTL1=%s", rtl_file1)) begin end
        if (!$value$plusargs("RTL2=%s", rtl_file2)) begin end

        $readmemh(image_file0, image0);
        $readmemh(image_file1, image1);
        $readmemh(image_file2, image2);
    end

    tdp16_port_if linebufs[3]();
    tdp18_port_if dmafifos[3]();

    // The functional three-camera test gives each interface an explicit
    // single-port model. The exact two-port packing used by MAIN is checked
    // independently by TB_M9K_LAYOUT; explicit single-port instances here
    // avoid an Icarus limitation when a generated interface array is routed
    // through the B port of a packed wrapper.
    TDP16x256_SINGLE_N linebuf_cam0(
        .clk(busclk), .port(linebufs[0])
    );
    TDP16x256_SINGLE_N linebuf_cam1(
        .clk(busclk), .port(linebufs[1])
    );
    TDP16x256_SINGLE_N linebuf_cam2(
        .clk(busclk), .port(linebufs[2])
    );
    TDP18x256_SINGLE_R fifo_cam0(
        .clk(sysclk), .port(dmafifos[0])
    );
    TDP18x256_SINGLE_R fifo_cam1(
        .clk(sysclk), .port(dmafifos[1])
    );
    TDP18x256_SINGLE_R fifo_cam2(
        .clk(sysclk), .port(dmafifos[2])
    );

    boolean cam_stabilized = 0;
    u16 bitpack_outs[3];
    boolean bitpack_valids[3];
    boolean bitpack_frame_ends[3];

    CAM_PIPELINE cam0(
        .nRST(nrst), .BUSCLK(busclk), .cam_stabilized(cam_stabilized),
        .bitpack_out(bitpack_outs[0]),
        .bitpack_frame_end(bitpack_frame_ends[0]),
        .bitpack_valid(bitpack_valids[0]),
        .dvp(dvp0), .linebuf(linebufs[0])
    );
    CAM_PIPELINE cam1(
        .nRST(nrst), .BUSCLK(busclk), .cam_stabilized(cam_stabilized),
        .bitpack_out(bitpack_outs[1]),
        .bitpack_frame_end(bitpack_frame_ends[1]),
        .bitpack_valid(bitpack_valids[1]),
        .dvp(dvp1), .linebuf(linebufs[1])
    );
    CAM_PIPELINE cam2(
        .nRST(nrst), .BUSCLK(busclk), .cam_stabilized(cam_stabilized),
        .bitpack_out(bitpack_outs[2]),
        .bitpack_frame_end(bitpack_frame_ends[2]),
        .bitpack_valid(bitpack_valids[2]),
        .dvp(dvp2), .linebuf(linebufs[2])
    );

    u16 sys_bitpack_outs[3];
    boolean sys_bitpack_valids[3];
    boolean sys_bitpack_frame_ends[3];
    boolean ahb_input_readys[3];
    logic interrupts[3], frame_toggles[3];

    BUS_TO_SYS_WORD_CDC cdc0(
        .nRST(nrst), .BUSCLK(busclk), .SYSCLK(sysclk),
        .bus_data(bitpack_outs[0]), .bus_frame_end(bitpack_frame_ends[0]),
        .bus_valid(bitpack_valids[0]), .sys_data(sys_bitpack_outs[0]),
        .sys_frame_end(sys_bitpack_frame_ends[0]),
        .sys_valid(sys_bitpack_valids[0]), .sys_ready(ahb_input_readys[0])
    );
    BUS_TO_SYS_WORD_CDC cdc1(
        .nRST(nrst), .BUSCLK(busclk), .SYSCLK(sysclk),
        .bus_data(bitpack_outs[1]), .bus_frame_end(bitpack_frame_ends[1]),
        .bus_valid(bitpack_valids[1]), .sys_data(sys_bitpack_outs[1]),
        .sys_frame_end(sys_bitpack_frame_ends[1]),
        .sys_valid(sys_bitpack_valids[1]), .sys_ready(ahb_input_readys[1])
    );
    BUS_TO_SYS_WORD_CDC cdc2(
        .nRST(nrst), .BUSCLK(busclk), .SYSCLK(sysclk),
        .bus_data(bitpack_outs[2]), .bus_frame_end(bitpack_frame_ends[2]),
        .bus_valid(bitpack_valids[2]), .sys_data(sys_bitpack_outs[2]),
        .sys_frame_end(sys_bitpack_frame_ends[2]),
        .sys_valid(sys_bitpack_valids[2]), .sys_ready(ahb_input_readys[2])
    );

    ahb_master_if ahb();
    AHB_MEM16x3_MASTER ahb_master(
        .nRST(nrst), .SYSCLK(sysclk),
        .datas(sys_bitpack_outs), .data_valids(sys_bitpack_valids),
        .frame_ends(sys_bitpack_frame_ends),
        .data_readys(ahb_input_readys), .mems(dmafifos), .ahb(ahb),
        .interrupts_out(interrupts), .frame_end_out(frame_toggles)
    );

    integer seed = 32'h6a09e667;
    logic readyout_reg = 1;
    always @(negedge sysclk) begin
        if (nrst)
            readyout_reg <= (($urandom(seed) % 5) != 0);
        else
            readyout_reg <= 1'b1;
    end
    assign ahb.hreadyout = readyout_reg;
    assign ahb.hresp = 1'b0;
    assign ahb.hrdata = '0;

    integer fd0, fd1, fd2;
    integer received0, received1, received2;
    integer frame_words0, frame_words1, frame_words2;
    integer pclk_pixels0, pclk_pixels1, pclk_pixels2;
    integer req_toggles0, req_toggles1, req_toggles2;
    integer packed_words0, packed_words1, packed_words2;
    logic last_req0, last_req1, last_req2;
    logic pending_data = 0;
    integer pending_ch = 0;

    always @(posedge pclk0) if (nrst && dvp0.HSYNC && !dvp0.VSYNC) pclk_pixels0 = pclk_pixels0 + 1;
    always @(posedge pclk1) if (nrst && dvp1.HSYNC && !dvp1.VSYNC) pclk_pixels1 = pclk_pixels1 + 1;
    always @(posedge pclk2) if (nrst && dvp2.HSYNC && !dvp2.VSYNC) pclk_pixels2 = pclk_pixels2 + 1;
    always @(posedge busclk) begin
        if (nrst) begin
            if (cam0.pixel.req != last_req0) req_toggles0 = req_toggles0 + 1;
            if (cam1.pixel.req != last_req1) req_toggles1 = req_toggles1 + 1;
            if (cam2.pixel.req != last_req2) req_toggles2 = req_toggles2 + 1;
            last_req0 = cam0.pixel.req;
            last_req1 = cam1.pixel.req;
            last_req2 = cam2.pixel.req;
            if (bitpack_valids[0]) packed_words0 = packed_words0 + 1;
            if (bitpack_valids[1]) packed_words1 = packed_words1 + 1;
            if (bitpack_valids[2]) packed_words2 = packed_words2 + 1;
        end
    end

    // AHB address and data phases are pipelined. Capture the completed data
    // phase and associate it with the channel selected by its address phase.
    always @(negedge sysclk) begin
        #1;
        if (nrst && ahb.hreadyout) begin
            if (pending_data) begin
                if ((pending_ch < 0) || (pending_ch > 2))
                    $fatal(1, "invalid AHB camera index %0d", pending_ch);
                case (pending_ch)
                    0: begin
                        $fwrite(fd0, "%04x %0d\n", ahb.hwdata[15:0], ahb_master.data_frame_end);
                        received0 = received0 + 1;
                        if (ahb_master.data_frame_end) frame_words0 = frame_words0 + 1;
                    end
                    1: begin
                        $fwrite(fd1, "%04x %0d\n", ahb.hwdata[15:0], ahb_master.data_frame_end);
                        received1 = received1 + 1;
                        if (ahb_master.data_frame_end) frame_words1 = frame_words1 + 1;
                    end
                    default: begin
                        $fwrite(fd2, "%04x %0d\n", ahb.hwdata[15:0], ahb_master.data_frame_end);
                        received2 = received2 + 1;
                        if (ahb_master.data_frame_end) frame_words2 = frame_words2 + 1;
                    end
                endcase
            end

            pending_data = ahb.hsel && ahb.htrans[1];
            if (pending_data) begin
                pending_ch = ahb.haddr[15:1] / 10500;
                if ((pending_ch < 0) || (pending_ch > 2))
                    $fatal(1, "invalid AHB address %h", ahb.haddr);
            end
        end
    end

    task automatic send_frame0;
        integer x, y;
        begin
            dvp0.D = 0; dvp0.HSYNC = 0; dvp0.VSYNC = 1;
            repeat (3) @(posedge dvp0.PCLK);
            dvp0.VSYNC = 0;
            for (y = 0; y < H; y = y + 1) begin
                dvp0.HSYNC = 1;
                for (x = 0; x < W; x = x + 1) begin
                    @(negedge dvp0.PCLK);
                    dvp0.D = image0[y*W+x];
                end
                @(negedge dvp0.PCLK);
                dvp0.HSYNC = 0;
                repeat (2) @(posedge dvp0.PCLK);
            end
            repeat (3) @(posedge dvp0.PCLK);
        end
    endtask

    task automatic send_frame1;
        integer x, y;
        begin
            dvp1.D = 0; dvp1.HSYNC = 0; dvp1.VSYNC = 1;
            repeat (3) @(posedge dvp1.PCLK);
            dvp1.VSYNC = 0;
            for (y = 0; y < H; y = y + 1) begin
                dvp1.HSYNC = 1;
                for (x = 0; x < W; x = x + 1) begin
                    @(negedge dvp1.PCLK);
                    dvp1.D = image1[y*W+x];
                end
                @(negedge dvp1.PCLK);
                dvp1.HSYNC = 0;
                repeat (2) @(posedge dvp1.PCLK);
            end
            repeat (3) @(posedge dvp1.PCLK);
        end
    endtask

    task automatic send_frame2;
        integer x, y;
        begin
            dvp2.D = 0; dvp2.HSYNC = 0; dvp2.VSYNC = 1;
            repeat (3) @(posedge dvp2.PCLK);
            dvp2.VSYNC = 0;
            for (y = 0; y < H; y = y + 1) begin
                dvp2.HSYNC = 1;
                for (x = 0; x < W; x = x + 1) begin
                    @(negedge dvp2.PCLK);
                    dvp2.D = image2[y*W+x];
                end
                @(negedge dvp2.PCLK);
                dvp2.HSYNC = 0;
                repeat (2) @(posedge dvp2.PCLK);
            end
            repeat (3) @(posedge dvp2.PCLK);
        end
    endtask

    initial begin
        fd0 = $fopen(rtl_file0, "w");
        fd1 = $fopen(rtl_file1, "w");
        fd2 = $fopen(rtl_file2, "w");
        if (fd0 == 0 || fd1 == 0 || fd2 == 0)
            $fatal(1, "could not open one or more RTL outputs");
        received0 = 0; received1 = 0; received2 = 0;
        frame_words0 = 0; frame_words1 = 0; frame_words2 = 0;
        pclk_pixels0 = 0; pclk_pixels1 = 0; pclk_pixels2 = 0;
        req_toggles0 = 0; req_toggles1 = 0; req_toggles2 = 0;
        packed_words0 = 0; packed_words1 = 0; packed_words2 = 0;
        last_req0 = 0; last_req1 = 0; last_req2 = 0;

        dvp0.D = 0; dvp0.HSYNC = 0; dvp0.VSYNC = 1;
        dvp1.D = 0; dvp1.HSYNC = 0; dvp1.VSYNC = 1;
        dvp2.D = 0; dvp2.HSYNC = 0; dvp2.VSYNC = 1;

        // Every phase-shifted PCLK must receive reset edges before release;
        // otherwise a request toggle can remain X in a simulator.
        repeat (40) @(posedge sysclk);
        nrst = 1;
        cam_stabilized = 1;

        fork
            send_frame0;
            send_frame1;
            send_frame2;
        join

        // Drain codec, CDC, physical FIFO, and stalled AHB pipelines.
        repeat (60000) @(posedge busclk);

        $fclose(fd0); $fclose(fd1); $fclose(fd2);
        if (received0 == 0 || received1 == 0 || received2 == 0)
            $fatal(1, "one or more cameras produced no AHB words: %0d/%0d/%0d pixels=%0d/%0d/%0d req=%0d/%0d/%0d packed=%0d/%0d/%0d stabilize=%b/%b/%b",
                   received0, received1, received2,
                   pclk_pixels0, pclk_pixels1, pclk_pixels2,
                   req_toggles0, req_toggles1, req_toggles2,
                   packed_words0, packed_words1, packed_words2,
                   cam0.dvp_cap.frame_stabilized_ff3,
                   cam1.dvp_cap.frame_stabilized_ff3,
                   cam2.dvp_cap.frame_stabilized_ff3);
        if (frame_words0 != 1 || frame_words1 != 1 || frame_words2 != 1)
            $fatal(1, "frame marker count mismatch: %0d/%0d/%0d",
                   frame_words0, frame_words1, frame_words2);
        if (pending_data || ahb_master.data_valid || ahb_master.addr_valid ||
            ahb_master.stage_valid)
            $fatal(1, "three-camera pipeline did not drain");

        $display("TB_THREE_CAMERA_AGM PASS: AHB words=%0d/%0d/%0d frames=%0d/%0d/%0d",
                 received0, received1, received2,
                 frame_words0, frame_words1, frame_words2);
        $finish;
    end
endmodule
