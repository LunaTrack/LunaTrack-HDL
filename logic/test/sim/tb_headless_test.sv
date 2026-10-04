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
    integer observed_irq [0:2];
    logic drop_first_irq = 0;
    integer frame_words [0:2];
    logic [2:0] previous_chunks = 0, previous_frames = 0;
    logic [15:0] memory [0:31499];
    integer restarts = 0;
    logic producer_nrst_before_edge;

    HEADLESS_MAIN dut(
        .sys_clock(clk), .resetn(resetn), .cam_stabilized(capture),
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

    // Record the shared lifecycle reset state for the registered-bundle check.
    always @(negedge clk)
        producer_nrst_before_edge = dut.producer_nrst;


    // Retain the raw_word-to-word_out register boundary check as a structural
    // assertion. The focused producer bench owns request-to-output timing.
    always @(posedge clk) begin : producer_boundary_check
        packed16_t current_raw_word;
        current_raw_word = dut.producer.raw_word;
        #0.2;
        if (!dut.producer_nrst) begin
            if (dut.producer.word_out[3])
                $fatal(1, "queued producer word survived capture reset");
        end else begin
            if (producer_nrst_before_edge &&
                dut.producer.word_out !== current_raw_word)
                $fatal(1, "producer boundary mismatch raw=%h output=%h", current_raw_word,
                   dut.producer.word_out);
        end
    end

    task automatic check_public_quiet(input integer quiet_cycles, input string label);
        integer completed_snapshot [0:2];
        integer written_snapshot [0:2];
        begin
            for (integer stream = 0; stream < 3; stream++) begin
                completed_snapshot[stream] = completed[stream];
                written_snapshot[stream] = written[stream];
            end
            repeat (quiet_cycles) begin
                @(negedge clk);
                if (dut.producer.word_out[3])
                    $fatal(1, "%0s produced an extra public word", label);
                for (integer stream = 0; stream < 3; stream++) begin
                    if (completed[stream] !== completed_snapshot[stream])
                        $fatal(1, "%0s produced an extra public chunk stream=%0d",
                               label, stream);
                    if (written[stream] !== written_snapshot[stream])
                        $fatal(1, "%0s wrote extra public payload stream=%0d",
                               label, stream);
                end
            end
        end
    endtask

    always @(posedge clk) begin
        #0.2;
        if (!dut.writer_nrst) begin
            if (pending_write) $fatal(1, "writer reset interrupted an AHB transaction");
            previous_chunks = 0;
            previous_frames = 0;
            for (integer stream = 0; stream < 3; stream++) begin
                written[stream] = 0;
                completed[stream] = 0;
                observed_irq[stream] = 0;
            end
        end else begin
            for (integer stream = 0; stream < 3; stream++) begin
                if (chunks[stream] != previous_chunks[stream]) begin
                    completed[stream] = completed[stream] + 1;
                    if (!(drop_first_irq && stream == 0 && completed[stream] == 1))
                        observed_irq[stream] = observed_irq[stream] + 1;
                    if (written[stream] != completed[stream] * 700)
                        $fatal(1, "chunk published before last SRAM write");
                    if (frames[stream] !== ((completed[stream] * 700 / frame_words[stream]) % 2))
                        $fatal(1, "frame snapshot mismatch stream=%0d chunk=%0d frames=%0d expected=%0d frame_words=%0d", stream, completed[stream], frames[stream], ((completed[stream] * 700 / frame_words[stream]) % 2), frame_words[stream]);
                end else if (frames[stream] != previous_frames[stream]) begin
                    $fatal(1, "frame snapshot changed without chunk completion");
                end
            end
            previous_chunks = chunks;
            previous_frames = frames;
        end
    end


    task automatic write_register(input integer offset, input logic [31:0] value);
        integer stalls;
        begin
            while (!mem_ready) @(negedge clk);
            @(negedge clk); mem_trans = 2'b10; mem_write = 1;
            mem_address = 32'h60000000 + offset;
            @(posedge clk); #0.2;
            @(negedge clk); mem_trans = 0; mem_write = 0; mem_data = value;
            stalls = 0;
            while (!mem_ready && stalls < 10) begin
                @(negedge clk); stalls = stalls + 1;
            end
            if (!mem_ready || stalls != 2) $fatal(1, "write wait states=%0d", stalls);
            @(posedge clk); #0.2; // Complete response with config already applied/cached.
            @(negedge clk); mem_data = 0;
        end
    endtask

    task automatic read_register(input integer offset, output logic [31:0] value);
        integer stalls;
        begin
            while (!mem_ready) @(negedge clk);
            @(negedge clk); mem_trans = 2'b10; mem_write = 0;
            mem_address = 32'h60000000 + offset;
            @(posedge clk); #0.2;
            @(negedge clk); mem_trans = 0;
            stalls = 0;
            while (!mem_ready && stalls < 10) begin
                @(negedge clk); stalls = stalls + 1;
            end
            if (!mem_ready || stalls != 2) $fatal(1, "counter read wait states=%0d", stalls);
            value = mem_read;
            @(posedge clk); #0.2;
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

    task automatic check_counts(input integer count0, input integer count1, input integer count2);
        integer expected_count [0:2];
        begin
            expected_count[0] = count0; expected_count[1] = count1; expected_count[2] = count2;
            for (integer stream = 0; stream < 3; stream++) begin
                read_register('h24 + stream * 4, value);
                if (value !== expected_count[stream])
                    $fatal(1, "independent chunk count stream=%0d got=%0d expected=%0d",
                           stream, value, expected_count[stream]);
            end
        end
    endtask

    task automatic configure(input integer limit, input integer skew,
                             input integer frame0, input integer frame1, input integer frame2);
        begin
            await_stopped(1);
            frame_words[0] = frame0; frame_words[1] = frame1; frame_words[2] = frame2;
            write_register('h00, 63);
            write_register('h04, (19 << 8) | 7);
            write_register('h08, (limit << 8) | skew);
            write_register('h0C, (frame0 - 1) & 16'hffff);
            write_register('h10, (frame1 - 1) & 16'hffff);
            write_register('h14, (frame2 - 1) & 16'hffff);
            write_register('h18, 22'h3fffff);
            write_register('h1C, 22'h3fffff);
            write_register('h20, 0);
            check_counts(0, 0, 0);
        end
    endtask

    task automatic run_complete(input integer limit);
        integer cycles;
        begin
            @(negedge clk); capture = 1;
            await_stopped(0);
            cycles = 0;
            while ((completed[0] < limit || completed[1] < limit || completed[2] < limit) &&
                   cycles < 4000000) begin
                @(negedge clk); cycles = cycles + 1;
            end
            if (completed[0] != limit || completed[1] != limit || completed[2] != limit)
                $fatal(1, "finite producer completion mismatch");
            check_public_quiet(128, "finite producer completion");
            check_counts(limit, limit, limit);
            if (drop_first_irq) begin
                read_register('h24, value);
                if (value == observed_irq[0] || value != observed_irq[0] + 1)
                    $fatal(1, "independent count did not detect deliberately lost GPIO observation");
                if (observed_irq[1] != limit || observed_irq[2] != limit)
                    $fatal(1, "lost IRQ injection affected other streams");
            end
            @(negedge clk); capture = 0;
            await_stopped(1);
            check_counts(limit, limit, limit);
            repeat (16) @(negedge clk);
            check_counts(limit, limit, limit); // Writer reset must not erase or increment counters.
            restarts = restarts + 1;
        end
    endtask

    task automatic check_bus_pipeline;
        begin
            // A following write address is held while a counter read stalls.
            // Its data phase must apply only after that address is accepted.
            @(negedge clk); mem_trans = 2'b10; mem_write = 0; mem_address = 32'h60000024;
            @(posedge clk); @(negedge clk);
            mem_trans = 2'b10; mem_write = 1; mem_address = 32'h60000000;
            mem_data = 32'd1234;
            @(posedge clk); @(negedge clk);
            if (mem_ready) $fatal(1, "read omitted snapshot wait state");
            @(posedge clk); @(negedge clk);
            if (!mem_ready || mem_read !== 0) $fatal(1, "stalled read used following write address/data");
            @(posedge clk); @(negedge clk); // Held write address accepted.
            mem_trans = 0; mem_write = 0; mem_data = 82;
            while (!mem_ready) @(negedge clk);
            if (dut.cadence_reload_short !== 82)
                $fatal(1, "configuration not applied before write response");
            @(posedge clk); @(negedge clk); mem_data = 0;
            write_register('h00, 84);
            write_register('h04, (19 << 8) | 7);
            write_register('h08, (255 << 8) | 1);
            write_register('h0C, 16'hffff);
            write_register('h10, 0);
            write_register('h14, 15832);
            write_register('h18, 22'h3fffff);
            write_register('h1C, 0);
            // Configuration readback is deliberately absent: this local
            // structural check supplements subsequent public payload tests.
            if (dut.cadence_reload_short !== 84 || dut.rate_remainder !== 7 ||
                dut.rate_denominator !== 19 || !dut.stream_skew || dut.max_chunks !== 255 ||
                dut.frame_last0 !== 16'hffff || dut.frame_last1 !== 0 ||
                dut.frame_last2 !== 15832 || dut.burst_window_last !== 22'h3fffff ||
                dut.burst_active_last !== 0)
                $fatal(1, "localized control bank capture failed");
            @(negedge clk); mem_trans = 0; mem_write = 1; mem_address = 0; mem_data = 1234;
            @(negedge clk); mem_trans = 1;
            @(negedge clk); mem_trans = 0; mem_write = 0; mem_data = 0;
            repeat (2) @(negedge clk);
            if (!mem_ready || dut.cadence_reload_short !== 84)
                $fatal(1, "IDLE/BUSY changed configuration");
        end
    endtask

    task automatic start_with_config_write(input integer offset, input logic [31:0] encoded);
        integer cycles;
        begin
            await_stopped(1);
            @(negedge clk); mem_trans = 2'b10; mem_write = 1;
            mem_address = 32'h60000000 + offset;
            @(posedge clk); @(negedge clk);
            mem_trans = 0; mem_write = 0; mem_data = encoded;
            while (!mem_ready) begin
                if (dut.producer_nrst) $fatal(1, "producer admitted before final config response");
                @(negedge clk);
            end
            // C publishes response only after producer cache refresh.
            if (offset == 'h18 &&
                dut.producer.burst_window_enabled !== (encoded[21:0] != 22'h3fffff))
                $fatal(1, "burst cache stale at config response publication");
            if (offset == 'h08 &&
                (dut.producer.unlimited_chunks !== (encoded[15:8] == 0) ||
                 dut.producer.finite_last_chunk !== (encoded[15:8] - 8'd1)))
                $fatal(1, "finite cache stale at config response publication");
            @(posedge clk); #0.2; // D completes the final configuration write.
            capture = 1; // Earliest supported START follows completed response.
            @(negedge clk); mem_data = 0;
            cycles = 0;
            while (!dut.producer_nrst && cycles < 16) begin
                @(negedge clk); cycles = cycles + 1;
            end
            if (!dut.producer_nrst) $fatal(1, "producer lifecycle reset never released");
            await_stopped(0);
        end
    endtask

    task automatic check_start_admission_fence;
        integer valid_words, cycles;
        begin
            configure(0, 0, 15833, 15833, 15833);
            write_register('h04, 256); // Exact 64-cycle cadence.
            write_register('h1C, 1999);
            start_with_config_write('h18, 3999);
            valid_words = 0;
            repeat (4000) begin
                @(posedge clk); #0.1;
                if (dut.producer.word_out[3]) valid_words = valid_words + 1;
            end
            if (valid_words != 32)
                $fatal(1, "immediate START burst cache stale: words=%0d expected=32", valid_words);
            @(negedge clk); capture = 0; await_stopped(1);

            configure(0, 0, 15833, 15833, 15833);
            start_with_config_write('h08, 256); // Unlimited -> one chunk on final response.
            cycles = 0;
            while ((completed[0] < 1 || completed[1] < 1 || completed[2] < 1) && cycles < 250000) begin
                @(negedge clk); cycles = cycles + 1;
            end
            if (completed[0] != 1 || completed[1] != 1 || completed[2] != 1)
                $fatal(1, "immediate START finite cache mismatch");
            check_public_quiet(128, "immediate START finite cache");
            check_counts(1, 1, 1);
            @(negedge clk); capture = 0; await_stopped(1);
            check_counts(1, 1, 1);

            // A completed configuration followed by an immediate short
            // START/STOP still uses the shared GPIO synchronizer/reset.
            configure(2, 0, 15833, 15833, 15833);
            @(negedge clk); capture = 1;
            @(negedge clk); capture = 0;
            repeat (16) @(negedge clk);
            await_stopped(1);
            if (dut.producer_nrst)
                $fatal(1, "STOP did not clear producer lifecycle reset");
            check_counts(0, 0, 0);
        end
    endtask


    // Dedicated counter/bus fixture isolates true event accounting from the
    // integrated producer. Deposits only seed the rollover boundary; every
    // transition and read thereafter uses the public bank interface.
    logic bank_resetn = 0, bank_writer_active = 0;
    logic [2:0] bank_chunks = 0;
    logic [1:0] bank_trans = 0;
    logic bank_write = 0, bank_allow_ready = 1;
    logic [31:0] bank_address = 0, bank_data = 0;
    wire bank_ready;
    wire [31:0] bank_read;
    logic bank_test_done = 0;
    MEM_AHB_DIAGNOSTIC_SLAVE counter_fixture(
        .SYSCLK(clk), .nRST(bank_resetn), .HTRANS(bank_trans),
        .HREADY(bank_ready && bank_allow_ready), .HWRITE(bank_write),
        .HADDR(bank_address), .HWDATA(bank_data), .writer_resetn(bank_writer_active),
        .chunk_events(bank_chunks), .HREADYOUT(bank_ready), .HRESP(), .HRDATA(bank_read),
        .cadence_reload_short(), .rate_remainder(),
        .rate_denominator(), .stream_skew(), .frame_last0(), .frame_last1(),
        .frame_last2(), .burst_window_last(), .burst_active_last(), .max_chunks()
    );

    task automatic bank_check_count(input integer stream, input integer expected_count);
        begin
            @(negedge clk); bank_trans = 2; bank_address = 'h24 + stream * 4;
            @(posedge clk); @(negedge clk); bank_trans = 0;
            while (!bank_ready) @(negedge clk);
            if (bank_read !== expected_count)
                $fatal(1, "counter fixture stream=%0d got=%0d expected=%0d", stream, bank_read, expected_count);
            @(posedge clk); @(negedge clk);
        end
    endtask

    task automatic bank_check_carry_invariants;
        begin
            for (integer stream = 0; stream < 3; stream++) begin
                if (counter_fixture.carry_at_wrap[stream] !==
                    (counter_fixture.completed_low[stream] == 10'd1023))
                    $fatal(1, "counter fixture carry invariant stream=%0d", stream);
            end
        end
    endtask

    always begin
        @(posedge clk);
        #1;
        if (bank_resetn) begin
            for (integer stream = 0; stream < 3; stream++) begin
                if (counter_fixture.carry_at_wrap[stream] !==
                    (counter_fixture.completed_low[stream] == 10'd1023))
                    $fatal(1, "continuous counter carry invariant stream=%0d", stream);
            end
        end
    end

    initial begin : counter_bus_fixture
        repeat (4) @(negedge clk);
        bank_resetn = 1; bank_writer_active = 1;
        repeat (3) @(negedge clk);
        bank_chunks = 3'b001;
        repeat (2) @(negedge clk);
        bank_check_count(0, 1); bank_check_count(1, 0); bank_check_count(2, 0);
        // Snapshot occurs at the edge where the next chunk increments the
        // live counter. Published HRDATA must retain the pre-increment value.
        bank_trans = 2; bank_address = 'h24;
        @(posedge clk); @(negedge clk); bank_trans = 0; bank_chunks[0] = 0;
        @(posedge clk); @(negedge clk);
        if (bank_ready || counter_fixture.read_snapshot !== 1 ||
            counter_fixture.completed_chunks[0] !== 2)
            $fatal(1, "counter read snapshot was not coherent at concurrent increment");
        bank_allow_ready = 0;
        @(posedge clk); @(negedge clk);
        if (!bank_ready || bank_read !== 1) $fatal(1, "counter read publish changed snapshot");
        bank_chunks = 3'b111;
        repeat (5) begin
            @(negedge clk);
            if (bank_read !== 1) $fatal(1, "uncompleted counter response did not hold HRDATA");
        end
        bank_allow_ready = 1;
        @(posedge clk); @(negedge clk);
        bank_check_count(0, 3); bank_check_count(1, 1); bank_check_count(2, 1);
        // Falling reset toggles all three public event lines to zero. The
        // counters retain evidence, suppress fake completions, then resume.
        bank_writer_active = 0; bank_chunks = 0;
        repeat (3) @(negedge clk);
        bank_check_count(0, 3); bank_check_count(1, 1); bank_check_count(2, 1);
        bank_writer_active = 1;
        repeat (3) @(negedge clk);
        bank_chunks = 3'b010;
        repeat (2) @(negedge clk);
        bank_check_count(0, 3); bank_check_count(1, 2); bank_check_count(2, 1);

        // Consecutive events cross the low-half wrap without a delayed carry.
        counter_fixture.completed_low[0] = 10'd1021;
        counter_fixture.completed_high[0] = 10'd5;
        counter_fixture.carry_at_wrap[0] = 1'b0;
        bank_check_carry_invariants();
        @(negedge clk); bank_chunks[0] = ~bank_chunks[0];
        @(posedge clk); #1;
        if (counter_fixture.completed_low[0] !== 10'd1022 ||
            counter_fixture.completed_high[0] !== 10'd5)
            $fatal(1, "counter fixture 1021 to 1022 step");
        bank_check_carry_invariants();
        @(negedge clk); bank_chunks[0] = ~bank_chunks[0];
        @(posedge clk); #1;
        if (counter_fixture.completed_low[0] !== 10'd1023 ||
            counter_fixture.completed_high[0] !== 10'd5 ||
            counter_fixture.carry_at_wrap[0] !== 1'b1)
            $fatal(1, "counter fixture 1022 to 1023 did not arm carry");
        bank_check_carry_invariants();
        @(negedge clk); bank_writer_active = 0; bank_chunks[0] = 1;
        repeat (3) @(negedge clk);
        if (counter_fixture.completed_low[0] !== 10'd1023 ||
            counter_fixture.completed_high[0] !== 10'd5 ||
            counter_fixture.carry_at_wrap[0] !== 1'b1)
            $fatal(1, "counter fixture reset did not retain an armed carry");
        bank_check_carry_invariants();
        bank_writer_active = 1;
        repeat (2) @(negedge clk);
        @(negedge clk); bank_chunks[0] = ~bank_chunks[0];
        @(posedge clk); #1;
        if (counter_fixture.completed_low[0] !== 10'd0 ||
            counter_fixture.completed_high[0] !== 10'd6 ||
            counter_fixture.carry_at_wrap[0] !== 1'b0)
            $fatal(1, "counter fixture consecutive 1023 to 0 carry");
        bank_check_carry_invariants();
        bank_check_count(0, 6144);

        // The public read snapshot stays wholly old when its edge coincides
        // with a low/high rollover; the live aggregate becomes wholly new.
        counter_fixture.completed_low[1] = 10'd1023;
        counter_fixture.completed_high[1] = 10'd7;
        counter_fixture.carry_at_wrap[1] = 1'b1;
        bank_check_carry_invariants();
        @(negedge clk); bank_trans = 2; bank_address = 'h28;
        @(posedge clk); @(negedge clk);
        bank_trans = 0; bank_chunks[1] = ~bank_chunks[1];
        @(posedge clk); #1;
        if (counter_fixture.read_snapshot !== 20'd8191 ||
            counter_fixture.completed_chunks[1] !== 20'd8192)
            $fatal(1, "counter read snapshot tore during rollover");
        @(negedge clk); while (!bank_ready) @(negedge clk);
        if (bank_read !== 20'd8191)
            $fatal(1, "counter rollover read did not publish old coherent value");
        @(posedge clk); @(negedge clk);
        bank_check_count(1, 8192);

        // Explicit full-width wrap remains modulo 2^20 through the public port.
        counter_fixture.completed_low[2] = 10'h3ff;
        counter_fixture.completed_high[2] = 10'h3ff;
        counter_fixture.carry_at_wrap[2] = 1'b1;
        bank_check_carry_invariants();
        bank_chunks[2] = 1;
        repeat (2) @(negedge clk);
        bank_check_count(2, 0);

        // Clear wins over an event at the armed low-half boundary and clears
        // both halves plus the carry state.
        bank_writer_active = 0; bank_chunks = 0;
        repeat (3) @(negedge clk);
        bank_writer_active = 1;
        counter_fixture.completed_low[2] = 10'd1023;
        counter_fixture.completed_high[2] = 10'd9;
        counter_fixture.carry_at_wrap[2] = 1'b1;
        bank_check_carry_invariants();
        bank_trans = 2; bank_write = 1; bank_address = 'h20;
        @(posedge clk); @(negedge clk);
        bank_trans = 0; bank_write = 0; bank_data = 32'hdeadbeef;
        bank_chunks[2] = 1;
        @(posedge clk); #1;
        if (counter_fixture.completed_low[2] !== 10'd0 ||
            counter_fixture.completed_high[2] !== 10'd0 ||
            counter_fixture.carry_at_wrap[2] !== 1'b0)
            $fatal(1, "counter clear boundary did not clear both halves and carry");
        bank_check_carry_invariants();
        @(negedge clk); bank_data = 0;
        while (!bank_ready) @(negedge clk);
        bank_check_count(0, 0); bank_check_count(1, 0); bank_check_count(2, 0);
        bank_test_done = 1;
        $display("COUNTER FIXTURE PASS: split carry boundary, consecutive rollover, coherent read, reset suppression, modulo-20-bit wrap, clear priority");
    end

    initial begin
        frame_words[0] = 15833; frame_words[1] = 15833; frame_words[2] = 15833;
        repeat (8) @(negedge clk);
        resetn = 1;
        await_stopped(1);
        check_counts(0, 0, 0);
        check_bus_pipeline();
        check_start_admission_fence();
        drop_first_irq = 1;
        configure(1, 0, 701, 1400, 1399); run_complete(1);
        drop_first_irq = 0;
        configure(4, 0, 701, 1400, 1399); run_complete(4);
        configure(17, 1, 10501, 14000, 17500); run_complete(17);
        configure(0, 0, 10500, 14001, 17501);
        capture = 1; await_stopped(0);
        wait (pending_write);
        @(negedge clk); force_stall = 1; capture = 0;
        repeat (40) begin
            @(negedge clk);
            if (stopped || !dut.writer_nrst) $fatal(1, "STOP completed while AHB stalled");
        end
        force_stall = 0; await_stopped(1);
        // Drain can stop partway through a chunk; counters still match full writes.
        for (integer stream = 0; stream < 3; stream++) begin
            read_register('h24 + stream * 4, value);
            if (value !== 0) $fatal(1, "partial stalled STOP invented a complete chunk");
        end
        for (integer repeat_epoch = 0; repeat_epoch < 4; repeat_epoch++) begin
            configure(2, 0, 10501, 14001, 17501); run_complete(2);
        end
        if (!bank_test_done) $fatal(1, "counter/bus fixture did not complete");
        $display("TB_HEADLESS_TEST PASS: AHB32 payload/lane masks, frame snapshots, buffer wrap, localized config, immediate START admission, stalled STOP, frozen independent counters, lost IRQ detection (%0d epochs)", restarts);
        $finish;
    end
    initial begin
        #200000000;
        $fatal(1, "headless simulation global timeout");
    end
    initial begin : timebase_guard
        realtime first_edge, after_fractional_delay, second_edge;
        @(posedge clk); first_edge = $realtime;
        #0.2; after_fractional_delay = $realtime;
        if (after_fractional_delay - first_edge < 0.199 || after_fractional_delay - first_edge > 0.201)
            $fatal(1, "headless simulation fractional precision lost");
        @(posedge clk); second_edge = $realtime;
        if (second_edge - first_edge < 6.249 || second_edge - first_edge > 6.251)
            $fatal(1, "headless 160 MHz period incorrect");
    end
endmodule
