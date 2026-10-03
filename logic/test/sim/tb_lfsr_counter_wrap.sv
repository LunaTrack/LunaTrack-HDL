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
        .frame_words0(frame_words0),
        .frame_words1(frame_words1),
        .frame_words2(frame_words2),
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

    function automatic logic [15:0] next_lfsr(input logic [15:0] value);
        next_lfsr = {value[14:0], value[15] ^ value[13] ^ value[12] ^ value[10]};
    endfunction

    task automatic fail(input string message);
        $fatal(1, "%s", message);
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
        // changing the five-bit marker sequence or the next chunk seed.
        @(negedge SYSCLK);
        dut.schedule = 4'b0001;
        dut.chunk_index[0] = 8'hff;
        dut.chunk_word[0] = 10'd699;
        dut.frame_word[0] = 16'd100;
        dut.frame_count[0] = 16'd17;
        dut.lfsr[0] = 16'ha55a;
        dut.produced_words_count = 30'h3fffffff;
        max_chunks = 8'd0;
        #1;
        if (!dut.raw_word[3] || dut.raw_word[1:0] !== 2'd0 || dut.raw_word[19:4] !== 16'ha55a ||
            dut.raw_word[2])
            fail("chunk wrap precondition or final payload mismatch");

        @(posedge SYSCLK);
        #1;
        if (dut.chunk_index[0] !== 8'd0 || dut.chunk_word[0] !== 10'd0 ||
            dut.lfsr[0] !== 16'h1d0f || dut.frame_count[0] !== 16'd17 ||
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

        // max_chunks=0 means continuous mode, including after index wrap.
        max_chunks = 8'hff;
        @(negedge SYSCLK);
        dut.schedule = 4'b0001;
        dut.chunk_index[0] = 8'hff;
        dut.chunk_word[0] = 10'd0;
        #1;
        if (dut.raw_word[3])
            fail("finite max_chunks accepted index 0xff");
        max_chunks = 8'd0;
        #1;
        if (!dut.raw_word[3])
            fail("unlimited max_chunks rejected wrapped index");

        // A frame-end increment at chunk 0xff must wrap the frame counter while
        // leaving the next payload word on the normal LFSR trajectory.
        @(negedge SYSCLK);
        dut.schedule = 4'b0001;
        dut.chunk_index[0] = 8'd12;
        dut.chunk_word[0] = 10'd3;
        dut.frame_word[0] = frame_words0 - 1'b1;
        dut.frame_count[0] = 16'hffff;
        dut.lfsr[0] = 16'hbeef;
        #1;
        if (!dut.raw_word[3] || !dut.raw_word[2] || dut.raw_word[19:4] !== 16'hbeef)
            fail("frame-wrap precondition or payload mismatch");

        @(posedge SYSCLK);
        #1;
        if (frame_count0 !== 16'd0 || dut.frame_word[0] !== 16'd0 ||
            dut.chunk_word[0] !== 10'd4 || dut.lfsr[0] !== next_lfsr(16'hbeef))
            fail("frame counter wrap disturbed normal producer state");
        repeat (2) @(posedge SYSCLK);
        #1;
        if (!dut.raw_word[3] || dut.raw_word[1:0] !== 2'd0 || dut.raw_word[2] ||
            dut.raw_word[19:4] !== next_lfsr(16'hbeef))
            fail("post-frame payload did not follow the LFSR trajectory");

        $display("LFSR COUNTER WRAP PASS: chunk=0xff->0, frame=0xffff->0, finite/unlimited bounds");
        $finish(0);
    end
endmodule
