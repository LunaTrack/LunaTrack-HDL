`timescale 1ns/1ps

// Sustained three-camera AHB stress test.  Each source emits one packed word
// every sixteen SYSCLK cycles, a conservative compressed-stream rate for a
// 14 MHz camera at 112 MHz SYSCLK.  The
// shared SRAM bridge inserts deterministic random stalls.
// Override with +PERIOD=N to probe a different packed-word arrival rate;
// PERIOD=8 is intentionally an over-rate bound for this 3-phase master.
module TB_AHB_THROUGHPUT;
    localparam integer NWORDS = 10000;
    integer period_cfg;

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
    u8 r0a, r0b, r0c, r1a, r1b, r1c, r2a, r2b, r2c;
    always_ff @(posedge clk) begin
        if (mems[0].wr_en) ram[0][mems[0].addr] <= mems[0].din;
        else begin r0c <= r0b; r0b <= r0a; r0a <= mems[0].addr; mems[0].dout <= ram[0][r0c]; end
        if (mems[1].wr_en) ram[1][mems[1].addr] <= mems[1].din;
        else begin r1c <= r1b; r1b <= r1a; r1a <= mems[1].addr; mems[1].dout <= ram[1][r1c]; end
        if (mems[2].wr_en) ram[2][mems[2].addr] <= mems[2].din;
        else begin r2c <= r2b; r2b <= r2a; r2a <= mems[2].addr; mems[2].dout <= ram[2][r2c]; end
    end

    integer seed = 32'h19c0ffee;
    logic readyout_reg = 1'b1;
    always @(posedge clk)
        readyout_reg <= ($urandom(seed) % 5) != 0; // 20% arbitrary stalls
    assign ahb.hreadyout = readyout_reg;
    assign ahb.hresp = 0;
    assign ahb.hrdata = 0;

    integer issued[3], accepted[3], cycle_count, guard;
    integer max_fifo[3], max_buf[3];
    u16 expected[3][0:NWORDS-1];

    // Address-phase acceptance is the point at which this AHB bridge samples
    // the registered write data.  Check every transfer for loss/reordering.
    always @(posedge clk) begin
        #1;
        if (nrst && ahb.hreadyout && ahb.hsel && ahb.htrans[1]) begin
            integer ch;
            ch = ahb.hwdata[15:12] - 1;
            if ((ch < 0) || (ch > 2))
                $fatal(1, "invalid channel tag in AHB data %h", ahb.hwdata[15:0]);
            if (ahb.hwdata[15:0] !== expected[ch][accepted[ch]])
                $fatal(1, "throughput data mismatch ch%0d index%0d got %h exp %h",
                       ch, accepted[ch], ahb.hwdata[15:0], expected[ch][accepted[ch]]);
            accepted[ch] = accepted[ch] + 1;
        end
        if (nrst) begin
            if (dut.genblk1[0].prefetcher.fifo_size > max_fifo[0]) max_fifo[0] = dut.genblk1[0].prefetcher.fifo_size;
            if (dut.genblk1[1].prefetcher.fifo_size > max_fifo[1]) max_fifo[1] = dut.genblk1[1].prefetcher.fifo_size;
            if (dut.genblk1[2].prefetcher.fifo_size > max_fifo[2]) max_fifo[2] = dut.genblk1[2].prefetcher.fifo_size;
            if (dut.genblk1[0].prefetcher.buf_cnt > max_buf[0]) max_buf[0] = dut.genblk1[0].prefetcher.buf_cnt;
            if (dut.genblk1[1].prefetcher.buf_cnt > max_buf[1]) max_buf[1] = dut.genblk1[1].prefetcher.buf_cnt;
            if (dut.genblk1[2].prefetcher.buf_cnt > max_buf[2]) max_buf[2] = dut.genblk1[2].prefetcher.buf_cnt;
        end
    end

    initial begin
        if (!$value$plusargs("PERIOD=%d", period_cfg))
            period_cfg = 16;
        datas = '{default:0}; valids = '{default:0}; frame_ends = '{default:0};
        issued = '{default:0}; accepted = '{default:0};
        max_fifo = '{default:0}; max_buf = '{default:0};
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
        $display("TB_AHB_THROUGHPUT PASS: period=%0d, %0d/%0d/%0d words; max fifo=%0d/%0d/%0d; max prefetch=%0d/%0d/%0d",
                 period_cfg, accepted[0], accepted[1], accepted[2], max_fifo[0], max_fifo[1], max_fifo[2],
                 max_buf[0], max_buf[1], max_buf[2]);
        $finish;
    end
endmodule
