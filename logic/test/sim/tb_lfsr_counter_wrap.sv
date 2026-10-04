// Focused boundary regression for the headless producer's narrowed counters.
// This intentionally reaches the 16-bit wrap points through hierarchy so the
// test does not need to spend 65536 * 700 clocks on a normal producer run.
module TB_LFSR_COUNTER_WRAP;
    logic SYSCLK = 1'b0;
    logic nRST = 1'b0;
    logic [15:0] period_cycles = 16'd1;
    logic [7:0] rate_remainder = 8'd0;
    logic [7:0] rate_denominator = 8'd1;
    logic stream_skew = 1'b0;
    logic [15:0] frame_words0 = 16'd15833;
    logic [15:0] frame_words1 = 16'd15833;
    logic [15:0] frame_words2 = 16'd15833;
    wire [15:0] frame_last0 = frame_words0 - 16'd1;
    wire [15:0] frame_last1 = frame_words1 - 16'd1;
    wire [15:0] frame_last2 = frame_words2 - 16'd1;
    logic [21:0] burst_window_cycles = 22'd0;
    logic [21:0] burst_active_cycles = 22'd0;
    wire [15:0] cadence_reload_short =
        (period_cycles == 0 ? 16'd1 : period_cycles) - 16'd1;
    wire [21:0] burst_window_last = burst_window_cycles - 22'd1;
    wire [21:0] burst_active_last = burst_active_cycles - 22'd1;
    logic [7:0] max_chunks = 8'd0;
    packed16_t word_out;
    logic [31:0] produced_words;
    logic [15:0] frame_count0;
    logic [15:0] frame_count1;
    logic [15:0] frame_count2;
    packed16_t sampled_raw_word;

    LFSR_TEST_PRODUCER dut (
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

    always #5 SYSCLK = ~SYSCLK;

    function automatic logic [15:0] stream_seed(input integer stream);
        case (stream)
            0: stream_seed = 16'h1D0F;
            1: stream_seed = 16'h2A5B;
            default: stream_seed = 16'h5A31;
        endcase
    endfunction

    task automatic fail(input string message);
        $fatal(1, "%s", message);
    endtask

    task automatic check_finite_limit(
        input integer limit,
        input integer first_chunk,
        input logic skew
    );
        integer accepted_words;
        integer cycles;
        begin
            // Finite configuration is written while the producer reset is
            // held, then each lane's terminal prediction is allowed to settle
            // during a complete 700-word chunk at the minimum cadence.
            @(negedge SYSCLK);
            nRST = 1'b0;
            max_chunks = limit[7:0];
            stream_skew = skew;
            period_cycles = 16'd1;
            rate_remainder = 0;
            rate_denominator = 1;
            repeat (3) @(posedge SYSCLK);

            @(negedge SYSCLK);
            nRST = 1'b1;
            @(posedge SYSCLK);
            #1;
            @(negedge SYSCLK);
            dut.schedule = 4'b0001;
            dut.chunk_index[0] = first_chunk[7:0];
            dut.chunk_word[0] = 10'd0;

            accepted_words = 0;
            cycles = 0;
            while (accepted_words < 700 && cycles < 5000) begin
                @(posedge SYSCLK);
                if (dut.local_fire0) accepted_words = accepted_words + 1;
                cycles = cycles + 1;
            end
            #1;
            if (accepted_words != 700 || dut.allow_chunk[0] !== 1'b0)
                fail("finite chunk did not stop immediately after accepted word 699");
            if (dut.chunk_index[0] !== first_chunk[7:0] + 1'b1 ||
                dut.chunk_word[0] !== 10'd0)
                fail("finite chunk terminal advanced to an unexpected position");

            // Keep lane 0 selected while the cadence remains at period one.
            // It must not publish a first word from a disallowed next chunk.
            @(negedge SYSCLK);
            dut.schedule = 4'b0001;
            #1;
            if (dut.local_fire0)
                fail("finite producer emitted an extra chunk word");
        end
    endtask

    task automatic check_full_255_epoch(input logic skew);
        integer accepted0;
        integer accepted1;
        integer accepted2;
        integer cycles;
        begin
            // This profile starts at chunk zero and exercises the registered
            // last-chunk prediction across all 255 finite chunks per lane.
            @(negedge SYSCLK);
            nRST = 1'b0;
            max_chunks = 8'd255;
            stream_skew = skew;
            period_cycles = 16'd1;
            rate_remainder = 0;
            rate_denominator = 1;
            repeat (3) @(posedge SYSCLK);

            @(negedge SYSCLK);
            nRST = 1'b1;
            accepted0 = 0;
            accepted1 = 0;
            accepted2 = 0;
            cycles = 0;
            while ((accepted0 < 178500 || accepted1 < 178500 || accepted2 < 178500) &&
                   cycles < 800000) begin
                @(posedge SYSCLK);
                if (dut.local_fire0) accepted0 = accepted0 + 1;
                if (dut.local_fire1) accepted1 = accepted1 + 1;
                if (dut.local_fire2) accepted2 = accepted2 + 1;
                cycles = cycles + 1;
            end
            #1;
            if (accepted0 != 178500 || accepted1 != 178500 || accepted2 != 178500)
                fail("unforced 255-chunk epoch ended early or exceeded its limit");
            if (dut.allow_chunk !== 3'b000 ||
                dut.chunk_index[0] !== 8'd255 || dut.chunk_index[1] !== 8'd255 ||
                dut.chunk_index[2] !== 8'd255 || dut.chunk_word[0] !== 10'd0 ||
                dut.chunk_word[1] !== 10'd0 || dut.chunk_word[2] !== 10'd0)
                fail("unforced 255-chunk epoch did not stop on all three lane terminals");
            $display("FINITE 255 EPOCH PASS: skew=%b cycles=%0d chunks=255 per lane",
                     skew, cycles);
        end
    endtask

    // The writer-facing bundle must be the raw source bundle sampled on the
    // preceding edge.  Keep source-state checks below on raw_word so they
    // continue to describe the current producer state rather than the bundle
    // that is intentionally in flight to the writer.
    always @(posedge SYSCLK) begin
        sampled_raw_word = dut.raw_word;
        #1;
        if (nRST && word_out !== sampled_raw_word)
            fail("registered producer bundle is not one SYSCLK behind raw_word");
    end

    initial begin
        repeat (2) @(posedge SYSCLK);
        @(negedge SYSCLK);
        nRST = 1'b1;

        // The output bundle is a real asynchronous-reset register: asserting
        // reset between SYSCLK rising edges must discard an already queued
        // valid word without waiting for another clock.
        @(posedge SYSCLK);
        #1;
        if (!word_out.valid)
            fail("producer did not queue a valid word before asynchronous reset");
        @(negedge SYSCLK);
        #1;
        nRST = 1'b0;
        #1;
        if (word_out.valid)
            fail("asynchronous reset did not discard queued producer word");
        @(negedge SYSCLK);
        nRST = 1'b1;

        // A final word in chunk 0xff must advance to chunk 0 without
        // changing the five-bit marker sequence or derived payload pattern.
        @(negedge SYSCLK);
        dut.schedule = 4'b0001;
        dut.chunk_index[0] = 8'hff;
        dut.chunk_word[0] = 10'd699;
        dut.frame_word[0] = 16'd100;
        dut.frame_count[0] = 16'd17;
        dut.produced_words_count = 30'h3fffffff;
        max_chunks = 8'd0;
        #1;
        if (!dut.raw_word[3] || dut.raw_word[1:0] !== 2'd0 ||
            dut.raw_word[19:4] !== (stream_seed(0) ^ (16'd31 << 8) ^ 16'd699) ||
            dut.raw_word[2])
            fail("chunk wrap precondition or final payload mismatch");

        @(posedge SYSCLK);
        #1;
        if (dut.chunk_index[0] !== 8'd0 || dut.chunk_word[0] !== 10'd0 ||
            dut.frame_count[0] !== 16'd17 ||
            dut.produced_words_count !== 30'd0 || produced_words !== 32'd0)
            fail("chunk or 30-bit produced-word counter did not wrap correctly");

        // Two other streams are selected before stream 0 is visible again.
        // Its first word must retain the D000 marker for low-five pattern 0.
        repeat (2) @(posedge SYSCLK);
        #1;
        if (!dut.raw_word[3] || dut.raw_word[1:0] !== 2'd0 || dut.raw_word[19:4] !== 16'hd000)
            fail("wrapped chunk marker is not D000");
        @(posedge SYSCLK);
        #1;
        if (dut.raw_word[1:0] !== 2'd1 || dut.raw_word[19:4] !== 16'hc000)
            fail("round-robin stream changed after chunk wrap");
        repeat (2) @(posedge SYSCLK);
        #1;
        if (!dut.raw_word[3] || dut.raw_word[1:0] !== 2'd0 || dut.raw_word[19:4] !== 16'hc000)
            fail("wrapped chunk low-five marker is not C000");

        // A frame-end increment at chunk 0xff must wrap the frame counter while
        // preserving the position-derived payload sequence.
        @(negedge SYSCLK);
        dut.schedule = 4'b0001;
        dut.chunk_index[0] = 8'd12;
        dut.chunk_word[0] = 10'd3;
        dut.frame_word[0] = frame_last0;
        dut.frame_count[0] = 16'hffff;
        #1;
        if (!dut.raw_word[3] || !dut.raw_word[2] ||
            dut.raw_word[19:4] !== (stream_seed(0) ^ (16'd12 << 8) ^ 16'd3))
            fail("frame-wrap precondition or payload mismatch");

        @(posedge SYSCLK);
        #1;
        if (frame_count0 !== 16'd0 || dut.frame_word[0] !== 16'd0 ||
            dut.chunk_word[0] !== 10'd4)
            fail("frame counter wrap disturbed normal producer state");
        repeat (2) @(posedge SYSCLK);
        #1;
        if (!dut.raw_word[3] || dut.raw_word[1:0] !== 2'd0 || dut.raw_word[2] ||
            dut.raw_word[19:4] !== (stream_seed(0) ^ (16'd12 << 8) ^ 16'd4))
            fail("post-frame payload did not follow the chunk-position formula");

        check_finite_limit(1, 0, 1'b0);
        check_finite_limit(1, 0, 1'b1);
        check_finite_limit(255, 254, 1'b0);
        check_finite_limit(255, 254, 1'b1);
        check_full_255_epoch(1'b0);
        check_full_255_epoch(1'b1);

        $display("LFSR COUNTER WRAP PASS: chunk/frame wrap, forced finite terminal, full 255-chunk epochs and period-one balanced/skew limits");
        $finish(0);
    end
endmodule
