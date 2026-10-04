`timescale 1ns/1ps
module TB_RAM_TEST_PRODUCER;
    logic SYSCLK = 1'b0;
    always #5 SYSCLK = ~SYSCLK;

    logic nRST = 1'b0;
    logic [15:0] cadence_reload_short = 16'd7;
    logic [7:0] rate_remainder = 8'd0;
    logic [7:0] rate_denominator = 8'd1;
    logic stream_skew = 1'b0;
    logic [15:0] frame_last0 = 16'd699;
    logic [15:0] frame_last1 = 16'd699;
    logic [15:0] frame_last2 = 16'd699;
    logic [21:0] burst_window_last = 22'h3fffff;
    logic [21:0] burst_active_last = 22'h3fffff;
    logic [7:0] max_chunks = 8'd0;

    packed16_t word_out;
    logic [31:0] produced_words;
    logic [15:0] frame_count0;
    logic [15:0] frame_count1;
    logic [15:0] frame_count2;

    RAM_TEST_PRODUCER dut (
        .SYSCLK(SYSCLK),
        .nRST(nRST),
        .cadence_reload_short(cadence_reload_short),
        .rate_remainder(rate_remainder),
        .rate_denominator(rate_denominator),
        .stream_skew(stream_skew),
        .frame_last0(frame_last0),
        .frame_last1(frame_last1),
        .frame_last2(frame_last2),
        .burst_window_last(burst_window_last),
        .burst_active_last(burst_active_last),
        .max_chunks(max_chunks),
        .word_out(word_out),
        .produced_words(produced_words),
        .frame_count0(frame_count0),
        .frame_count1(frame_count1),
        .frame_count2(frame_count2)
    );

    logic [4:0] expected_due_valid;
    packed16_t expected_due_packet [0:4];
    integer sim_cycle;
    integer ref_cadence;
    integer ref_rate_phase;
    integer ref_burst_cycle;
    integer ref_burst_window_enabled;
    integer ref_burst_active_nonzero;
    integer ref_burst_active;
    integer ref_unlimited;
    integer ref_finite_last;
    integer ref_slot;
    integer ref_position [0:2];
    integer ref_chunk_index [0:2];
    integer ref_frame_position [0:2];
    integer ref_slot_valid [0:2];
    integer ref_slot_done [0:2];
    logic [15:0] ref_frame_count [0:2];
    logic [29:0] ref_produced_count;
    packed16_t expected_now;
    packed16_t expected_due_now;
    integer expected_slot;
    integer expected_stream;
    integer expected_enabled;
    integer expected_frame_end;
    integer expected_chunk_end;
    integer expected_final_chunk;
    integer expected_index;
    integer expected_position;
    integer expected_frame_position;
    integer expected_record_valid;
    logic [33:0] expected_record;
    logic [33:0] expected_next_record;
    logic [15:0] expected_terminal;
    logic [15:0] expected_seed;
    integer expected_phase_sum;
    integer expected_extra_cycle;
    integer expected_phase_next;
    integer expected_tick;
    integer old_ref_burst_cycle;
    integer old_ref_burst_active;

    integer align_active;
    integer align_request_cycle;
    integer align_stream;
    integer align_record_valid;
    integer align_emit;
    integer align_frame_end;
    integer align_chunk_end;
    integer align_final_chunk;
    logic [33:0] align_old_record;
    logic [33:0] align_new_record;
    logic [15:0] align_terminal;

    packed16_t previous_public_sample;
    integer loop_index;
    integer slot_index;
    integer raw_frame_value;

    function automatic logic [15:0] payload_word(
        input integer stream,
        input integer position,
        input integer chunk_index
    );
        logic [15:0] seed_value;
        logic [4:0] pattern_value;
        begin
            pattern_value = chunk_index[4:0];
            case (stream)
                0: seed_value = 16'h1D0F;
                1: seed_value = 16'h2A5B;
                default: seed_value = 16'h5A31;
            endcase
            case (position)
                0: payload_word = 16'hD000 | stream[1:0];
                1: payload_word = 16'hC000 | pattern_value;
                2: payload_word = 16'hA000 | (stream << 5) | pattern_value;
                default: payload_word = seed_value ^ (pattern_value << 8) ^ position[15:0];
            endcase
        end
    endfunction

    function automatic logic [15:0] terminal_for(input integer stream);
        case (stream)
            0: terminal_for = frame_last0;
            1: terminal_for = frame_last1;
            default: terminal_for = frame_last2;
        endcase
    endfunction

    function automatic logic output_differs(
        input packed16_t observed,
        input packed16_t expected
    );
        output_differs = observed !== expected;
    endfunction

    task automatic fail(input string message);
        begin
            $fatal(1, "%s", message);
        end
    endtask

    task automatic reset_reference;
        begin
            expected_due_valid = 0;
            for (integer slot = 0; slot < 5; slot = slot + 1)
                expected_due_packet[slot] = '0;
            ref_cadence = 0;
            ref_cadence = 0;
            ref_rate_phase = 0;
            ref_burst_cycle = 0;
            ref_burst_window_enabled = burst_window_last != 22'h3fffff;
            ref_burst_active_nonzero = burst_active_last != 22'h3fffff;
            ref_burst_active = !ref_burst_window_enabled || ref_burst_active_nonzero;
            ref_unlimited = max_chunks == 0;
            ref_finite_last = max_chunks - 1;
            ref_slot = 0;
            ref_produced_count = 0;
            align_active = 0;
            for (integer stream = 0; stream < 3; stream = stream + 1) begin
                ref_position[stream] = 0;
                ref_chunk_index[stream] = 0;
                ref_frame_position[stream] = 0;
                ref_slot_valid[stream] = 0;
                ref_slot_done[stream] = 0;
                ref_frame_count[stream] = 0;
            end
        end
    endtask

    task automatic poison_ram_records;
        logic [35:0] poison_value;
        begin
            if (dut.token_stage !== 3'd0 || dut.ram_read !== 1'b0 ||
                dut.ram_write !== 1'b0 || word_out.valid !== 1'b0)
                fail("RAM poison fixture was not applied at an idle ownership boundary");
            for (integer stream = 0; stream < 3; stream = stream + 1) begin
                poison_value = {2'b00, 16'h5100, 8'h90, 10'd300} + stream;
                dut.state_ram.wide_sdp.mem[2 * stream] = poison_value[17:0];
                dut.state_ram.wide_sdp.mem[2 * stream + 1] = poison_value[35:18];
            end
            if (dut.slot_valid !== 3'b000 || dut.slot_done !== 3'b000)
                fail("poisoned records unexpectedly acquired current-epoch validity");
        end
    endtask

    task automatic begin_epoch(
        input logic [15:0] reload_value,
        input logic [7:0] remainder_value,
        input logic [7:0] denominator_value,
        input logic skew_value,
        input logic [7:0] chunks_value,
        input logic [15:0] frame0_value,
        input logic [15:0] frame1_value,
        input logic [15:0] frame2_value,
        input logic [21:0] window_value,
        input logic [21:0] active_value
    );
        begin
            @(negedge SYSCLK);
            nRST = 1'b0;
            cadence_reload_short = reload_value;
            rate_remainder = remainder_value;
            rate_denominator = denominator_value;
            stream_skew = skew_value;
            max_chunks = chunks_value;
            frame_last0 = frame0_value;
            frame_last1 = frame1_value;
            frame_last2 = frame2_value;
            burst_window_last = window_value;
            burst_active_last = active_value;
            repeat (3) @(posedge SYSCLK);
            @(negedge SYSCLK);
            poison_ram_records();
            nRST = 1'b1;
        end
    endtask

    task automatic seed_slot(
        input integer stream,
        input logic [15:0] frame_position,
        input logic [7:0] chunk_index,
        input logic [9:0] chunk_position
    );
        logic [35:0] fixture;
        begin
            if (dut.token_stage !== 3'd0 || dut.ram_read !== 1'b0 ||
                dut.ram_write !== 1'b0 || word_out.valid !== 1'b0)
                fail("record fixture was not applied at a safe idle boundary");
            fixture = {2'b00, frame_position, chunk_index, chunk_position};
            dut.state_ram.wide_sdp.mem[2 * stream] = fixture[17:0];
            dut.state_ram.wide_sdp.mem[2 * stream + 1] = fixture[35:18];
            dut.slot_valid[stream] = 1'b1;
            dut.slot_done[stream] = 1'b0;
            ref_frame_position[stream] = frame_position;
            ref_chunk_index[stream] = chunk_index;
            ref_position[stream] = chunk_position;
            ref_slot_valid[stream] = 1;
            ref_slot_done[stream] = 0;
        end
    endtask

    task automatic seed_public_counters(
        input logic [29:0] produced_value,
        input logic [15:0] frame0_value,
        input logic [15:0] frame1_value,
        input logic [15:0] frame2_value
    );
        begin
            if (dut.token_stage !== 3'd0 || dut.ram_read !== 1'b0 ||
                dut.ram_write !== 1'b0 || word_out.valid !== 1'b0 ||
                expected_due_valid !== 5'b00000)
                fail("counter-wrap fixture was not applied at an idle drained boundary");
            dut.produced_words_count = produced_value;
            dut.frame_count[0] = frame0_value;
            dut.frame_count[1] = frame1_value;
            dut.frame_count[2] = frame2_value;
            ref_produced_count = produced_value;
            ref_frame_count[0] = frame0_value;
            ref_frame_count[1] = frame1_value;
            ref_frame_count[2] = frame2_value;
        end
    endtask

    task automatic seed_burst_cycle(
        input logic [21:0] cycle_value,
        input logic active_value
    );
        begin
            if (dut.token_stage !== 3'd0 || dut.ram_read !== 1'b0 ||
                dut.ram_write !== 1'b0 || word_out.valid !== 1'b0 ||
                expected_due_valid !== 5'b00000)
                fail("burst-wrap fixture was not applied at an idle drained boundary");
            dut.burst_cycle = cycle_value;
            dut.burst_active = active_value;
            ref_burst_cycle = cycle_value;
            ref_burst_active = active_value;
        end
    endtask

    task automatic run_cycles(input integer cycle_count);
        begin
            for (integer cycle = 0; cycle < cycle_count; cycle = cycle + 1) begin
                @(posedge SYSCLK);
                #2;
            end
        end
    endtask

    task automatic run_finite_epoch(
        input logic [7:0] chunk_limit,
        input logic skew_value
    );
        logic [31:0] expected_total;
        begin
            begin_epoch(16'd7, 8'd0, 8'd1, skew_value, chunk_limit,
                        16'hffff, 16'hffff, 16'hffff,
                        22'h3fffff, 22'h3fffff);
            run_cycles(48000);
            expected_total = 32'd2100 * chunk_limit;
            if (produced_words !== expected_total || dut.slot_done !== 3'b111 ||
                ref_slot_done[0] != 1 || ref_slot_done[1] != 1 ||
                ref_slot_done[2] != 1)
                fail("finite 1/2-chunk epoch did not exhaust all streams exactly");
            run_cycles(32);
            if (produced_words !== expected_total || word_out.valid !== 1'b0 ||
                expected_due_valid !== 5'b00000 || dut.token_stage !== 3'd0)
                fail("finite exhausted streams emitted output after their final chunk");
        end
    endtask

    task automatic seed_first_slot(input integer slot_value);
        begin
            if (dut.token_stage !== 3'd0 || dut.ram_read !== 1'b0 ||
                dut.ram_write !== 1'b0 || word_out.valid !== 1'b0)
                fail("schedule fixture was not applied at a safe idle boundary");
            case (slot_value)
                0: dut.schedule = 4'b0001;
                1: dut.schedule = 4'b0010;
                default: dut.schedule = 4'b0100;
            endcase
            ref_slot = slot_value;
        end
    endtask

    task automatic cancel_at_pipeline_phase(input integer phase);
        begin
            begin_epoch(16'd7, 8'd0, 8'd1, 1'b0, 8'd0,
                        16'd699, 16'd699, 16'd699,
                        22'h3fffff, 22'h3fffff);
            for (integer edge_index = 0; edge_index <= phase; edge_index = edge_index + 1) begin
                @(posedge SYSCLK);
                #0.2;
            end
            if (phase == 4 && word_out.valid !== 1'b1)
                fail("E4 cancellation fixture did not reach the output-before-write stage");
            if (phase == 5 && dut.slot_valid[0] !== 1'b1)
                fail("E5 cancellation fixture did not complete RAM writeback");
            @(negedge SYSCLK);
            nRST = 1'b0;
            #0.2;
            if (dut.ram_write !== 1'b0 || word_out !== '0 ||
                dut.slot_valid !== 3'b000 || dut.slot_done !== 3'b000)
                fail("asynchronous STOP did not gate writeback and invalidate ownership");
            if (produced_words !== 32'd0 || frame_count0 !== 16'd0 ||
                frame_count1 !== 16'd0 || frame_count2 !== 16'd0)
                fail("asynchronous STOP retained public epoch counters");
            repeat (2) @(posedge SYSCLK);
            #1;
            if (dut.ram_write !== 1'b0)
                fail("RAM write enable asserted while producer reset was held");
        end
    endtask

    always @(posedge SYSCLK) begin
        sim_cycle = sim_cycle + 1;
        expected_now = '0;
        expected_due_now = '0;
        expected_slot = sim_cycle % 5;

        if (!nRST) begin
            reset_reference();
        end else begin
            if (expected_due_valid[expected_slot]) begin
                expected_due_now = expected_due_packet[expected_slot];
                expected_due_packet[expected_slot] = '0;
                expected_due_valid[expected_slot] = 1'b0;
                if (expected_due_now.valid) begin
                    ref_produced_count = ref_produced_count + 1'b1;
                    if (expected_due_now.frame_end)
                        ref_frame_count[expected_due_now.sel] =
                            ref_frame_count[expected_due_now.sel] + 1'b1;
                end
            end

            if (dut.raw_word !== expected_due_now)
                fail("pre-output UPDATE word differs from the independent four-edge reference");

            expected_tick = ref_burst_active && ref_cadence == 0;
            if (dut.ram_read !== expected_tick[0])
                fail("RAM read request edge differs from the independent cadence/burst model");

            if (expected_tick) begin
                expected_stream = (ref_slot == 1) ? 1 :
                                  (ref_slot == 2) ? 2 : 0;
                if (dut.ram_address_b !== expected_stream[1:0])
                    fail("one-shot B read used a stream other than the scheduled owner");

                expected_position = ref_position[expected_stream];
                expected_index = ref_chunk_index[expected_stream];
                expected_frame_position = ref_frame_position[expected_stream];
                expected_record_valid = ref_slot_valid[expected_stream];
                expected_enabled = !ref_slot_done[expected_stream];
                expected_record = expected_record_valid ?
                    {expected_frame_position[15:0], expected_index[7:0],
                     expected_position[9:0]} : 34'd0;
                expected_position = expected_record[9:0];
                expected_index = expected_record[17:10];
                expected_frame_position = expected_record[33:18];
                expected_terminal = terminal_for(expected_stream);
                expected_frame_end = expected_frame_position == expected_terminal;
                expected_chunk_end = expected_position == 699;
                expected_final_chunk = !ref_unlimited &&
                                       expected_index == ref_finite_last;

                expected_now = '0;
                if (expected_enabled) begin
                    expected_now.sel = expected_stream[1:0];
                    expected_now.valid = 1'b1;
                    expected_now.frame_end = expected_frame_end[0];
                    expected_now.d = payload_word(
                        expected_stream, expected_position, expected_index
                    );
                end
                expected_due_packet[(sim_cycle + 4) % 5] = expected_now;
                expected_due_valid[(sim_cycle + 4) % 5] = 1'b1;

                align_active = 1;
                align_request_cycle = sim_cycle;
                align_stream = expected_stream;
                align_record_valid = expected_record_valid;
                align_emit = expected_enabled;
                align_old_record = expected_record;
                align_terminal = expected_terminal;
                align_frame_end = expected_frame_end;
                align_chunk_end = expected_chunk_end;
                align_final_chunk = expected_final_chunk;

                if (expected_enabled) begin
                    if (expected_frame_end)
                        ref_frame_position[expected_stream] = 0;
                    else
                        ref_frame_position[expected_stream] =
                            (expected_frame_position + 1) & 16'hffff;
                    if (expected_chunk_end) begin
                        ref_position[expected_stream] = 0;
                        ref_chunk_index[expected_stream] =
                            (expected_index + 1) & 8'hff;
                    end else begin
                        ref_position[expected_stream] = expected_position + 1;
                    end
                    if (expected_chunk_end && expected_final_chunk)
                        ref_slot_done[expected_stream] = 1;
                end

                expected_next_record = expected_enabled ?
                    {ref_frame_position[expected_stream][15:0],
                     ref_chunk_index[expected_stream][7:0],
                     ref_position[expected_stream][9:0]} : expected_record;
                align_new_record = expected_next_record;
                if (!stream_skew && ref_slot == 2)
                    ref_slot = 0;
                else if (stream_skew)
                    ref_slot = (ref_slot + 1) & 3;
                else
                    ref_slot = (ref_slot + 1) % 3;
            end

            old_ref_burst_cycle = ref_burst_cycle;
            old_ref_burst_active = ref_burst_active;
            if (ref_burst_window_enabled) begin
                if (ref_burst_cycle == burst_window_last)
                    ref_burst_cycle = 0;
                else
                    ref_burst_cycle = ref_burst_cycle + 1;
                if (old_ref_burst_cycle == burst_window_last)
                    ref_burst_active = ref_burst_active_nonzero;
                else if (old_ref_burst_active && ref_burst_active_nonzero &&
                         old_ref_burst_cycle == burst_active_last)
                    ref_burst_active = 0;
            end else begin
                ref_burst_active = 1;
            end

            if (ref_cadence != 0) begin
                ref_cadence = ref_cadence - 1;
            end

            if (expected_tick) begin
                expected_phase_sum = ref_rate_phase + rate_remainder;
                expected_extra_cycle = rate_denominator != 0 &&
                                       expected_phase_sum >= rate_denominator;
                expected_phase_next = (expected_phase_sum -
                    (expected_extra_cycle ? rate_denominator : 0)) & 8'hff;
                ref_cadence = cadence_reload_short + expected_extra_cycle;
                ref_rate_phase = expected_phase_next;
            end
        end

        #1;
        if (nRST && align_active) begin
            if (sim_cycle == align_request_cycle + 1 &&
                dut.token_frame_last !== align_terminal)
                fail("E1 did not capture the selected frame terminal");
            if (sim_cycle == align_request_cycle + 2 && align_record_valid &&
                dut.ram_data_b[33:0] !== align_old_record)
                fail("x36 RAM output did not align to the one-shot E0/E1/E2 request");
            if (sim_cycle == align_request_cycle + 3) begin
                if (dut.work_record !== align_old_record ||
                    dut.work_frame_end !== (align_old_record[33:18] == align_terminal) ||
                    dut.work_chunk_end !== (align_old_record[9:0] == 10'd699) ||
                    dut.work_final_chunk !==
                        (!ref_unlimited && align_old_record[17:10] == ref_finite_last)) begin
                    $display("E3 cycle=%0d request_cycle=%0d expected_owner=%0d token_stage=%0d token_owner=%0d token_invalid=%b slot_valid=%b ram_read=%b ram_rec=%h rec=%h exp_rec=%h frame_end=%b exp=%b chunk_end=%b exp=%b final=%b exp=%b terminal=%h captured_terminal=%h unlimited=%0d last=%0d",
                             sim_cycle, align_request_cycle, align_stream,
                             dut.token_stage, dut.token_stream, dut.token_invalid,
                             dut.slot_valid[align_stream], dut.ram_read,
                             dut.ram_data_b[33:0], dut.work_record, align_old_record,
                             dut.work_frame_end,
                             (align_old_record[33:18] == align_terminal),
                             dut.work_chunk_end, (align_old_record[9:0] == 10'd699),
                             dut.work_final_chunk,
                             (!ref_unlimited && align_old_record[17:10] == ref_finite_last),
                             align_terminal, dut.token_frame_last,
                             ref_unlimited, ref_finite_last);
                    fail("E3 did not capture the owned RAM record and local flags");
                end
            end
            if (sim_cycle == align_request_cycle + 5) begin
                if (align_emit &&
                    {dut.state_ram.wide_sdp.mem[2 * align_stream + 1],
                     dut.state_ram.wide_sdp.mem[2 * align_stream]} !==
                        {2'b00, align_new_record})
                    fail("E5 RAM writeback differs from the independent record update");
                if (align_emit && dut.slot_valid[align_stream] !== 1'b1)
                    fail("slot validity was not set on the E5 write edge");
                if (align_emit && align_chunk_end && align_final_chunk &&
                    dut.slot_done[align_stream] !== 1'b1)
                    fail("finite completion was not marked with the E5 write");
                if (align_emit)
                    ref_slot_valid[align_stream] = 1;
                align_active = 0;
            end
        end

        if (output_differs(word_out, expected_due_now)) begin
            $display("cycle=%0d got=%h expected=%h token=%0d req=%b",
                     sim_cycle, word_out, expected_due_now, dut.token_stage, dut.ram_read);
            fail("public producer output differs from the independent four-edge reference");
        end

        if (produced_words !== {2'd0, ref_produced_count} ||
            frame_count0 !== ref_frame_count[0] ||
            frame_count1 !== ref_frame_count[1] ||
            frame_count2 !== ref_frame_count[2])
            fail("public emitted counters differ from the independent output queue");

        previous_public_sample = word_out;
    end

    integer reset_phase;
    initial begin
        sim_cycle = 0;
        previous_public_sample = '0;
        align_active = 0;
        repeat (3) @(posedge SYSCLK);

`ifdef RAM_PRODUCER_NEG_UNSUPPORTED_CADENCE
        if ($test$plusargs("NEG_UNSUPPORTED_CADENCE")) begin
            @(negedge SYSCLK);
            cadence_reload_short = 16'd6;
            nRST = 1'b1;
            repeat (4) @(posedge SYSCLK);
            fail("unsupported cadence negative control did not reject cadence_reload_short 6");
        end
