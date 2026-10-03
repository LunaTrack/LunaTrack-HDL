`timescale 1ns/1ps
module TB_HEADLESS_TEST;
    logic clk = 0;
    always #3.125 clk = ~clk;
    logic resetn = 0, capture = 0;
    logic [1:0] mem_trans = 0;
    logic mem_write = 0;
    logic [31:0] mem_address = 0, mem_data = 0;
    logic [31:0] value;
    wire [31:0] mem_read;
    wire mem_ready, mem_response;
    wire [2:0] chunks, frames;
    wire stopped, hsel, hready, hwrite;
    wire [1:0] htrans;
    wire [2:0] hsize, hburst;
    wire [31:0] haddr, hwdata;
    logic force_stall = 0;
    logic pending_write = 0;
    logic [31:0] pending_address;
    logic [2:0] pending_size;
    integer wait_cycles = 0;
    wire slave_ready = !force_stall && (!pending_write || wait_cycles == 0);
    integer written [0:2];
    integer completed [0:2];
    integer frame_words [0:2];
    logic [2:0] previous_chunks = 0, previous_frames = 0;
    logic [15:0] memory [0:31499];
    integer restarts = 0;
    packed16_t prior_raw_word;
    logic capture_nrst_before_edge;
    logic prior_raw_word_valid;

    HEADLESS_MAIN dut(
        .sys_clock(clk), .resetn(resetn), .cam_stabilized(capture), .xclk_period(32'd8),
        .mem_ahb_htrans(mem_trans), .mem_ahb_hready(mem_ready), .mem_ahb_hwrite(mem_write),
        .mem_ahb_haddr(mem_address), .mem_ahb_hsize(3'd2), .mem_ahb_hwdata(mem_data),
        .mem_ahb_hreadyout(mem_ready), .mem_ahb_hresp(mem_response), .mem_ahb_hrdata(mem_read),
        .cambuf_int0_in(chunks[0]), .cambuf_int1_in(chunks[1]), .cambuf_int2_in(chunks[2]),
        .cam_frame_end0_in(frames[0]), .cam_frame_end1_in(frames[1]), .cam_frame_end2_in(frames[2]),
        .capture_stopped_in(stopped), .slave_ahb_hsel(hsel), .slave_ahb_hready(hready),
        .slave_ahb_htrans(htrans), .slave_ahb_hsize(hsize), .slave_ahb_hburst(hburst),
        .slave_ahb_hwrite(hwrite), .slave_ahb_haddr(haddr), .slave_ahb_hwdata(hwdata),
        .slave_ahb_hreadyout(slave_ready), .slave_ahb_hresp(1'b0), .slave_ahb_hrdata(32'd0)
    );

    function automatic logic [15:0] seed(input integer stream);
        case (stream)
            0: seed = 16'h1D0F;
            1: seed = 16'h2A5B;
            default: seed = 16'h5A31;
        endcase
    endfunction

    task automatic compare_halfword(input integer stream, input logic [15:0] data);
        integer offset, pattern;
        logic [15:0] expected;
        begin
            offset = written[stream] % 700;
            pattern = (written[stream] / 700) % 32;
            case (offset)
                0: expected = 16'hD000 | stream;
                1: expected = 16'hC000 | pattern;
                2: expected = 16'hA000 | (stream << 5) | pattern;
                default: expected = seed(stream) ^ (pattern << 8) ^ offset;
            endcase
            if (data !== expected)
                $fatal(1, "payload mismatch stream=%0d word=%0d got=%h expected=%h", stream, written[stream], data, expected);
            memory[stream * 10500 + written[stream] % 10500] = data;
            written[stream] = written[stream] + 1;
        end
    endtask

    // Test software independently encodes ABI2's registered control values:
    // cadence cycles become max(cycles, 1) - 1, while burst counts use a
    // modulo-22-bit terminal. Reads return these encoded values directly.
    function automatic logic [31:0] encode_mmio_value(
        input integer byte_offset,
        input logic [31:0] raw_value
    );
        begin
            case (byte_offset & 8'hFF)
                8'h10: encode_mmio_value = raw_value[15:0] == 0 ? 32'd0 :
                    {16'd0, raw_value[15:0] - 16'd1};
                8'h2C, 8'h30: encode_mmio_value =
                    {10'd0, raw_value[21:0] - 22'd1};
                default: encode_mmio_value = raw_value;
            endcase
        end
    endfunction

    // Data phase is stalled for ten cycles, with lane masks independent of DUT.
    always @(posedge clk) begin : slave_model
        integer stream;
        logic [31:0] expected_address;
        if (!resetn) begin
            pending_write <= 0;
            wait_cycles <= 0;
        end else begin
            if (pending_write && wait_cycles != 0 && !force_stall)
                wait_cycles <= wait_cycles - 1;
            else if (pending_write && slave_ready) begin
                stream = (pending_address - 32'h20010000) / 21000;
                if (stream < 0 || stream > 2) $fatal(1, "bad stream address %h", pending_address);
                expected_address = 32'h20010000 + stream * 21000 + (written[stream] % 10500) * 2;
                if (pending_address !== expected_address)
                    $fatal(1, "address mismatch got=%h expected=%h", pending_address, expected_address);
                if (pending_size == 3'd2) begin
                    if (pending_address[1:0] != 0) $fatal(1, "unaligned word transfer");
                    compare_halfword(stream, hwdata[15:0]);
                    compare_halfword(stream, hwdata[31:16]);
                end else if (pending_size == 3'd1) begin
                    compare_halfword(stream, pending_address[1] ? hwdata[31:16] : hwdata[15:0]);
                end else $fatal(1, "unsupported transfer size");
                pending_write <= 0;
            end
            if (slave_ready && hsel && hready && htrans[1] && hwrite) begin
                pending_address <= haddr;
                pending_size <= hsize;
                pending_write <= 1;
                wait_cycles <= 10;
            end
        end
    end

    // Capture reset can release on a SYSCLK edge.  Record whether it was
    // already released before the following producer clock edge, so the
    // registered-bundle assertion does not treat reset release as a source
    // sample.
    always @(negedge clk)
        capture_nrst_before_edge = dut.capture_nrst;

    // The producer now has a deliberate one-SYSCLK boundary register.  It must
    // forward the preceding source bundle after reset is released and clear a
    // queued valid word as soon as capture reset asserts for STOP.  Record the
    // raw bundle at each edge after checking the previously sampled bundle.
    always @(posedge clk) begin : producer_boundary_check
        packed16_t current_raw_word;
        current_raw_word = dut.producer.raw_word;
        #0.2;
        if (!dut.capture_nrst) begin
            if (dut.producer.word_out[3])
                $fatal(1, "queued producer word survived capture reset");
            prior_raw_word_valid = 1'b0;
        end else begin
            if (capture_nrst_before_edge && prior_raw_word_valid &&
                dut.producer.word_out !== prior_raw_word)
                $fatal(1, "producer boundary mismatch raw=%h output=%h", prior_raw_word,
                   dut.producer.word_out);
            prior_raw_word = current_raw_word;
            prior_raw_word_valid = capture_nrst_before_edge;
        end
    end

    always @(posedge clk) begin
        #0.2;
        if (!dut.writer_nrst) begin
            if (pending_write) $fatal(1, "writer reset interrupted an AHB transaction");
            previous_chunks = 0;
            previous_frames = 0;
            for (integer stream = 0; stream < 3; stream++) begin
                written[stream] = 0;
                completed[stream] = 0;
            end
        end else begin
            for (integer stream = 0; stream < 3; stream++) begin
                if (chunks[stream] != previous_chunks[stream]) begin
                    completed[stream] = completed[stream] + 1;
                    if (written[stream] != completed[stream] * 700)
                        $fatal(1, "chunk published before last SRAM write");
                    if (frames[stream] !== ((completed[stream] * 700 / frame_words[stream]) % 2))
                        $fatal(1, "frame snapshot mismatch stream=%0d chunk=%0d", stream, completed[stream]);
                end else if (frames[stream] != previous_frames[stream]) begin
                    $fatal(1, "frame snapshot changed without chunk completion");
                end
            end
            previous_chunks = chunks;
            previous_frames = frames;
        end
    end

    task automatic write_register(input integer offset, input logic [31:0] value);
        begin
            while (!mem_ready) @(negedge clk);
            @(negedge clk); mem_trans = 2'b10; mem_write = 1; mem_address = 32'h60000000 + offset;
            @(posedge clk); #0.2; // Address accepted.
            @(negedge clk); mem_trans = 0; mem_write = 0;
            mem_data = encode_mmio_value(offset, value);
            while (!mem_ready) @(negedge clk);
            @(posedge clk); #0.2; // Buffered write commits on aggregate HREADY.
            @(negedge clk); mem_data = 0;
        end
    endtask

    task automatic read_register(input integer offset, output logic [31:0] value);
        integer stalls;
        begin
            while (!mem_ready) @(negedge clk);
            @(negedge clk); mem_trans = 2'b10; mem_write = 0; mem_address = 32'h60000000 + offset;
            @(posedge clk); #0.2; // Address accepted.
            @(negedge clk); mem_trans = 0;
            stalls = 0;
            while (!mem_ready && stalls < 10) begin
                @(negedge clk); stalls = stalls + 1;
            end
            if (!mem_ready || stalls != 2) $fatal(1, "diagnostic read wait states stalls=%d", stalls);
            value = mem_read;
        end
    endtask

    task automatic check_word_register(
        input integer word_index,
        input logic [31:0] expected_value
    );
        logic [31:0] actual_value;
        begin
            read_register(word_index * 4, actual_value);
            if (actual_value !== expected_value)
                $fatal(1, "diagnostic word offset %02h got=%h expected=%h",
                       word_index, actual_value, expected_value);
        end
    endtask

    task automatic check_read_write_pipeline;
        begin
            // Hold the following write address while the read owns HREADYOUT
            // low. It must be accepted only after the read returns its
            // captured signature, then capture its own data in stage one.
            while (!mem_ready) @(negedge clk);
            @(negedge clk); mem_trans = 2'b10; mem_write = 0; mem_address = 32'h60000008;
            @(posedge clk); #0.2;
            @(negedge clk);
            if (mem_ready) $fatal(1, "diagnostic read did not stall");
            mem_trans = 2'b10; mem_write = 1; mem_address = 32'h60000010;
            @(posedge clk); #0.2;
            @(negedge clk);
            if (mem_ready) $fatal(1, "diagnostic read did not retain its second wait state");
            @(posedge clk); #0.2;
            @(negedge clk);
            if (!mem_ready || mem_read !== 32'h484C0002)
                $fatal(1, "stalled read used following write address");
            @(posedge clk); #0.2; // Accept the held write address.
            @(negedge clk); mem_trans = 0; mem_write = 0;
            mem_data = encode_mmio_value('h10, 32'd83);
            while (!mem_ready) @(negedge clk);
            @(posedge clk); #0.2; // Commit after the buffered response.
            @(negedge clk); mem_data = 0;
            read_register('h10, value);
            if (value !== 82) $fatal(1, "write after stalled read lost encoded data phase");

            // Adjacent completed write/read transactions must use distinct
            // selector and data snapshots.
            write_register('h10, 32'd85);
            read_register('h10, value);
            if (value !== 84) $fatal(1, "adjacent write/read lost buffered HWDATA");

            // Upper address bits alias inside the SoC-selected FPGA window;
            // the diagnostic slave keeps only HADDR[7:2].
            write_register('h110, 32'd99);
            read_register('h10, value);
            if (value !== 98) $fatal(1, "high-address register alias was not decoded");
            write_register('h20, 32'd99);
            read_register('h108, value);
            if (value !== 32'h484C0002) $fatal(1, "high-address signature alias was not decoded");

            // IDLE and BUSY phases do not select the diagnostic slave even
            // when HADDR/HWRITE/HWDATA look like an otherwise valid access.
            @(negedge clk); mem_trans = 2'b00; mem_write = 1;
            mem_address = 32'h60000110;
            @(negedge clk); mem_trans = 2'b01; mem_write = 1;
            mem_address = 32'h60000110; mem_data = 32'd1234;
            @(negedge clk); mem_trans = 2'b00; mem_write = 0; mem_data = 0;
            repeat (2) @(negedge clk);
            if (!mem_ready || mem_read !== 32'h484C0002)
                $fatal(1, "unaccepted IDLE/BUSY phase changed diagnostic read state");
            @(negedge clk); mem_trans = 2'b00; mem_write = 0;
            mem_address = 32'h60000110;
            repeat (2) @(negedge clk);
            if (!mem_ready || mem_read !== 32'h484C0002)
                $fatal(1, "unaccepted IDLE read changed the diagnostic response");
            read_register('h10, value);
            if (value !== 98) $fatal(1, "unaccepted IDLE/BUSY write changed a register");

            write_register('h1FC, 32'd77);
            read_register('h3C, value);
            if (value !== 32'd1) $fatal(1, "invalid offset write was not rejected");
            read_register('h1FC, value);
            if (value !== 32'd0) $fatal(1, "invalid offset read was not zero");
        end
    endtask

    task automatic check_back_to_back_config_writes;
        begin
            // Consecutive writes to distinct banks each retain their own
            // captured selector and 32-bit data buffer.
            write_register('h10, 32'd64);
            write_register('h14, 32'd7);
            write_register('h18, 32'd19);

            check_word_register('h04, 32'd63);
            check_word_register('h05, 32'd7);
            check_word_register('h06, 32'd19);
        end
    endtask

    task automatic check_diagnostic_read_map;
        integer word_index;
        logic [31:0] actual_value;
        begin
            // Check each implemented bank through its public byte address.
            check_word_register('h00, 32'd8);
            check_word_register('h01, 32'd0);
            check_word_register('h02, 32'h484C0002);
            read_register('h0C, actual_value);
            if (actual_value == 0)
                $fatal(1, "cycle counter register did not return live data");
            check_word_register('h04, 32'd63);
            check_word_register('h05, 32'd7);
            check_word_register('h06, 32'd19);
            check_word_register('h07, 32'd0);
            check_word_register('h08, 32'd99);
            check_word_register('h09, 32'd15833);
            check_word_register('h0A, 32'd15833);
            check_word_register('h0B, 32'h003fffff);
            check_word_register('h0C, 32'h003fffff);
            check_word_register('h0D, 32'd0);
            check_word_register('h0F, 32'd1);
            check_word_register('h10, 32'd0);
            check_word_register('h11, 32'd0);
            check_word_register('h12, 32'd0);
            check_word_register('h13, 32'd0);
            check_word_register('h14, 32'd0);
            check_word_register('h15, 32'd0);

            // 0x0E and the entire 0x16..0x3F tail are reserved. These checks
            // deliberately sweep addresses and expected values without
            // inspecting the selector encoding.
            check_word_register('h0E, 32'd0);
            for (word_index = 'h16; word_index <= 'h3F; word_index = word_index + 1)
                check_word_register(word_index, 32'd0);
        end
    endtask

    task automatic check_dynamic_read_snapshot;
        logic [31:0] previous_data;
        logic [31:0] captured_cycle;
        begin
            previous_data = mem_read;
            @(negedge clk); mem_trans = 2'b10; mem_write = 0;
            mem_address = 32'h6000000C;
            @(posedge clk); // Accept the cycle-counter read address.
            @(negedge clk); mem_trans = 2'b00;
            if (dut.diagnostic.transfer_stage1_pending !== 1'b1)
                $fatal(1, "cycle-counter read address was not accepted");
            @(posedge clk); // Capture the dynamic register in read stage one.
            @(negedge clk); // Observe the registered stage after nonblocking updates.
            captured_cycle = dut.diagnostic.read_encoded_data;
            if (dut.diagnostic.transfer_stage2_pending !== 1'b1 ||
                mem_read !== previous_data) begin
                $fatal(1, "read data changed before the final reconstruction stage");
            end
            @(posedge clk); // Reconstruct and publish the captured value.
            @(negedge clk); // Observe the final HRDATA update after nonblocking updates.
            if (mem_read !== captured_cycle || !mem_ready ||
                dut.diagnostic.cycle_count <= captured_cycle)
                $fatal(1, "dynamic register snapshot changed across read stages");
        end
    endtask

    task automatic check_reversible_controls;
        begin
            // The diagnostic bank stores period and burst controls in the
            // producer's reload/terminal representation. These endpoint
            // round trips must preserve the independent ABI2 encodings.
            write_register('h10, 32'd0);
            read_register('h10, value);
            if (value !== 32'd0) $fatal(1, "period zero round trip");
            write_register('h10, 32'd1);
            read_register('h10, value);
            if (value !== 32'd0) $fatal(1, "period one preload round trip");
            write_register('h10, 32'd65535);
            read_register('h10, value);
            if (value !== 32'd65534) $fatal(1, "period 65535 preload round trip");

            write_register('h2C, 32'd0);
            write_register('h30, 32'd0);
            read_register('h2C, value);
            if (value !== 32'h003fffff) $fatal(1, "zero burst window terminal round trip");
            read_register('h30, value);
            if (value !== 32'h003fffff) $fatal(1, "zero burst active terminal round trip");

            write_register('h2C, 32'd1);
            write_register('h30, 32'd1);
            read_register('h2C, value);
            if (value !== 32'd0) $fatal(1, "unit burst window terminal round trip");
            read_register('h30, value);
            if (value !== 32'd0) $fatal(1, "unit burst active terminal round trip");

            write_register('h2C, 32'h003fffff);
            write_register('h30, 32'h003fffff);
            read_register('h2C, value);
            if (value !== 32'h003ffffe) $fatal(1, "maximum burst window terminal round trip");
            read_register('h30, value);
            if (value !== 32'h003ffffe) $fatal(1, "maximum burst active terminal round trip");

            write_register('h34, 32'd1);
            read_register('h34, value);
            if (value !== 32'd1) $fatal(1, "one-chunk limit round trip");
            write_register('h34, 32'd255);
            read_register('h34, value);
            if (value !== 32'd255) $fatal(1, "maximum finite limit round trip");
            write_register('h34, 32'd0);
            read_register('h34, value);
            if (value !== 32'd0) $fatal(1, "unlimited limit round trip");

            // Restore the default unlimited continuous-burst setting. The
            // next profile will set its cadence and stream controls explicitly.
            write_register('h2C, 32'd0);
            write_register('h30, 32'd0);
        end
    endtask

    task automatic await_stopped(input logic expected);
        integer cycles;
        begin
            cycles = 0;
            while (stopped !== expected && cycles < 10000) begin
                @(negedge clk); cycles = cycles + 1;
            end
            if (stopped !== expected) $fatal(1, "capture handshake timeout expected=%b", expected);
        end
    endtask

    task automatic configure(input integer limit, input integer skew,
                             input integer frame0, input integer frame1, input integer frame2);
        begin
            await_stopped(1);
            frame_words[0] = frame0; frame_words[1] = frame1; frame_words[2] = frame2;
            write_register('h10, 64);
            // Runtime rates use reduced fractions so the headless producer
            // exercises the compact 8-bit remainder/denominator path.
            write_register('h14, 7);
            write_register('h18, 19);
            read_register('h14, value);
            if (value !== 32'd7) $fatal(1, "fraction remainder register");
            read_register('h18, value);
            if (value !== 32'd19) $fatal(1, "fraction denominator register");
            write_register('h1C, skew);
            write_register('h20, frame0); write_register('h24, frame1); write_register('h28, frame2);
            write_register('h34, limit);
            read_register('h1C, value);
            if (value !== skew) $fatal(1, "stream skew register readback");
            read_register('h20, value);
            if (value !== frame0) $fatal(1, "frame words0 register readback");
            read_register('h24, value);
            if (value !== frame1) $fatal(1, "frame words1 register readback");
            read_register('h28, value);
            if (value !== frame2) $fatal(1, "frame words2 register readback");
            read_register('h34, value);
            if (value !== limit) $fatal(1, "max chunks register readback");
        end
    endtask

    task automatic run_complete(input integer limit);
        integer cycles;
        begin
            @(negedge clk); capture = 1;
            await_stopped(0);
            cycles = 0;
            while ((completed[0] < limit || completed[1] < limit || completed[2] < limit) && cycles < 4000000) begin
                @(negedge clk); cycles = cycles + 1;
            end
            if (completed[0] != limit || completed[1] != limit || completed[2] != limit)
                $fatal(1, "finite producer completion mismatch");
            if (limit != 0) begin
                repeat (16) @(negedge clk);
                for (integer stream = 0; stream < 3; stream++) begin
                    if (dut.producer.allow_chunk[stream] !== 1'b0 ||
                        dut.producer.chunk_index[stream] !== limit[7:0] ||
                        dut.producer.chunk_word[stream] !== 10'd0)
                        $fatal(1, "finite producer emitted beyond limit stream=%0d limit=%0d",
                               stream, limit);
                end
            end
            @(negedge clk); capture = 0;
            await_stopped(1);
            restarts = restarts + 1;
        end
    endtask

    initial begin
        frame_words[0] = 15833; frame_words[1] = 15833; frame_words[2] = 15833;
        repeat (8) @(negedge clk);
        resetn = 1;
        await_stopped(1);
        read_register('h00, value); if (value !== 8) $fatal(1, "XCLK register");
        read_register('h08, value); if (value !== 32'h484C0002) $fatal(1, "headless ABI register");
        check_read_write_pipeline();
        check_back_to_back_config_writes();
        check_dynamic_read_snapshot();
        check_diagnostic_read_map();
        check_reversible_controls();
        configure(1, 0, 701, 1400, 1399);
        run_complete(1);
        configure(4, 0, 701, 1400, 1399);
        run_complete(4);
        configure(17, 1, 10501, 14000, 17500);
        run_complete(17);
        configure(0, 0, 10500, 14001, 17501);
        capture = 1; await_stopped(0);
        write_register('h10, 128);
        read_register('h10, value); if (value != 63) $fatal(1, "active config write was accepted");
        read_register('h3C, value); if (value != 2) $fatal(1, "active write rejection counter");
        wait (pending_write);
        @(negedge clk); force_stall = 1; capture = 0;
        repeat (40) begin
            @(negedge clk);
            if (stopped || !dut.writer_nrst) $fatal(1, "STOP completed while AHB stalled");
        end
        force_stall = 0;
        await_stopped(1);
        for (integer repeat_epoch = 0; repeat_epoch < 4; repeat_epoch++) begin
            configure(2, 0, 10501, 14001, 17501);
            run_complete(2);
        end
        $display("TB_HEADLESS_TEST PASS: AHB32 payload/lane masks, frame snapshots, wrap, active config rejection, stalled STOP, repeated seed reset (%0d epochs)", restarts);
        $finish;
    end
    initial begin
        #200000000;
        $fatal(1, "headless simulation global timeout");
    end
endmodule
