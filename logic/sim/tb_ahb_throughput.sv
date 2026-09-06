`timescale 1ns/1ps

// Sustained three-camera AHB stress test at the active 160 MHz SYSCLK. The
// default source period is 16 SYSCLK cycles; PERIOD=12 is a higher sustained
// load and PERIOD=8 is an intentionally over-rate capacity bound. The shared
// SRAM bridge inserts random stalls and a configurable long stall burst.
// Override with +PERIOD=N to probe a different packed-word arrival rate;
// PERIOD=8 is intentionally an over-rate bound for this 3-phase master.
module TB_AHB_THROUGHPUT;
    localparam integer NWORDS = 10000;
    integer period_cfg;
    integer burst_cfg;
    integer burst_at;

    logic clk = 0, nrst = 0;
    always #3.125 clk = ~clk;

    u16 datas[3];
    boolean valids[3], frame_ends[3], data_readys[3];
    tdp18_port_if mems[3]();
    ahb_master_if ahb();
    logic interrupts[3], frame_toggles[3];

    AHB_MEM16x3_MASTER dut(
        .nRST(nrst), .SYSCLK(clk), .datas(datas), .data_valids(valids),
        .frame_ends(frame_ends), .data_readys(data_readys), .mems(mems), .ahb(ahb),
        .interrupts_out(interrupts), .frame_end_out(frame_toggles)
    );

`ifdef AGM_RAM9K_SIM
    // Use the registered 18-bit FIFO model when AGM_RAM9K_SIM is enabled,
    // matching the active physical path.
    for (genvar m = 0; m < 3; m = m + 1) begin : gen_agm_m9k
        TDP18x256_SINGLE_R mem_model(
            .clk(clk), .port(mems[m])
        );
    end
`else
    // Lightweight fallback for standalone quick compilation.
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
`endif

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

    integer source_idx[3], accepted[3], cycle_count, guard;
    integer qhead[3], qtail[3];
    integer max_pending[3];
    u16 expected[3][0:NWORDS-1];

    // AHB address and data phases are pipelined.  Track the accepted address
    // and verify its write data on the following cycle.
    logic pending_data;
    integer pending_ch;
    logic handshake_d[3];
    integer next_due[3];

    always @(posedge clk) begin
        if (nrst) begin
            for (integer ch = 0; ch < 3; ch = ch + 1) begin
                handshake_d[ch] = 1'b0;
                if (valids[ch] && data_readys[ch]) begin
                    if (source_idx[ch] >= NWORDS)
                        $fatal(1, "source %0d accepted too many words", ch);
                    expected[ch][qtail[ch]] = datas[ch];
                    qtail[ch] = qtail[ch] + 1;
                    source_idx[ch] = source_idx[ch] + 1;
                    handshake_d[ch] = 1'b1;
                end
            end
        end
    end

    always @(negedge clk) begin
        #1;
        if (nrst && ahb.hreadyout) begin
            if (pending_data) begin
                if (ahb.hwdata[15:0] !== expected[pending_ch][accepted[pending_ch]])
                    $fatal(1, "throughput data mismatch ch%0d index%0d got %h exp %h",
                           pending_ch, accepted[pending_ch], ahb.hwdata[15:0], expected[pending_ch][accepted[pending_ch]]);
                qhead[pending_ch] = qhead[pending_ch] + 1;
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
            for (integer ch = 0; ch < 3; ch = ch + 1) begin
                if ((qtail[ch] - qhead[ch]) > max_pending[ch])
                    max_pending[ch] = qtail[ch] - qhead[ch];
            end

            // Hold each source word until the current ready/valid handshake.
            // This is the same contract used by the BUSCLK-to-SYSCLK mailbox;
            // a source word is never silently discarded when the FIFO is full.
            for (integer ch = 0; ch < 3; ch = ch + 1) begin
                if (handshake_d[ch]) begin
                    valids[ch] = 1'b0;
                    frame_ends[ch] = 1'b0;
                    next_due[ch] = cycle_count + period_cfg;
                end else if (!valids[ch] && source_idx[ch] < NWORDS &&
                             cycle_count >= next_due[ch]) begin
                    datas[ch] = (16'h1000 * (ch + 1)) | (source_idx[ch] & 16'h0fff);
                    valids[ch] = 1'b1;
                    frame_ends[ch] = ((source_idx[ch] % 1000) == 999);
                end
            end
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
        source_idx = '{default:0}; accepted = '{default:0};
        qhead = '{default:0}; qtail = '{default:0};
        max_pending = '{default:0};
        handshake_d = '{default:0};
        next_due = '{default:0};
        next_due[1] = period_cfg / 3;
        next_due[2] = (period_cfg * 2) / 3;
        pending_data = 0;
        pending_ch = 0;
        repeat (5) @(posedge clk);
        nrst = 1;

        // Three independent 14-MHz-equivalent streams, phase shifted so the
        // arbiter sees all possible relative alignments. Words remain valid
        // until data_readys acknowledges them.
        cycle_count = 0;
        while ((source_idx[0] != NWORDS) || (source_idx[1] != NWORDS) ||
               (source_idx[2] != NWORDS)) begin
            @(negedge clk);
            cycle_count = cycle_count + 1;
            if (cycle_count > NWORDS*period_cfg + 200000)
                $fatal(1, "source issue timeout: %0d/%0d/%0d",
                       source_idx[0], source_idx[1], source_idx[2]);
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
        if ((source_idx[0] != NWORDS) || (source_idx[1] != NWORDS) || (source_idx[2] != NWORDS))
            $fatal(1, "source did not issue all words: %0d/%0d/%0d", source_idx[0], source_idx[1], source_idx[2]);
        $display("TB_AHB_THROUGHPUT PASS: period=%0d, %0d/%0d/%0d words; max pending=%0d/%0d/%0d",
                 period_cfg, accepted[0], accepted[1], accepted[2], max_pending[0], max_pending[1], max_pending[2]);
        $finish;
    end
endmodule
