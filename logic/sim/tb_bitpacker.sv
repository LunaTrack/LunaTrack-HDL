`timescale 1ns/1ps

// Self-checking test for BITPACKER16_VAR16. The stimulus includes every
// supported codeword length and repeats with a bounded BUSCLK gap between
// words, exercising the four-cycle 16-bit escape service time.
module TB_BITPACKER;
    logic clk = 0;
    logic nrst = 0;
    var16_if in_word();
    u16 packed_data;
    boolean packed_valid;
    boolean packed_frame_end;

    u16 expected_data [0:4095];
    integer expected_frame_end [0:4095];
    integer expected_wr = 0;
    integer expected_rd = 0;

    logic[63:0] ref_buffer;
    integer ref_count;

    BITPACKER16_VAR16 dut(
        .nRST(nrst),
        .var16(in_word),
        .CLK(clk),
        .packed_data(packed_data),
        .packed_frame_end(packed_frame_end),
        .packed_valid(packed_valid)
    );

    always #5 clk = ~clk;

    task automatic expect_word(input u16 data, input integer is_frame_end);
        begin
            expected_data[expected_wr] = data;
            expected_frame_end[expected_wr] = is_frame_end;
            expected_wr = expected_wr + 1;
        end
    endtask

    // Reference model. It deliberately uses the same LSB-first four-bit
    // chunk convention as the existing bitstream format and emits a padded
    // final word at frame end.
    task automatic reference_accept(
        input u16 data,
        input integer length,
        input integer is_frame_end
    );
        integer bit_index;
        integer chunk_bits;
        logic[63:0] chunk_mask;
        begin
            bit_index = 0;
            while (bit_index < length) begin
                chunk_bits = ((length - bit_index) >= 4) ? 4 : (length - bit_index);
                chunk_mask = (64'd1 << chunk_bits) - 1;
                ref_buffer = (ref_buffer << chunk_bits) |
                    ((data >> bit_index) & chunk_mask);
                ref_count = ref_count + chunk_bits;
                if (ref_count >= 16) begin
                    expect_word(
                        ref_buffer[15:0],
                        is_frame_end && (bit_index + chunk_bits == length) && (ref_count == 16)
                    );
                    ref_buffer = ref_buffer >> 16;
                    ref_count = ref_count - 16;
                end
                bit_index = bit_index + chunk_bits;
            end

            if (is_frame_end && ref_count != 0) begin
                expect_word(ref_buffer[15:0], 1);
                ref_buffer = 0;
                ref_count = 0;
            end
        end
    endtask

    task automatic send_word(
        input u16 data,
        input integer length,
        input integer is_frame_end
    );
        begin
            @(negedge clk);
            in_word.d = data;
            in_word.length = length;
            in_word.frame_end = is_frame_end;
            in_word.valid = 1;
            reference_accept(data, length, is_frame_end);

            @(negedge clk);
            in_word.valid = 0;
            in_word.frame_end = 0;

            // Leave a bounded gap before the next producer word. The current
            // CAM_PIPELINE drives this block from BUSCLK, not SYSCLK.
            repeat (7) @(negedge clk);
        end
    endtask

    always @(negedge clk) begin
        if (nrst && packed_valid) begin
            if (expected_rd == expected_wr) begin
                $error("unexpected packed word %h", packed_data);
                $finish;
            end
            if (packed_data !== expected_data[expected_rd]) begin
                $error(
                    "word %0d mismatch: got %h, expected %h",
                    expected_rd,
                    packed_data,
                    expected_data[expected_rd]
                );
                $finish;
            end
            if (packed_frame_end !== expected_frame_end[expected_rd]) begin
                $error(
                    "word %0d frame-end mismatch: got %b, expected %b",
                    expected_rd,
                    packed_frame_end,
                    expected_frame_end[expected_rd]
                );
                $finish;
            end
            expected_rd = expected_rd + 1;
        end
    end

    integer length;
    integer pass;
    initial begin
        in_word.d = 0;
        in_word.length = 0;
        in_word.valid = 0;
        in_word.frame_end = 0;
        ref_buffer = 0;
        ref_count = 0;

        repeat (3) @(negedge clk);
        nrst = 1;

        // Cover every input length. Non-frame words prove cross-word packing;
        // the final length of each pass proves both flush cases.
        for (pass = 0; pass < 3; pass = pass + 1) begin
            for (length = 1; length <= 16; length = length + 1) begin
                send_word(
                    (32'h9e37_79b9 * (length + pass * 37)) ^ (32'hd1b5_4a32 >> pass),
                    length,
                    length == 16
                );
            end
        end

        // Drain the final optional flush and check that no word was lost.
        repeat (12) @(negedge clk);
        if (expected_rd != expected_wr) begin
            $error("only consumed %0d of %0d expected packed words", expected_rd, expected_wr);
            $finish;
        end

        $display("TB_BITPACKER PASS: %0d packed words checked", expected_rd);
        $finish;
    end
endmodule