`endif

        // Poison is deliberately present before the first access. Invalid slots
        // must emit from zero records, then become valid only after E5 writeback.
        begin_epoch(16'd7, 8'd0, 8'd1, 1'b0, 8'd0,
                    16'd699, 16'd699, 16'd699,
                    22'h3fffff, 22'h3fffff);
        run_cycles(12000);

        // Independent cadence reference covers 9 clocks and 42/43 fractional
        // spacing, followed by active-window burst boundaries.
        begin_epoch(16'd8, 8'd1, 8'd2, 1'b1, 8'd0,
                    16'd699, 16'd699, 16'd699,
                    22'h3fffff, 22'h3fffff);
        run_cycles(18000);
        begin_epoch(16'd41, 8'd2, 8'd3, 1'b0, 8'd0,
                    16'd699, 16'd699, 16'd699,
                    22'h3fffff, 22'h3fffff);
        run_cycles(30000);
        begin_epoch(16'd7, 8'd2, 8'd3, 1'b1, 8'd0,
                    16'd33, 16'd67, 16'd101,
                    22'd16, 22'd4);
        run_cycles(6000);

        // Frame terminal zero and the 16-bit maximum are valid terminal values.
        begin_epoch(16'd7, 8'd0, 8'd1, 1'b0, 8'd0,
                    16'd0, 16'd0, 16'd0,
                    22'h3fffff, 22'h3fffff);
        run_cycles(100);
        begin_epoch(16'd7, 8'd0, 8'd1, 1'b0, 8'd0,
                    16'hffff, 16'hffff, 16'hffff,
                    22'h3fffff, 22'h3fffff);
        seed_slot(0, 16'hffff, 8'd9, 10'd5);
        run_cycles(60);

        // Seed only at an idle epoch boundary to exercise the public 30-bit
        // produced-word counter and all three 16-bit frame counters wrapping.
        begin_epoch(16'd7, 8'd0, 8'd1, 1'b0, 8'd0,
                    16'd12, 16'd14, 16'd16,
                    22'h3fffff, 22'h3fffff);
        seed_slot(0, 16'd12, 8'd0, 10'd10);
        seed_slot(1, 16'd14, 8'd0, 10'd10);
        seed_slot(2, 16'd16, 8'd0, 10'd10);
        seed_public_counters(30'h3ffffffe, 16'hffff, 16'hffff, 16'hffff);
        run_cycles(22);
        if (produced_words !== 32'd1 || frame_count0 !== 16'd0 ||
            frame_count1 !== 16'd0 || frame_count2 !== 16'd0)
            fail("produced-word or per-stream frame counters did not wrap at their declared widths");

        // A short high-end terminal exercises burst-cycle rollover without
        // waiting for the full 22-bit counter range.
        begin_epoch(16'd7, 8'd0, 8'd1, 1'b0, 8'd0,
                    16'd699, 16'd699, 16'd699,
                    22'h3ffffe, 22'h3ffffd);
        seed_burst_cycle(22'h3ffffd, 1'b1);
        run_cycles(1);
        if (dut.burst_cycle !== 22'h3ffffe || dut.burst_active !== 1'b0)
            fail("burst active terminal did not enter the final declared window cycle");
        run_cycles(1);
        if (dut.burst_cycle !== 22'd0 || dut.burst_active !== 1'b1)
            fail("burst-cycle counter did not wrap at the declared window terminal");
        run_cycles(80);

        // Seed the last word of chunk 31 and chunk 255. The output is checked
        // from the pre-update record; RAM contents are checked only after E5.
        begin_epoch(16'd7, 8'd0, 8'd1, 1'b0, 8'd0,
                    16'd200, 16'd200, 16'd200,
                    22'h3fffff, 22'h3fffff);
        seed_slot(0, 16'd100, 8'd31, 10'd699);
        run_cycles(80);
        begin_epoch(16'd7, 8'd0, 8'd1, 1'b0, 8'd0,
                    16'd200, 16'd200, 16'd200,
                    22'h3fffff, 22'h3fffff);
        seed_slot(0, 16'd100, 8'd255, 10'd699);
        run_cycles(80);

        // A finite final chunk writes index 255 and marks only its own lane
        // done. Later scheduled reads must not emit from that exhausted lane.
        begin_epoch(16'd7, 8'd0, 8'd1, 1'b1, 8'd255,
                    16'd200, 16'd200, 16'd200,
                    22'h3fffff, 22'h3fffff);
        seed_slot(0, 16'd100, 8'd254, 10'd699);
        run_cycles(140);
        if (dut.slot_done[0] !== 1'b1 || ref_slot_done[0] !== 1)
            fail("finite 255th chunk did not stop stream zero after E5");

        // Short finite limits exercise both schedule modes and prove that no
        // stream emits after its last chunk has drained through E5.
        run_finite_epoch(8'd1, 1'b0);
        run_finite_epoch(8'd2, 1'b0);
        run_finite_epoch(8'd1, 1'b1);
        run_finite_epoch(8'd2, 1'b1);

        if ($test$plusargs("SKIP_FULL255")) begin
            $display("RAM PRODUCER LIMITATION: full finite-255 epochs skipped by +SKIP_FULL255");
        end else begin
            // Full balanced and skewed epochs prove finite-cache arithmetic
            // and schedule fairness with strict independent output checking.
            begin_epoch(16'd7, 8'd0, 8'd1, 1'b0, 8'd255,
                        16'd65535, 16'd65535, 16'd65535,
                        22'h3fffff, 22'h3fffff);
            run_cycles(4300000);
            if (ref_produced_count !== 30'd535500 ||
                produced_words !== 32'd535500 || dut.slot_done !== 3'b111)
                fail("full balanced finite 255-chunk epoch did not complete all lanes");

            begin_epoch(16'd7, 8'd0, 8'd1, 1'b1, 8'd255,
                        16'd65535, 16'd65535, 16'd65535,
                        22'h3fffff, 22'h3fffff);
            run_cycles(5720000);
            if (ref_produced_count !== 30'd535500 ||
                produced_words !== 32'd535500 || dut.slot_done !== 3'b111)
                fail("full skewed finite 255-chunk epoch did not complete exactly");
            run_cycles(32);
            if (produced_words !== 32'd535500 || word_out.valid !== 1'b0 ||
                expected_due_valid !== 5'b00000 || dut.token_stage !== 3'd0)
                fail("full skewed exhausted streams emitted output after drain");
        end

        // Reset each E0..E5 ownership phase. E4 specifically verifies that
        // asynchronous STOP cancels an output before the pending RAM write.
        for (reset_phase = 0; reset_phase <= 5; reset_phase = reset_phase + 1)
            cancel_at_pipeline_phase(reset_phase);

        $display("RAM PRODUCER POSITIVE CASES PASS: cadence/fraction/burst, x36 latency, poison, finite limit, wraps and reset cancellation");
        $display("RAM PRODUCER REFERENCE PASS: independent reference scenarios");
        $finish(0);
    end

`ifdef RAM_PRODUCER_NEG_LATENCY
    initial begin
        if ($test$plusargs("NEG_LATENCY")) begin
            wait (nRST && dut.token_stage == 3'd4 && dut.token_emit);
            @(negedge SYSCLK);
            force dut.word_out = previous_public_sample;
            $display("RAM PRODUCER NEGATIVE INJECT: public output held at the previous cycle");
        end
    end
`endif

`ifdef RAM_PRODUCER_NEG_BYPASS_INVALID
    initial begin
        if ($test$plusargs("NEG_BYPASS_INVALID")) begin
            wait (nRST && dut.token_stage == 3'd3 && dut.token_invalid === 1'b1);
            force dut.token_invalid = 1'b0;
            $display("RAM PRODUCER NEGATIVE INJECT: invalid-slot protection bypassed");
            @(posedge SYSCLK);
            #0.2;
            release dut.token_invalid;
        end
    end
`endif

    initial begin
        #300000000;
        fail("RAM producer unit test timeout");
    end
endmodule
