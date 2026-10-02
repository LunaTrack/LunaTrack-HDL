// Focused boundary regression for the headless producer's narrowed counters.
// This intentionally reaches the 16-bit wrap points through hierarchy so the
// test does not need to spend 65536 * 700 clocks on a normal producer run.
module TB_LFSR_COUNTER_WRAP;
    logic SYSCLK = 1'b0;
    logic nRST = 1'b0;
    logic [15:0] period_cycles = 16'd1;
    logic [15:0] rate_remainder = 16'd0;
    logic [15:0] rate_denominator = 16'd1;
    logic stream_skew = 1'b0;
    logic [15:0] frame_words0 = 16'd15833;
    logic [15:0] frame_words1 = 16'd15833;
    logic [15:0] frame_words2 = 16'd15833;
    logic [21:0] burst_window_cycles = 22'd0;
    logic [21:0] burst_active_cycles = 22'd0;
    logic [15:0] max_chunks = 16'd0;
    packed16_t word_out;
    logic [31:0] produced_words;
    logic [15:0] frame_count0;
    logic [15:0] frame_count1;
    logic [15:0] frame_count2;

    LFSR_TEST_PRODUCER dut (
        .SYSCLK(SYSCLK),
        .nRST(nRST),
        .period_cycles(period_cycles),
        .rate_remainder(rate_remainder),
        .rate_denominator(rate_denominator),
        .stream_skew(stream_skew),
        .frame_words0(frame_words0),
        .frame_words1(frame_words1),
        .frame_words2(frame_words2),
        .burst_window_cycles(burst_window_cycles),
        .burst_active_cycles(burst_active_cycles),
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
        $display("FAIL: %s", message);
        $finish(1);
    endtask

    initial begin
        repeat (2) @(posedge SYSCLK);
        nRST = 1'b1;

        // A final word in chunk 0xffff must advance to chunk 0 without
        // changing the five-bit marker sequence or the next chunk seed.
        @(negedge SYSCLK);
        dut.turn = 2'd0;
        dut.chunk_index[0] = 16'hffff;
        dut.chunk_word[0] = 10'd699;
        dut.frame_word[0] = 16'd100;
        dut.frame_count[0] = 16'd17;
        dut.lfsr[0] = 16'ha55a;
        dut.produced_words_count = 30'h3fffffff;
        max_chunks = 16'd0;
        #1;
        if (!word_out.valid || word_out.sel !== 2'd0 || word_out.d !== 16'ha55a ||
            word_out.frame_end)
            fail("chunk wrap precondition or final payload mismatch");

        @(posedge SYSCLK);
        #1;
        if (dut.chunk_index[0] !== 16'd0 || dut.chunk_word[0] !== 10'd0 ||
            dut.lfsr[0] !== 16'h1d0f || dut.frame_count[0] !== 16'd17 ||
            dut.produced_words_count !== 30'd0 || produced_words !== 32'd0)
            fail("chunk or 30-bit produced-word counter did not wrap correctly");

        // Two other streams are selected before stream 0 is visible again.
        // Its first word must retain the D000 marker for low-five pattern 0.
        repeat (2) @(posedge SYSCLK);
        #1;
        if (!word_out.valid || word_out.sel !== 2'd0 || word_out.d !== 16'hd000)
            fail("wrapped chunk marker is not D000");
        @(posedge SYSCLK);
        #1;
        if (word_out.sel !== 2'd1 || word_out.d !== 16'hc000)
            fail("round-robin stream changed after chunk wrap");
        repeat (2) @(posedge SYSCLK);
        #1;
        if (!word_out.valid || word_out.sel !== 2'd0 || word_out.d !== 16'hc000)
            fail("wrapped chunk low-five marker is not C000");

        // max_chunks=0 means continuous mode, including after index wrap.
        max_chunks = 16'hffff;
        @(negedge SYSCLK);
        dut.turn = 2'd0;
        dut.chunk_index[0] = 16'hffff;
        dut.chunk_word[0] = 10'd0;
        #1;
        if (word_out.valid)
            fail("finite max_chunks accepted index 0xffff");
        max_chunks = 16'd0;
        #1;
        if (!word_out.valid)
            fail("unlimited max_chunks rejected wrapped index");

        // A frame-end increment at 0xffff must wrap the frame counter while
        // leaving the next payload word on the normal LFSR trajectory.
        @(negedge SYSCLK);
        dut.turn = 2'd0;
        dut.chunk_index[0] = 16'd12;
        dut.chunk_word[0] = 10'd3;
        dut.frame_word[0] = frame_words0 - 1'b1;
        dut.frame_count[0] = 16'hffff;
        dut.lfsr[0] = 16'hbeef;
        #1;
        if (!word_out.valid || !word_out.frame_end || word_out.d !== 16'hbeef)
            fail("frame-wrap precondition or payload mismatch");

        @(posedge SYSCLK);
        #1;
        if (frame_count0 !== 16'd0 || dut.frame_word[0] !== 16'd0 ||
            dut.chunk_word[0] !== 10'd4 || dut.lfsr[0] !== next_lfsr(16'hbeef))
            fail("frame counter wrap disturbed normal producer state");
        repeat (2) @(posedge SYSCLK);
        #1;
        if (!word_out.valid || word_out.sel !== 2'd0 || word_out.frame_end ||
            word_out.d !== next_lfsr(16'hbeef))
            fail("post-frame payload did not follow the LFSR trajectory");

        $display("LFSR COUNTER WRAP PASS: chunk=0xffff->0, frame=0xffff->0, finite/unlimited bounds");
        $finish(0);
    end
endmodule
