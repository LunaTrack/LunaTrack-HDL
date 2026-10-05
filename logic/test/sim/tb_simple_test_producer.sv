`timescale 1ns/1ps
module TB_SIMPLE_TEST_PRODUCER;
    logic SYSCLK = 1'b0;
    always #3.125 SYSCLK = ~SYSCLK;

    logic nRST = 1'b0;
    logic [15:0] period_cycles = 16'd8;
    logic stream_skew = 1'b0;
    logic [7:0] max_chunks = 8'd0;
    logic [15:0] frame_last0 = 16'd699;
    logic [15:0] frame_last1 = 16'd699;
    logic [15:0] frame_last2 = 16'd699;
    packed16_t word_out;

    integer reference_position [0:2];
    integer reference_chunk [0:2];
    integer reference_frame_position [0:2];
    integer reference_frame_last [0:2];
    integer reference_chunks [0:2];
    integer reference_done [0:2];
    integer output_count [0:2];
    integer frame_end_count [0:2];

    SIMPLE_TEST_PRODUCER dut(
        .SYSCLK(SYSCLK), .nRST(nRST), .period_cycles(period_cycles),
        .stream_skew(stream_skew), .max_chunks(max_chunks),
        .frame_last0(frame_last0), .frame_last1(frame_last1),
        .frame_last2(frame_last2), .word_out(word_out)
    );

    function automatic logic [15:0] reference_payload(
        input integer stream,
        input integer chunk,
        input integer position
    );
        logic [15:0] seed_value;
        integer pattern_value;
        begin
            pattern_value = chunk & 31;
            case (stream)
                0: seed_value = 16'h1D0F;
                1: seed_value = 16'h2A5B;
                default: seed_value = 16'h5A31;
            endcase
            case (position)
                0: reference_payload = 16'hD000 | stream;
                1: reference_payload = 16'hC000 | pattern_value;
                2: reference_payload = 16'hA000 | (stream << 5) | pattern_value;
                default: reference_payload = seed_value ^
                                             (pattern_value << 8) ^ position;
            endcase
        end
    endfunction

    task automatic reset_reference(input integer len0, input integer len1,
                                   input integer len2);
        begin
            reference_frame_last[0] = len0 - 1;
            reference_frame_last[1] = len1 - 1;
            reference_frame_last[2] = len2 - 1;
            for (integer stream = 0; stream < 3; stream++) begin
                reference_position[stream] = 0;
                reference_chunk[stream] = 0;
                reference_frame_position[stream] = 0;
                reference_chunks[stream] = 0;
                reference_done[stream] = 0;
                output_count[stream] = 0;
                frame_end_count[stream] = 0;
            end
        end
    endtask

    task automatic run_profile(input integer period,
                               input integer skew,
                               input integer finite_chunks,
                               input integer len0,
                               input integer len1,
                               input integer len2,
                               input integer tick_count,
                               input integer quiet_cycles,
                               input string label);
        integer schedule_slot;
        integer schedule_wraps;
        integer selected_stream;
        integer cycle_count;
        integer cycle;
        integer expected_tick_cycle;
        logic expected_frame_end;
        packed16_t expected;
        begin
            @(negedge SYSCLK);
            nRST = 1'b0;
            period_cycles = period;
            stream_skew = skew;
            max_chunks = finite_chunks;
            frame_last0 = len0 - 1;
            frame_last1 = len1 - 1;
            frame_last2 = len2 - 1;
            reset_reference(len0, len1, len2);
            repeat (3) @(posedge SYSCLK);
            #0.1;
            if (word_out !== '0)
                $fatal(1, "%s retained output during reset", label);
            @(negedge SYSCLK);
            nRST = 1'b1;

            schedule_slot = 0;
            schedule_wraps = 0;
            expected_tick_cycle = period + 2;
            cycle_count = expected_tick_cycle + (tick_count - 1) * period + quiet_cycles;
            for (cycle = 1; cycle <= cycle_count; cycle = cycle + 1) begin
                @(posedge SYSCLK);
                #0.1;
                expected = '0;
                if (cycle == expected_tick_cycle) begin
                    selected_stream = (schedule_slot == 3) ? 0 : schedule_slot;
                    if (!reference_done[selected_stream]) begin
                        expected_frame_end =
                            reference_frame_position[selected_stream] ==
                            reference_frame_last[selected_stream];
                        expected.valid = 1'b1;
                        expected.sel = selected_stream;
                        expected.frame_end = expected_frame_end;
                        expected.d = reference_payload(
                            selected_stream, reference_chunk[selected_stream],
                            reference_position[selected_stream]);
                        output_count[selected_stream] =
                            output_count[selected_stream] + 1;
                        if (expected_frame_end)
                            frame_end_count[selected_stream] =
                                frame_end_count[selected_stream] + 1;

                        if (expected_frame_end)
                            reference_frame_position[selected_stream] = 0;
                        else
                            reference_frame_position[selected_stream] =
                                reference_frame_position[selected_stream] + 1;

                        if (reference_position[selected_stream] == 699) begin
                            reference_position[selected_stream] = 0;
                            reference_chunk[selected_stream] =
                                (reference_chunk[selected_stream] + 1) & 255;
                            reference_chunks[selected_stream] =
                                reference_chunks[selected_stream] + 1;
                            if (finite_chunks != 0 &&
                                reference_chunks[selected_stream] == finite_chunks)
                                reference_done[selected_stream] = 1;
                        end else begin
                            reference_position[selected_stream] =
                                reference_position[selected_stream] + 1;
                        end
                    end

                    if (stream_skew) begin
                        if (schedule_slot == 3) begin
                            schedule_slot = 0;
                            schedule_wraps = schedule_wraps + 1;
                        end else begin
                            schedule_slot = schedule_slot + 1;
                        end
                    end else if (schedule_slot == 2) begin
                        schedule_slot = 0;
                        schedule_wraps = schedule_wraps + 1;
                    end else begin
                        schedule_slot = schedule_slot + 1;
                    end

                    if (expected_tick_cycle <= cycle_count - quiet_cycles)
                        expected_tick_cycle = expected_tick_cycle + period;
                end

                if (word_out !== expected)
                    $fatal(1, "%s period=%0d cycle=%0d got=%h expected=%h",
                           label, period, cycle, word_out, expected);
            end

            if (finite_chunks != 0) begin
                for (integer stream = 0; stream < 3; stream++) begin
                    if (!reference_done[stream] ||
                        output_count[stream] != finite_chunks * 700)
                        $fatal(1, "%s finite limit stream=%0d outputs=%0d chunks=%0d",
                               label, stream, output_count[stream],
                               reference_chunks[stream]);
                end
            end else if (tick_count < 537600) begin
                if (output_count[0] + output_count[1] + output_count[2] != tick_count)
                    $fatal(1, "%s output total=%0d expected scheduled ticks=%0d",
                           label, output_count[0] + output_count[1] + output_count[2],
                           tick_count);
            end
            if (tick_count > 48 && schedule_wraps <= 15)
                $fatal(1, "%s did not cross more than fifteen schedule wraps", label);
        end
    endtask

    task automatic check_reset_phase_cancellation;
        begin
            @(negedge SYSCLK); nRST = 1'b0; period_cycles = 16'd8;
            stream_skew = 1'b0; max_chunks = 8'd0;
            frame_last0 = 16'd699; frame_last1 = 16'd699; frame_last2 = 16'd699;
            repeat (3) @(posedge SYSCLK);
            @(negedge SYSCLK); nRST = 1'b1;
            for (integer cycle = 1; cycle <= 8; cycle++) begin
                @(posedge SYSCLK); #0.1;
                if (word_out.valid)
                    $fatal(1, "first reset phase leaked a word before output latency");
            end
            // Reset after a request capture but before its decoded output.
            @(negedge SYSCLK); nRST = 1'b0; #0.1;
            if (word_out !== '0)
                $fatal(1, "reset did not asynchronously cancel captured request");
            repeat (20) begin
                @(posedge SYSCLK); #0.1;
                if (word_out !== '0)
                    $fatal(1, "captured request escaped producer reset");
            end

            @(negedge SYSCLK); nRST = 1'b1;
            for (integer cycle = 1; cycle <= 10; cycle++) begin
                @(posedge SYSCLK); #0.1;
                if (cycle == 10) begin
                    if (!word_out.valid || word_out.sel !== 2'd0 ||
                        word_out.d !== 16'hD000)
                        $fatal(1, "restart did not restore first word phase");
                    @(negedge SYSCLK); nRST = 1'b0; #0.1;
                    if (word_out !== '0)
                        $fatal(1, "reset did not cancel registered output immediately");
                end else if (word_out.valid) begin
                    $fatal(1, "restart first output arrived early at cycle %0d", cycle);
                end
            end
            repeat (20) begin
                @(posedge SYSCLK); #0.1;
                if (word_out !== '0)
                    $fatal(1, "registered output survived producer reset");
            end
        end
    endtask

    initial begin : timebase_guard
        realtime first_edge, after_fractional_delay, second_edge;
        @(posedge SYSCLK); first_edge = $realtime;
        #0.2; after_fractional_delay = $realtime;
        if (after_fractional_delay - first_edge < 0.199 ||
            after_fractional_delay - first_edge > 0.201)
            $fatal(1, "producer bench fractional time precision lost");
        @(posedge SYSCLK); second_edge = $realtime;
        if (second_edge - first_edge < 6.249 || second_edge - first_edge > 6.251)
            $fatal(1, "producer bench 160 MHz timebase incorrect");
    end

    initial begin
        check_reset_phase_cancellation();
        run_profile(8, 0, 0, 700, 700, 700, 24, 0, "N8 balanced cadence");
        if (output_count[0] != 8 || output_count[1] != 8 || output_count[2] != 8)
            $fatal(1, "balanced schedule distribution mismatch");
        run_profile(8, 1, 0, 700, 700, 700, 24, 0, "N8 skew cadence");
        if (output_count[0] != 12 || output_count[1] != 6 || output_count[2] != 6)
            $fatal(1, "skewed 2:1:1 schedule distribution mismatch");
        run_profile(43, 0, 0, 700, 700, 700, 24, 0, "N43 cadence");
        run_profile(64, 0, 0, 700, 700, 700, 24, 0, "N64 cadence");
        run_profile(65535, 0, 0, 700, 700, 700, 3, 0, "N65535 cadence");

        run_profile(8, 0, 0, 701, 1400, 1399, 6300, 0,
                    "frame ends next-first, last, and middle");
        if (frame_end_count[0] != 2 || frame_end_count[1] != 1 ||
            frame_end_count[2] != 1)
            $fatal(1, "frame terminal coverage mismatch 701/1400/1399");

        run_profile(8, 0, 1, 700, 700, 700, 2100, 64, "finite one chunk");
        run_profile(8, 1, 2, 700, 700, 700, 5600, 64, "finite two chunks skew");
        run_profile(8, 1, 255, 700, 700, 700, 714000, 64,
                    "finite 255 chunks and schedule wraps");
        run_profile(8, 0, 0, 700, 700, 700, 537600, 0,
                    "unlimited 8-bit chunk-index wrap at 256");
        if (output_count[0] != 179200 || output_count[1] != 179200 ||
            output_count[2] != 179200)
            $fatal(1, "unlimited chunk-index wrap output totals mismatch");

        $display("SIMPLE PRODUCER PASS: exact N=8/43/64/65535 spacing, first-output phase, reset cancellation, balanced/skew schedules, frames 701/1400/1399, finite 1/2/255 limits, 256-chunk index wrap");
        $finish;
    end

    initial begin
        #300000000;
        $fatal(1, "simple producer simulation global timeout");
    end
endmodule
