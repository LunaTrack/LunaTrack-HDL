`timescale 1ns/1ps

// AHB test for the no-prefetch path.  The source side uses a normal
// ready/valid contract: each camera holds its word until data_readys[ch] is
// asserted.  This is the contract provided by the BUSCLK->SYSCLK mailbox.
module TB_AHB_DIRECT #(
    // 3 models alta_ram9k PORTB_OUTREG="yes"; 2 models "no".
    parameter integer MEM_READ_LATENCY = 3,
    // 11,000 exercises the 10,500-halfword per-camera address wrap.
    parameter integer NWORDS = 2000
);

    logic clk = 0, nrst = 0;
    always #2.5 clk = ~clk; // 200 MHz test clock

    u16 datas[3];
    boolean valids[3], frame_ends[3];
    boolean readys[3];
    tdp18_port_if mems[3]();
    ahb_master_if ahb();
    logic interrupts[3], frame_toggles[3];

    AHB_MEM16x3_MASTER #(
        .FIFO_MEM_READ_LATENCY(MEM_READ_LATENCY)
    ) dut(
        .nRST(nrst), .SYSCLK(clk), .datas(datas), .data_valids(valids),
        .frame_ends(frame_ends), .data_readys(readys), .mems(mems),
        .ahb(ahb), .interrupts_out(interrupts),
        .frame_end_out(frame_toggles)
    );

`ifdef AGM_RAM9K_SIM
    // The physical AHB-FIFO configuration: one 18-bit, output-registered
    // M9K port per camera.  alta_ram9k_icarus.sv is adapted from AGM's
    // alta_sim.v and is included by the regression command.
    for (genvar m = 0; m < 3; m++) begin : gen_agm_m9k
        TDP18x256_SINGLE_R mem_model(
            .clk(clk),
            .port(mems[m])
        );
    end
