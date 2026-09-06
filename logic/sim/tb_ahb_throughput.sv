`timescale 1ns/1ps

// Sustained three-camera AHB stress test.  The default source period is 16
// SYSCLK cycles; +PERIOD=7 approximates one Rice16 word per pixel at
// 14 MHz PCLK / 96 MHz SYSCLK.  The shared SRAM bridge inserts random stalls.
// Override with +PERIOD=N to probe a different packed-word arrival rate;
// PERIOD=8 is intentionally an over-rate bound for this 3-phase master.
module TB_AHB_THROUGHPUT;
    localparam integer NWORDS = 10000;
    integer period_cfg;
    integer burst_cfg;
    integer burst_at;

    logic clk = 0, nrst = 0;
    always #5 clk = ~clk;

    u16 datas[3];
    boolean valids[3], frame_ends[3];
    tdp18_port_if mems[3]();
    ahb_master_if ahb();
    logic interrupts[3], frame_toggles[3];

    AHB_MEM16x3_MASTER dut(
        .nRST(nrst), .SYSCLK(clk), .datas(datas), .data_valids(valids),
        .frame_ends(frame_ends), .mems(mems), .ahb(ahb),
        .interrupts_out(interrupts), .frame_end_out(frame_toggles)
    );

    // Independent 18-bit, two-cycle-read memories.
    u18 ram[0:2][0:255];
    u8 read_addr0 = 0, read_addr1 = 0, read_addr2 = 0;
    logic read_pending0 = 0, read_pending1 = 0, read_pending2 = 0;
    always_ff @(posedge clk) begin
        if (mems[0].wr_en) ram[0][mems[0].addr] <= mems[0].din;
        if (read_pending0) mems[0].dout <= ram[0][read_addr0];
        read_pending0 <= mems[0].rd_en;
        if (mems[0].rd_en) read_addr0 <= mems[0].addr;
        if (mems[1].wr_en) ram[1][mems[1].addr] <= mems[1].din;
        if (read_pending1) mems[1].dout <= ram[1][read_addr1];
        read_pending1 <= mems[1].rd_en;
        if (mems[1].rd_en) read_addr1 <= mems[1].addr;
        if (mems[2].wr_en) ram[2][mems[2].addr] <= mems[2].din;
        if (read_pending2) mems[2].dout <= ram[2][read_addr2];
        read_pending2 <= mems[2].rd_en;
        if (mems[2].rd_en) read_addr2 <= mems[2].addr;
    end

    integer seed = 32'h19c0ffee;
    logic readyout_reg = 1'b1;
    integer burst_left = 0;
    integer stall_tick = 0;
    logic burst_done = 0;
    always @(negedge clk) begin
        stall_tick = stall_tick + 1;
        if (burst_left > 0) begin
            readyout_reg <= 1'b0;
            burst_left = burst_left - 1;
        end else if ((burst_cfg > 0) && (burst_at >= 0) && !burst_done &&
                     (stall_tick >= burst_at)) begin
            readyout_reg <= 1'b0;
            burst_left = burst_cfg - 1;
            burst_done = 1;
        end else if (($urandom(seed) % 5) == 0) begin
            readyout_reg <= 1'b0; // 20% arbitrary stalls
        end else begin
            readyout_reg <= 1'b1;
        end
    end
    assign ahb.hreadyout = readyout_reg;
    assign ahb.hresp = 0;
    assign ahb.hrdata = 0;

    integer issued[3], accepted[3], cycle_count, guard;
    integer max_fifo[3];
    u16 expected[3][0:NWORDS-1];

    // AHB address and data phases are pipelined.  Track the accepted address
    // and verify its write data on the following cycle.
    logic pending_data;
    integer pending_ch;
    always @(negedge clk) begin
        #1;
        if (nrst && ahb.hreadyout) begin
            if (pending_data) begin
                if (ahb.hwdata[15:0] !== expected[pending_ch][accepted[pending_ch]])
                    $fatal(1, "throughput data mismatch ch%0d index%0d got %h exp %h",
                           pending_ch, accepted[pending_ch], ahb.hwdata[15:0], expected[pending_ch][accepted[pending_ch]]);
                accepted[pending_ch] = accepted[pending_ch] + 1;
            end
            pending_data = ahb.hsel && ahb.htrans[1];
            if (pending_data) begin
                pending_ch = ahb.haddr[15:1] / 10500;
                if ((pending_ch < 0) || (pending_ch > 2))
                    $fatal(1, "invalid AHB address %h", ahb.haddr);
            end
        end
        if (nrst) begin
            if (dut.skid_counts[0] > max_fifo[0]) max_fifo[0] = dut.skid_counts[0];
            if (dut.skid_counts[1] > max_fifo[1]) max_fifo[1] = dut.skid_counts[1];
            if (dut.skid_counts[2] > max_fifo[2]) max_fifo[2] = dut.skid_counts[2];
            if (dut.skid_overflow[0] || dut.skid_overflow[1] || dut.skid_overflow[2])
                $fatal(1, "M9K staging FIFO overflow at tick %0d counts=%0d/%0d/%0d",
                       stall_tick, dut.skid_counts[0], dut.skid_counts[1], dut.skid_counts[2]);
        end
    end

    initial begin
        if (!$value$plusargs("PERIOD=%d", period_cfg))
            period_cfg = 16;
        if (!$value$plusargs("BURST=%d", burst_cfg))
            burst_cfg = 0;
        if (!$value$plusargs("BURST_AT=%d", burst_at))
            burst_at = -1;
        if (!$value$plusargs("SEED=%d", seed))
            seed = 32'h19c0ffee;
        datas = '{default:0}; valids = '{default:0}; frame_ends = '{default:0};
        issued = '{default:0}; accepted = '{default:0};
        max_fifo = '{default:0};
        pending_data = 0;
        pending_ch = 0;
        repeat (5) @(posedge clk);
        nrst = 1;

        // Three independent 14-MHz-equivalent streams, phase shifted so the
        // arbiter sees all possible relative alignments.
        for (cycle_count = 0; cycle_count < NWORDS*period_cfg + period_cfg; cycle_count = cycle_count + 1) begin
            @(negedge clk);
            valids = '{default:0};
            frame_ends = '{default:0};
            for (integer ch = 0; ch < 3; ch = ch + 1) begin
                if ((cycle_count >= ch) && (((cycle_count - ch) % period_cfg) == 0) && (issued[ch] < NWORDS)) begin
                    datas[ch] = (16'h1000 * (ch + 1)) | (issued[ch] & 16'h0fff);
                    expected[ch][issued[ch]] = datas[ch];
                    valids[ch] = 1;
                    frame_ends[ch] = ((issued[ch] % 1000) == 999);
                    issued[ch] = issued[ch] + 1;
                end
            end
        end
        @(negedge clk);
        valids = '{default:0};
        frame_ends = '{default:0};

        guard = 0;
        while ((accepted[0] != NWORDS) || (accepted[1] != NWORDS) || (accepted[2] != NWORDS)) begin
            @(posedge clk);
            guard = guard + 1;
            if (guard > 200000)
                $fatal(1, "throughput drain timeout: accepted %0d/%0d/%0d",
                       accepted[0], accepted[1], accepted[2]);
        end
        repeat (20) @(posedge clk);
        if ((issued[0] != NWORDS) || (issued[1] != NWORDS) || (issued[2] != NWORDS))
            $fatal(1, "source did not issue all words: %0d/%0d/%0d", issued[0], issued[1], issued[2]);
        $display("TB_AHB_THROUGHPUT PASS: period=%0d, %0d/%0d/%0d words; max skid=%0d/%0d/%0d",
                 period_cfg, accepted[0], accepted[1], accepted[2], max_fifo[0], max_fifo[1], max_fifo[2]);
        $finish;
    end
endmodule
