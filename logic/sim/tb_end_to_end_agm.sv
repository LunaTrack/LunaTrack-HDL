`timescale 1ns/1ps

// Legacy single-camera codec/CDC regression using the active four-M9K layout's two
// physical RAM configurations: unregistered 16-bit line-buffer reads and
// registered 18-bit output-FIFO reads.  Camera 0 is active; camera 1/2 FIFO
// ports remain empty but are instantiated to give the AHB master its normal
// three-camera topology. The authoritative active integration test is
// TB_THREE_CAMERA_AGM; this bench remains useful for focused debugging.
module TB_END_TO_END_AGM;
    localparam integer W = 224;
    localparam integer H = 224;

    logic pclk = 0, busclk = 0, sysclk = 0, nrst = 0;
    always #35.7142857 pclk = ~pclk;       // 14 MHz
    always #6.25 busclk = ~busclk;         // 80 MHz
    always #3.125 sysclk = ~sysclk;        // 160 MHz

    dvp_if dvp();
    pixel_if pixel();
    tdp16_port_if linebuf();
    residual_if residual();
    var16_if codeword();
    logic [15:0] packed_data, cdc_data;
    logic packed_valid, packed_frame_end;
    logic cdc_valid, cdc_frame_end, cdc_ready;
    logic frame_stabilized = 0;
    assign dvp.PCLK = pclk;

    u16 ahb_datas[3];
    boolean ahb_valids[3], ahb_frame_ends[3], ahb_readys[3];
    tdp18_port_if fifos[3]();
    ahb_master_if ahb();
    logic interrupts[3], frame_toggles[3];

    logic [7:0] image [0:W*H-1];
    integer seed = 32'hac1d9e57;
    logic readyout_reg = 1;
    logic pending_data = 0;
    integer received = 0;
    integer fd;
    reg [1023:0] image_file = "testdata/pgm/left_eye.hex";
    reg [1023:0] rtl_file = "testdata/pgm/left_eye.endtoend.txt";

    initial begin
        if (!$value$plusargs("IMAGE=%s", image_file)) begin end
        if (!$value$plusargs("RTL=%s", rtl_file)) begin end
        $readmemh(image_file, image);
    end

    DVP_CAPTURE capture(
        .nRST(nrst), .frame_stabilized(frame_stabilized), .dvp(dvp), .pixel(pixel)
    );
    SPATIAL_MED_DPCM_NEAR dpcm(
        .nRST(nrst), .HSCLK(busclk), .pixel(pixel), .mem(linebuf),
        .residual_out(residual)
    );
    RICE_VAR16 rice(
        .nRST(nrst), .CLK(busclk), .residual(residual), .output_data(codeword)
    );
    BITPACKER16_VAR16 bitpacker(
        .nRST(nrst), .var16(codeword), .CLK(busclk), .packed_data(packed_data),
        .packed_frame_end(packed_frame_end), .packed_valid(packed_valid)
    );
    BUS_TO_SYS_WORD_CDC cdc(
        .nRST(nrst), .BUSCLK(busclk), .SYSCLK(sysclk), .bus_data(packed_data),
        .bus_frame_end(packed_frame_end), .bus_valid(packed_valid), .sys_data(cdc_data),
        .sys_frame_end(cdc_frame_end), .sys_valid(cdc_valid), .sys_ready(cdc_ready)
    );

    // Same M9K mode as M9K-1 / cam2's line buffer in the layout experiment.
    TDP16x256_SINGLE_N linebuf_m9k(.clk(busclk), .port(linebuf));
    // Same M9K output mode as the three AHB FIFO ports.  The pair/single
    // partition itself is checked separately by TB_M9K_LAYOUT.
    for (genvar i = 0; i < 3; i++) begin : gen_fifo_m9k
        TDP18x256_SINGLE_R fifo_m9k(.clk(sysclk), .port(fifos[i]));
    end

    assign ahb_datas[0] = cdc_data;
    assign ahb_valids[0] = cdc_valid;
    assign ahb_frame_ends[0] = cdc_frame_end;
    assign cdc_ready = ahb_readys[0];
    for (genvar i = 1; i < 3; i++) begin : gen_inactive_cameras
        assign ahb_datas[i] = '0;
        assign ahb_valids[i] = 1'b0;
        assign ahb_frame_ends[i] = 1'b0;
    end

    AHB_MEM16x3_MASTER ahb_master(
        .nRST(nrst), .SYSCLK(sysclk), .datas(ahb_datas),
        .data_valids(ahb_valids), .frame_ends(ahb_frame_ends),
        .data_readys(ahb_readys), .mems(fifos), .ahb(ahb),
        .interrupts_out(interrupts), .frame_end_out(frame_toggles)
    );

    // Shared SRAM bridge: independent 20% random arbitration stalls.
    always @(negedge sysclk) begin
        if (nrst)
            readyout_reg <= (($urandom(seed) % 5) != 0);
        else
            readyout_reg <= 1'b1;
    end
    assign ahb.hreadyout = readyout_reg;
    assign ahb.hresp = 1'b0;
    assign ahb.hrdata = '0;

    // Capture only completed AHB data phases.  Address phase is accepted in
    // the same ready cycle as the previous data phase, as in AHB-Lite.
    always @(negedge sysclk) begin
        #1;
        if (nrst && ahb.hreadyout) begin
            if (pending_data) begin
                if (ahb.haddr[15:1] / 10500 != 0)
                    $fatal(1, "inactive camera selected: address=%h", ahb.haddr);
                // data_frame_end is the marker associated with this exact
                // AHB data phase.  frame_toggles[0] changes at its accepting
                // SYSCLK edge and is deliberately sampled by MCU firmware as
                // an interrupt/status signal, so it is not a word marker.
                $fwrite(fd, "%04x %0d\n", ahb.hwdata[15:0], ahb_master.data_frame_end);
                received = received + 1;
            end
            pending_data = ahb.hsel && ahb.htrans[1];
        end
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
        dvp.D = 0;
        dvp.HSYNC = 0;
        dvp.VSYNC = 1;
        repeat (5) @(posedge busclk);
        nrst = 1;
        frame_stabilized = 1;
        send_frame();
        // Drain the CDC, BRAM FIFO, and stalled AHB pipeline.
        repeat (30000) @(posedge busclk);
        $fclose(fd);
        if (pending_data || cdc_valid || packed_valid || ahb_master.data_valid ||
            ahb_master.addr_valid || ahb_master.stage_valid)
            $fatal(1, "end-to-end pipeline did not drain");
        if (received == 0)
            $fatal(1, "AHB received no packed words");
        $display("TB_END_TO_END_AGM PASS: AHB completed %0d words", received);
        $finish;
    end
endmodule