`else
    // Lightweight M9K B-port model.  The registered configuration supplies
    // a stable output after a read edge; the unregistered configuration
    // follows the held address combinationally.
    u18 ram[0:2][0:255];
    generate
        if (MEM_READ_LATENCY == 2) begin : gen_unregistered_bram
            for (genvar m = 0; m < 3; m++) begin : gen_mem
                always_ff @(posedge clk) begin
                    if (mems[m].wr_en)
                        ram[m][mems[m].addr] <= mems[m].din;
                end
                always_comb mems[m].dout = ram[m][mems[m].addr];
            end
        end else begin : gen_registered_bram
            for (genvar m = 0; m < 3; m++) begin : gen_mem
                always_ff @(posedge clk) begin
                    if (mems[m].wr_en)
                        ram[m][mems[m].addr] <= mems[m].din;
                    if (mems[m].rd_en)
                        mems[m].dout <= ram[m][mems[m].addr];
                end
            end
        end
    endgenerate
`endif

    integer seed = 32'h2b9e4a17;
    logic readyout_reg = 1'b1;
    integer stall_tick = 0;
    integer burst_left = 0;
    integer burst_at = 180;

    // Random 20% stalls plus two deterministic long arbitration bursts.
    always @(negedge clk) begin
        stall_tick = stall_tick + 1;
        if ($test$plusargs("NOSTALL")) begin
            readyout_reg <= 1'b1;
        end else if (burst_left > 0) begin
            readyout_reg <= 1'b0;
            burst_left = burst_left - 1;
        end else if (stall_tick == burst_at || stall_tick == burst_at + 900) begin
            readyout_reg <= 1'b0;
            burst_left = 31;
        end else begin
            readyout_reg <= (($urandom(seed) % 5) != 0);
        end
    end
    assign ahb.hreadyout = readyout_reg;
    assign ahb.hresp = 0;
    assign ahb.hrdata = 0;

    integer src_idx[3], accepted[3], toggles_seen[3];
    integer qhead[3], qtail[3];
    u16 expected_q[3][0:NWORDS-1];
    logic handshake_d[3];
    logic previous_toggle[3];
    integer guard;
    integer pending_ch;
    logic pending_data;

    function automatic [15:0] source_word(input integer ch, input integer idx);
        source_word = (16'h1000 * (ch + 1)) ^ (idx * 16'h003d);
    endfunction

    // Drive a stable word continuously.  The word index advances only after
    // the AHB controller raises the matching ready signal at a clock edge.
    always @* begin
        for (integer ch = 0; ch < 3; ch = ch + 1) begin
            valids[ch] = (src_idx[ch] < NWORDS);
            datas[ch] = source_word(ch, src_idx[ch]);
            frame_ends[ch] = valids[ch] && ((src_idx[ch] % 500) == 499);
        end
    end

    always @(posedge clk) begin
        if (nrst) begin
            for (integer ch = 0; ch < 3; ch = ch + 1) begin
                if (valids[ch] && readys[ch]) begin
                    expected_q[ch][qtail[ch]] = datas[ch];
                    qtail[ch] = qtail[ch] + 1;
                    handshake_d[ch] = 1'b1;
                end
                else
                    handshake_d[ch] = 1'b0;
            end
        end
    end

    // Change the source word only on the falling edge after the handshake;
    // this keeps data/valid stable throughout the complete accepting edge.
    always @(negedge clk) begin
        if (nrst)
            for (integer ch = 0; ch < 3; ch = ch + 1)
                if (handshake_d[ch])
                    src_idx[ch] = src_idx[ch] + 1;
    end

    // Queue each source word at the ready/valid handshake and compare it
    // when the corresponding pipelined AHB data phase completes.
    always @(posedge clk) begin
        if (nrst) begin
            if (pending_data && ahb.hreadyout) begin
                if (qhead[pending_ch] >= qtail[pending_ch])
                    $fatal(1, "AHB completed an unqueued transfer ch%0d", pending_ch);
                if (ahb.hwdata[15:0] !== expected_q[pending_ch][qhead[pending_ch]])
                    $fatal(1, "AHB mismatch ch%0d index%0d got %h expected %h",
                           pending_ch, qhead[pending_ch], ahb.hwdata[15:0],
                           expected_q[pending_ch][qhead[pending_ch]]);
                qhead[pending_ch] = qhead[pending_ch] + 1;
                accepted[pending_ch] = accepted[pending_ch] + 1;
            end
            if (ahb.hreadyout)
                pending_data = ahb.hsel && ahb.htrans[1];
            if (ahb.hreadyout && pending_data) begin
                pending_ch = ahb.haddr[15:1] / 10500;
                if ((pending_ch < 0) || (pending_ch > 2))
                    $fatal(1, "invalid AHB address %h", ahb.haddr);
            end
        end
    end

    always @(posedge clk) begin
        #0.4;
        if (nrst) begin
            for (integer ch = 0; ch < 3; ch = ch + 1) begin
                if (frame_toggles[ch] != previous_toggle[ch]) begin
                    toggles_seen[ch] = toggles_seen[ch] + 1;
                    previous_toggle[ch] = frame_toggles[ch];
                end
            end
        end
    end

    initial begin
        src_idx = '{default:0};
        accepted = '{default:0};
        qhead = '{default:0};
        qtail = '{default:0};
        handshake_d = '{default:0};
        toggles_seen = '{default:0};
        previous_toggle = '{default:0};
        pending_data = 0;
        pending_ch = 0;

        repeat (8) @(posedge clk);
        @(negedge clk);
        nrst = 1;

        guard = 0;
        while ((src_idx[0] != NWORDS) || (src_idx[1] != NWORDS) ||
               (src_idx[2] != NWORDS) || (accepted[0] != NWORDS) ||
               (accepted[1] != NWORDS) || (accepted[2] != NWORDS)) begin
            @(posedge clk);
            guard = guard + 1;
            if (guard > 200000)
                $fatal(1, "direct AHB timeout src=%0d/%0d/%0d accepted=%0d/%0d/%0d q=%0d/%0d/%0d addr/data=%b/%b hready=%b",
                       src_idx[0], src_idx[1], src_idx[2], accepted[0],
                       accepted[1], accepted[2], qtail[0], qtail[1], qtail[2],
                       dut.addr_valid, dut.data_valid, ahb.hreadyout);
        end
        repeat (20) @(posedge clk);
        if ((toggles_seen[0] != (NWORDS / 500)) ||
            (toggles_seen[1] != (NWORDS / 500)) ||
            (toggles_seen[2] != (NWORDS / 500)))
            $fatal(1, "frame-end toggle mismatch %0d/%0d/%0d",
                   toggles_seen[0], toggles_seen[1], toggles_seen[2]);
        $display("TB_AHB_DIRECT PASS: %0d/%0d/%0d words with held-valid stalls",
                 accepted[0], accepted[1], accepted[2]);
        $finish;
    end
endmodule
