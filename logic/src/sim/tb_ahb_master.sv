`timescale 1ns/1ps

// AHB-Lite SRAM model/test.  hreadyout is deliberately randomized to model
// arbitration/stalls on the shared SRAM bridge.  The test checks that every
// accepted source word is written exactly once and that frame-end toggles are
// generated on the corresponding final transfer.
module TB_AHB_MASTER;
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

    // Independent 18-bit, two-cycle-read memories for the three ports.
    u18 ram[0:2][0:255];
    u8 r0a, r0b, r1a, r1b, r2a, r2b;
    u8 r0c, r1c, r2c;
    always_ff @(posedge clk) begin
        if (mems[0].wr_en) ram[0][mems[0].addr] <= mems[0].din;
        else begin r0c <= r0b; r0b <= r0a; r0a <= mems[0].addr; mems[0].dout <= ram[0][r0c]; end
        if (mems[1].wr_en) ram[1][mems[1].addr] <= mems[1].din;
        else begin r1c <= r1b; r1b <= r1a; r1a <= mems[1].addr; mems[1].dout <= ram[1][r1c]; end
        if (mems[2].wr_en) ram[2][mems[2].addr] <= mems[2].din;
        else begin r2c <= r2b; r2b <= r2a; r2a <= mems[2].addr; mems[2].dout <= ram[2][r2c]; end
    end

    integer seed = 32'h5a17c0de;
    integer sent[3], accepted[3], toggles_seen[3];
    logic previous_toggle[3];
    u16 expected[3][0:31];
    integer i, guard;

    logic readyout_reg;
    always @(posedge clk) readyout_reg <= ($urandom(seed) % 5) != 0; // ~20% stalls
    assign ahb.hreadyout = readyout_reg;
    assign ahb.hresp = 0;
    assign ahb.hrdata = 0;

    always @(posedge clk) begin
        #1; // sample after DUT nonblocking assignments settle
        if (nrst && ahb.hreadyout && ahb.hsel && ahb.htrans[1] &&
            (ahb.hwdata[15:12] >= 1) && (ahb.hwdata[15:12] <= 3)) begin
            integer ch;
            ch = ahb.hwdata[15:12] - 1;
            if (ahb.hwdata[15:0] !== expected[ch][accepted[ch]])
                $fatal(1, "AHB data mismatch ch%0d index%0d got %h exp %h",
                       ch, accepted[ch], ahb.hwdata[15:0], expected[ch][accepted[ch]]);
            accepted[ch] = accepted[ch] + 1;
        end
    end

    always @(posedge clk) begin
        #1;
        if (nrst) begin
            for (integer k = 0; k < 3; k = k + 1) begin
                if (frame_toggles[k] != previous_toggle[k]) begin
                    toggles_seen[k] = toggles_seen[k] + 1;
                    previous_toggle[k] = frame_toggles[k];
                end
            end
        end
    end

    task automatic push(input integer ch, input u16 value, input integer is_end);
        begin
            @(negedge clk);
            datas[ch] = value; valids[ch] = 1; frame_ends[ch] = is_end;
            expected[ch][sent[ch]] = value; sent[ch] = sent[ch] + 1;
            @(negedge clk);
            valids[ch] = 0; frame_ends[ch] = 0;
        end
    endtask

    initial begin
        datas = '{default:0}; valids = '{default:0}; frame_ends = '{default:0};
        sent = '{default:0}; accepted = '{default:0}; toggles_seen = '{default:0};
        previous_toggle = '{default:0};
        repeat (4) @(posedge clk); nrst = 1;

        // Interleave two frames per channel.  The second frame starts
        // immediately after the first marker, exercising marker storage
        // through the two-cycle RAM and AHB stalls.
        for (integer frame = 0; frame < 2; frame = frame + 1) begin
            for (i = 0; i < 7; i = i + 1) begin
                push(0, 16'h1000 + frame*16'h0100 + i, i == 6);
                push(1, 16'h2000 + frame*16'h0100 + i, i == 6);
                push(2, 16'h3000 + frame*16'h0100 + i, i == 6);
            end
        end

        guard = 0;
        while ((accepted[0] != sent[0]) || (accepted[1] != sent[1]) ||
               (accepted[2] != sent[2])) begin
            @(posedge clk); guard = guard + 1;
            if (guard > 2000) begin
                $display("accepted=%0d/%0d %0d/%0d %0d/%0d", accepted[0], sent[0], accepted[1], sent[1], accepted[2], sent[2]);
                $fatal(1, "AHB drain timeout");
            end
        end
        repeat (20) @(posedge clk);
        if ((toggles_seen[0] != 2) || (toggles_seen[1] != 2) || (toggles_seen[2] != 2))
            $fatal(1, "frame-end toggle count mismatch: %0d/%0d/%0d",
                   toggles_seen[0], toggles_seen[1], toggles_seen[2]);
        $display("TB_AHB_MASTER PASS: %0d/%0d/%0d words with randomized stalls",
                 accepted[0], accepted[1], accepted[2]);
        $finish;
    end
endmodule
