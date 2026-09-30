`timescale 1ns/1ps
module TB_AHB_PIPELINE_AG32;
    localparam integer WORDS_PER_CAMERA = 2100;
    localparam integer SLAVE_LATENCY = 10;

    logic clk = 1'b0;
    logic nrst = 1'b0;
    always #3.125 clk = ~clk;

    packed16_t word_in;
    ahb_master_if ahb();
    logic [2:0] interrupts;
    logic [2:0] frame_ends;

    AHB_MEM32_PIPELINE dut(
        .nRST(nrst), .SYSCLK(clk), .word_in(word_in), .ahb(ahb),
        .interrupts_out(interrupts), .frame_end_out(frame_ends));

    // Use the SDK's alta_rv32_top behavioral model for the MCU AHB slave.
    // Its slave_hreadyout path and SRAM byte-lane mask are part of this test.
    alta_rv32_top #(.SLAVE_AHB_LATENCY(SLAVE_LATENCY), .verbose(0)) ag32(
        .sys_clk(clk),
        .slave_ahb_hsel(ahb.hsel),
        .slave_ahb_hready(ahb.hready),
        .slave_ahb_hreadyout(ahb.hreadyout),
        .slave_ahb_htrans(ahb.htrans),
        .slave_ahb_hsize(ahb.hsize),
        .slave_ahb_hburst(ahb.hburst),
        .slave_ahb_hwrite(ahb.hwrite),
        .slave_ahb_haddr(ahb.haddr),
        .slave_ahb_hwdata(ahb.hwdata),
        .slave_ahb_hresp(ahb.hresp),
        .slave_ahb_hrdata(ahb.hrdata),
        .mem_ahb_hreadyout(1'b1),
        .mem_ahb_hresp(1'b0),
        .mem_ahb_hrdata(32'd0),
        .gpio0_io_in(8'd0), .gpio1_io_in(8'd0),
        .gpio2_io_in(8'd0), .gpio3_io_in(8'd0),
        .gpio4_io_in(8'd0), .gpio5_io_in(8'd0),
        .gpio6_io_in(8'd0), .gpio7_io_in(8'd0),
        .gpio8_io_in(8'd0), .gpio9_io_in(8'd0),
        .ext_resetn(1'b1), .sys_ctrl_pllReady(1'b1),
        .ext_int(8'd0), .ext_dma_DMACBREQ(4'd0),
        .ext_dma_DMACLBREQ(4'd0), .ext_dma_DMACSREQ(4'd0),
        .ext_dma_DMACLSREQ(4'd0), .local_int(4'd0),
        .test_mode(2'd0), .usb0_xcvr_clk(1'b0), .usb0_id(1'b0));

    integer sent[0:2];
    integer issued[0:2];
    integer received[0:2];
    integer data_cam;
    integer data_index;
    integer data_size;
    integer address_index;
    integer cycles;
    integer timeout;
    logic pending = 1'b0;

    function automatic [15:0] payload(input integer cam, input integer index);
        payload = (index * 17) ^ (cam * 16'h5555);
    endfunction

    always @(posedge clk) begin
        if (!nrst) begin
            pending = 1'b0;
        end else begin
            cycles = cycles + 1;
            if (ahb.hreadyout) begin
                if (pending) begin
                    if (data_index != received[data_cam])
                        $fatal(1, "AG32 address/data order mismatch cam=%0d index=%0d expected=%0d",
                               data_cam, data_index, received[data_cam]);
                    if (data_size == 2) begin
                        if (ahb.hwdata !== {payload(data_cam, data_index + 1),
                                            payload(data_cam, data_index)})
                            $fatal(1, "AG32 32-bit payload mismatch cam=%0d index=%0d data=%h",
                                   data_cam, data_index, ahb.hwdata);
                        received[data_cam] = received[data_cam] + 2;
                    end else begin
                        if (address_index[0] == 0) begin
                            if (ahb.hwdata[15:0] !== payload(data_cam, data_index))
                                $fatal(1, "AG32 low halfword mismatch cam=%0d index=%0d",
                                       data_cam, data_index);
                        end else begin
                            if (ahb.hwdata[31:16] !== payload(data_cam, data_index))
                                $fatal(1, "AG32 high halfword mismatch cam=%0d index=%0d",
                                       data_cam, data_index);
                        end
                        received[data_cam] = received[data_cam] + 1;
                    end
                end

                pending = ahb.htrans[1];
                if (pending) begin
                    address_index = (ahb.haddr - 32'h20010000) >> 1;
                    data_cam = address_index / 10500;
                    data_index = address_index - data_cam * 10500;
                    if (data_cam > 2 || data_index != received[data_cam])
                        $fatal(1, "AG32 address mismatch cam=%0d index=%0d expected=%0d",
                               data_cam, data_index, received[data_cam]);
                    issued[data_cam] = issued[data_cam] + 1;
                    if ((ahb.hsize !== 3'b001 && ahb.hsize !== 3'b010) ||
                        ahb.hburst !== 3'b000 || !ahb.hwrite || !ahb.hsel)
                        $fatal(1, "AG32 AHB control mismatch size=%b burst=%b",
                               ahb.hsize, ahb.hburst);
                    if (ahb.hsize === 3'b010 && address_index[0] != 0)
                        $fatal(1, "AG32 unaligned 32-bit write address=%h", ahb.haddr);
                    data_size = ahb.hsize === 3'b010 ? 2 : 1;
                    if (issued[data_cam] <= 3)
                        $display("AG32 issued cam=%0d index=%0d addr=%h size=%0d",
                                 data_cam, data_index, ahb.haddr, data_size);
                end
            end
        end
    end

    task automatic send_words();
        for (integer index = 0; index < WORDS_PER_CAMERA; index = index + 1) begin
            for (integer cam = 0; cam < 3; cam = cam + 1) begin
                @(negedge clk);
                word_in.valid = 1'b1;
                word_in.sel = cam[1:0];
                word_in.d = payload(cam, index);
                word_in.frame_end = index == 996;
                sent[cam] = sent[cam] + 1;
            end
            @(posedge clk);
            word_in.valid = 1'b0;
            repeat(20) @(negedge clk);
        end
    endtask

    initial begin
        word_in = '0;
        cycles = 0;
        for (integer cam = 0; cam < 3; cam = cam + 1) begin
            sent[cam] = 0;
            issued[cam] = 0;
            received[cam] = 0;
        end

        wait (ag32.resetn_out);
        repeat(4) @(negedge clk);
        nrst = 1'b1;
        send_words();
        word_in.valid = 1'b0;

        timeout = 0;
        while ((received[0] != sent[0] || received[1] != sent[1] ||
                received[2] != sent[2] || pending) && timeout < 20000) begin
            @(negedge clk);
            timeout = timeout + 1;
        end
        if (timeout == 20000)
            $fatal(1, "AG32 AHB drain timeout issued=%0d/%0d/%0d received=%0d/%0d/%0d sent=%0d/%0d/%0d",
                   issued[0], issued[1], issued[2], received[0], received[1], received[2],
                   sent[0], sent[1], sent[2]);
        if (interrupts !== 3'b111 || frame_ends !== 3'b111)
            $fatal(1, "AG32 event mismatch chunks=%b frames=%b", interrupts, frame_ends);

        for (integer cam = 0; cam < 3; cam = cam + 1) begin
            if (ag32.sram[(32'h20010000 - 32'h20000000) / 4 +
                         (cam * 10500 + WORDS_PER_CAMERA - 2) / 2] !==
                {payload(cam, WORDS_PER_CAMERA - 1), payload(cam, WORDS_PER_CAMERA - 2)})
                $fatal(1, "AG32 SRAM final pair mismatch cam=%0d", cam);
        end

        $display("TB_AHB_PIPELINE_AG32 PASS: alta_rv32_top latency=%0d, 32-bit grouped writes, SRAM lanes, chunks and frame events",
                 SLAVE_LATENCY);
        $finish;
    end
endmodule
