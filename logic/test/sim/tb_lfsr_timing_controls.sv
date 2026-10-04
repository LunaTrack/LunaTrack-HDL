`timescale 1ns/1ps
module TB_LFSR_TIMING_CONTROLS;
    logic SYSCLK = 1'b0;
    logic nRST = 1'b0;
    logic [15:0] period_cycles = 16'd64;
    logic [7:0] rate_remainder = 8'd7;
    logic [7:0] rate_denominator = 8'd19;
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
    logic [15:0] frame_count0, frame_count1, frame_count2;
    logic [7:0] forced_phase;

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

    task automatic fail(input string message);
        begin
            $fatal(1, "%s", message);
        end
    endtask

    // Exhaustively compare the shared subtract/borrow form used by the
    // producer with the original unsigned compare for every possible 9-bit
    // phase sum and 8-bit denominator. This includes denominator zero,
    // equality, underflow, and both sides of the 8-bit phase wrap.
    task automatic check_phase_arithmetic;
        integer sum_value;
        integer denominator_value;
        integer expected_extra_integer;
        integer expected_next_integer;
        logic [7:0] test_remainder;
        logic expected_extra;
        logic [7:0] expected_next;
        logic [9:0] expected_delta;
        begin
            forced_phase = 0;
            force dut.rate_phase = forced_phase;
            for (sum_value = 0; sum_value <= 510; sum_value = sum_value + 1) begin
                if (sum_value > 255) begin
                    forced_phase = 8'd255;
                    test_remainder = sum_value - 255;
                end else begin
                    forced_phase = sum_value;
                    test_remainder = 0;
                end
                rate_remainder = test_remainder;
                for (denominator_value = 0; denominator_value <= 255;
                     denominator_value = denominator_value + 1) begin
                    rate_denominator = denominator_value;
                    #0.001;
                    expected_extra_integer = denominator_value != 0 &&
                                             sum_value >= denominator_value;
                    expected_next_integer = (sum_value -
                        (expected_extra_integer ? denominator_value : 0)) & 255;
                    expected_extra = expected_extra_integer[0];
                    expected_next = expected_next_integer[7:0];
                    expected_delta = (sum_value - denominator_value) & 1023;
                    if (dut.phase_sum !== sum_value[8:0] ||
                        dut.phase_delta !== expected_delta ||
                        dut.extra_cycle !== expected_extra ||
                        dut.phase_next !== expected_next) begin
                        $display("phase arithmetic sum=%0d denominator=%0d delta=%0d extra=%b next=%0d expected delta=%0d extra=%b next=%0d",
                                 sum_value, denominator_value, dut.phase_delta,
                                 dut.extra_cycle, dut.phase_next, expected_delta,
                                 expected_extra, expected_next);
                        fail("subtraction-based phase arithmetic diverged from the original model");
                    end
                end
            end
            release dut.rate_phase;
        end
    endtask

    // Change settings twice while reset is held, then compare every source
    // valid cycle and registered writer-valid cycle against the original
    // counter/fraction model. This checks reset-time control refresh and the
    // exact first tick after reset release without relying on DUT shadow state.
    task automatic run_profile(
        input integer period_value,
        input integer remainder_value,
        input integer denominator_value,
        input integer window_value,
        input integer active_value,
        input integer cycles,
        input string profile_name
    );
        integer ref_cadence;
        integer ref_phase;
        integer ref_burst_cycle;
        integer effective_period;
        integer phase_sum;
        integer extra_cycle;
        integer expected_period;
        integer tick_expected;
        begin
            @(negedge SYSCLK);
            nRST = 1'b0;
            period_cycles = 16'd9;
            rate_remainder = 8'd3;
            rate_denominator = 8'd8;
            burst_window_cycles = 22'd6;
            burst_active_cycles = 22'd2;
            repeat (2) @(posedge SYSCLK);

            @(negedge SYSCLK);
            period_cycles = period_value[15:0];
            rate_remainder = remainder_value[7:0];
            rate_denominator = denominator_value[7:0];
            burst_window_cycles = window_value[21:0];
            burst_active_cycles = active_value[21:0];
            repeat (3) @(posedge SYSCLK);

            ref_cadence = 0;
            ref_phase = 0;
            ref_burst_cycle = 0;
            @(negedge SYSCLK);
            nRST = 1'b1;
            // Exercise the largest 22-bit terminal without a four-million
            // cycle simulation. The independent reference is seeded with the
            // raw cycle value, while the DUT sees the encoded terminal input.
            if (window_value == 22'h3fffff && active_value == window_value) begin
                ref_burst_cycle = window_value - 2;
                dut.burst_cycle = window_value - 2;
            end

            for (integer cycle = 0; cycle < cycles; cycle++) begin
                @(posedge SYSCLK);
                tick_expected = ((window_value == 0) ||
                                 (ref_burst_cycle < active_value)) &&
                                (ref_cadence == 0);
                if (dut.raw_word[3] !== tick_expected[0]) begin
                    $display("profile=%s cycle=%0d raw valid got=%b expected=%0d burst=%0d cadence=%0d",
                             profile_name, cycle, dut.raw_word[3], tick_expected,
                             ref_burst_cycle, ref_cadence);
                    fail("raw producer cadence or burst boundary changed");
                end
                #1;
                if (word_out.valid !== tick_expected[0]) begin
                    $display("profile=%s cycle=%0d output valid got=%b expected=%0d",
                             profile_name, cycle, word_out.valid, tick_expected);
                    fail("registered producer output latency changed");
                end

                if (window_value != 0) begin
                    if (ref_burst_cycle == window_value - 1)
                        ref_burst_cycle = 0;
                    else
                        ref_burst_cycle = ref_burst_cycle + 1;
                end
                if (ref_cadence != 0)
                    ref_cadence = ref_cadence - 1;
                if (tick_expected != 0) begin
                    effective_period = period_value == 0 ? 1 : period_value;
                    phase_sum = ref_phase + remainder_value;
                    extra_cycle = denominator_value != 0 &&
                                  phase_sum >= denominator_value;
                    expected_period = effective_period - 1 + extra_cycle;
                    ref_cadence = expected_period;
                    ref_phase = phase_sum - (extra_cycle ? denominator_value : 0);
                end
                if (dut.cadence + dut.extra_hold !== ref_cadence[15:0]) begin
                    $display("profile=%s cycle=%0d encoded cadence got=%0d expected=%0d hold=%b",
                             profile_name, cycle, dut.cadence, ref_cadence, dut.extra_hold);
                    fail("short reload plus extra hold changed raw cadence");
                end
                if (dut.rate_phase !== ref_phase[7:0])
                    fail("raw fractional phase changed after reload");
            end

            @(negedge SYSCLK);
            nRST = 1'b0;
            #1;
            if (word_out !== '0)
                fail("asynchronous reset did not clear the complete producer output bundle");
        end
    endtask

    initial begin
        check_phase_arithmetic();
        run_profile(0, 0, 0, 0, 0, 32, "period0-window0-active0");
        run_profile(1, 1, 2, 0, 0, 96, "period1-carry1of2");
        run_profile(1, 7, 19, 0, 0, 240, "period1-carry7of19");
        run_profile(65535, 0, 1, 0, 0, 8, "period-ffff-reload");
        run_profile(4, 7, 19, 7, 3, 560, "active-prefix");
        run_profile(3, 1, 2, 5, 5, 360, "active-equals-window");
        run_profile(4, 7, 19, 4, 7, 360, "active-exceeds-window");
        run_profile(0, 7, 19, 1, 0, 64, "window1-active0");
        run_profile(1, 1, 2, 1, 1, 96, "window1-active1");
        run_profile(2, 7, 19, 22'h3fffff, 22'h3fffff, 12, "max-window-wrap");
        $display("LFSR TIMING CONTROLS PASS: fractional cadence, burst endpoints, reset refresh and first tick");
        $finish(0);
    end

    initial begin
        #1000000;
        fail("timing-control test timeout");
    end
endmodule
