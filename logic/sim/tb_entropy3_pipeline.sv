`timescale 1ns/1ps

module TB_ENTROPY3_PIPELINE;
    localparam int DEPTH = 32768;
    logic clk = 0, nrst = 0, raw_mode = 1;
    always #3.125 clk = !clk;
    res_t residual;
    var16_t rice_word, raw_word, pack_input;
    packed16_t packed_out;
    assign pack_input = raw_mode ? raw_word : rice_word;
    RICE3_PIPELINE rice(.nrst(nrst), .clk(clk), .residual(residual), .codeword(rice_word));
    BITPACKER3_PIPELINE packer(.nrst(nrst), .clk(clk), .codeword(pack_input), .packed_out(packed_out));

    logic [63:0] ref_buffer[3];
    integer ref_count[3];
    u16 expected_data[0:3*DEPTH-1];
    boolean expected_end[0:3*DEPTH-1];
    integer wr[3], rd[3], frames[3];
    var16_t rice_expected0, rice_expected1;
    integer rice_checked = 0, packed_checked = 0;
    integer max_pending = 0;
    boolean fixture_mode = 0;
    logic [21:0] fixture_codes[0:3*50176-1];
    logic [16:0] fixture_words[0:3*DEPTH-1];
    integer fixture_counts[0:2];
    reg [2047:0] fixture_dir;

    function automatic var16_t reference_rice(input res_t value);
        integer signed_q, zigzag, quotient;
        var16_t result;
        signed_q = int'($signed(value.res_q));
        zigzag = signed_q >= 0 ? 2 * signed_q : -2 * signed_q - 1;
        quotient = zigzag / (1 << consts::K);
        result.valid = value.valid;
        result.sel = value.sel;
        result.frame_end = value.frame_end;
        if (quotient < 16 - consts::SQ_SIZE) begin
            result.d = u16'((1 << consts::K) + zigzag % (1 << consts::K));
            result.length = size16'(quotient + 1 + consts::K);
        end else begin
            result.d = u16'(zigzag);
            result.length = 16;
        end
        return result;
    endfunction

    task automatic expect_word(input integer cam, input u16 d, input boolean end_frame);
        if (wr[cam] >= DEPTH) $fatal(1, "Reference queue overflow");
        expected_data[cam * DEPTH + wr[cam]] = d;
        expected_end[cam * DEPTH + wr[cam]] = end_frame;
        wr[cam] = wr[cam] + 1;
    endtask

    // Existing wire-format oracle: consume low nibbles in order; emit low 16
    // bits at each crossing and keep the high bits, then flush without shifting.
    task automatic reference_accept(input var16_t value);
        integer cam, bit_index, n;
        logic [63:0] mask;
        cam = int'(value.sel);
        bit_index = 0;
        while (bit_index < value.length) begin
            n = value.length - bit_index >= 4 ? 4 : value.length - bit_index;
            mask = (64'd1 << n) - 1;
            ref_buffer[cam] = (ref_buffer[cam] << n) | ((value.d >> bit_index) & mask);
            ref_count[cam] = ref_count[cam] + n;
            if (ref_count[cam] >= 16) begin
                expect_word(cam, ref_buffer[cam][15:0],
                            value.frame_end && bit_index + n == value.length && ref_count[cam] == 16);
                ref_buffer[cam] = ref_buffer[cam] >> 16;
                ref_count[cam] = ref_count[cam] - 16;
            end
            bit_index = bit_index + n;
        end
        if (value.frame_end && ref_count[cam] != 0) begin
            expect_word(cam, ref_buffer[cam][15:0], 1);
            ref_buffer[cam] = 0;
            ref_count[cam] = 0;
        end
    endtask

    always @(posedge clk) begin
        if (!nrst) begin
            rice_expected0.valid = 0;
            rice_expected1.valid = 0;
            for (int cam = 0; cam < 3; cam++) begin
                ref_buffer[cam] = 0; ref_count[cam] = 0;
                wr[cam] = 0; rd[cam] = 0; frames[cam] = 0;
            end
        end else begin
            rice_expected1 = rice_expected0;
            rice_expected0 = reference_rice(residual);
            if (pack_input.valid) reference_accept(pack_input);
        end
        #0.1;
        if (rice_word.valid !== rice_expected1.valid) $fatal(1, "Rice valid latency mismatch");
        if (rice_expected1.valid) begin
            if (rice_word !== rice_expected1) $fatal(1, "Rice codeword/length/tag mismatch");
            rice_checked = rice_checked + 1;
        end
        if (nrst && packed_out.valid) begin
            if (packed_out.sel >= 3) $fatal(1, "Invalid output camera ID");
            if (rd[packed_out.sel] == wr[packed_out.sel]) $fatal(1, "Unexpected packed output");
            if (packed_out.d !== expected_data[int'(packed_out.sel) * DEPTH + rd[packed_out.sel]] ||
                packed_out.frame_end !== expected_end[int'(packed_out.sel) * DEPTH + rd[packed_out.sel]])
                $fatal(1, "Packed camera %d word %d mismatch: got %h/%b expected %h/%b",
                       packed_out.sel, rd[packed_out.sel], packed_out.d, packed_out.frame_end,
                       expected_data[int'(packed_out.sel) * DEPTH + rd[packed_out.sel]],
                       expected_end[int'(packed_out.sel) * DEPTH + rd[packed_out.sel]]);
            if (fixture_mode && {packed_out.frame_end, packed_out.d} !==
                fixture_words[int'(packed_out.sel) * DEPTH + rd[packed_out.sel]])
                $fatal(1, "Stored image fixture mismatch for camera %d word %d", packed_out.sel, rd[packed_out.sel]);
            rd[packed_out.sel] = rd[packed_out.sel] + 1;
            if (packed_out.frame_end) frames[packed_out.sel] = frames[packed_out.sel] + 1;
            packed_checked = packed_checked + 1;
        end
        if (nrst) begin
            for (int cam = 0; cam < 3; cam++)
                if (wr[cam] - rd[cam] > max_pending) max_pending = wr[cam] - rd[cam];
        end
    end

    task automatic drain;
        @(negedge clk);
        raw_word.valid = 0;
        residual.valid = 0;
        repeat (18) @(negedge clk);
        for (int cam = 0; cam < 3; cam++)
            if (rd[cam] != wr[cam]) $fatal(1, "Lost output for camera %d: %d/%d", cam, rd[cam], wr[cam]);
    endtask

    // Three consecutive inputs, then a gap: 11/12 clocks models 160/14 MHz.
    // Rotate the arrival order to exercise the shortest per-camera gaps too.
    task automatic raw_burst(input u16 d, input integer length, input boolean end_frame,
                             input integer period, input integer rotation);
        integer cam;
        for (int n = 0; n < 3; n++) begin
            @(negedge clk);
            cam = (n + rotation) % 3;
            raw_word.d = d ^ u16'(cam * 16'h1357);
            raw_word.length = size16'(length);
            raw_word.valid = 1;
            raw_word.frame_end = end_frame;
            raw_word.sel = u2'(cam);
        end
        @(negedge clk); raw_word.valid = 0;
        repeat (period - 4) @(negedge clk);
    endtask

    task automatic rice_burst(input integer q0, q1, q2, input boolean end_frame,
                              input integer period, input integer rotation);
        integer cam;
        for (int n = 0; n < 3; n++) begin
            @(negedge clk);
            cam = (n + rotation) % 3;
            residual.res_q = squant'(cam == 0 ? q0 : (cam == 1 ? q1 : q2));
            residual.valid = 1;
            residual.frame_end = end_frame;
            residual.sel = u2'(cam);
        end
        @(negedge clk); residual.valid = 0;
        repeat (period - 4) @(negedge clk);
    endtask

    integer seed = 32'h3ca03160, ignored;
    integer min_q, max_q;
    initial begin
        residual = '0; raw_word = '0;
        repeat (3) @(negedge clk); nrst = 1;
        // Every codeword length at every starting bit count, including both
        // frame-end paths and word crossings in either append stage.
        for (int count = 0; count < 16; count++) begin
            for (int length = 1; length <= 16; length++) begin
                if (count != 0) raw_burst(16'hd79b, count, 0, 11, count % 3);
                raw_burst(16'h963e, length, 1, 11, length % 3);
            end
        end
        drain();
        // Reset with unfinished mailboxes/append operations in flight.
        raw_burst(16'hcafe, 16, 0, 4, 0);
        @(negedge clk); nrst = 0; raw_word.valid = 0;
        repeat (3) @(negedge clk); nrst = 1; raw_mode = 0;
        min_q = -(1 << (consts::SQ_SIZE - 1));
        max_q = (1 << (consts::SQ_SIZE - 1)) - 1;
        // Exhaustive residual domain, with independent zig-zag/Rice oracle.
        for (int q = min_q; q <= max_q; q++)
            rice_burst(q, max_q - (q - min_q), q, q % 13 == 0 || q == max_q, 11, (q - min_q) % 3);
        drain();
        // Sustained worst-case escapes at maximum camera rate; phase and frame
        // endings move through all three fixed issue slots.
        for (int pixel = 0; pixel < 6000; pixel++)
            rice_burst(min_q, max_q, min_q, pixel % 97 == 96 || pixel == 5999,
                       11 + (pixel % 7 >= 4), pixel % 3);
        drain();
        ignored = $urandom(seed);
        for (int pixel = 0; pixel < 3000; pixel++)
            rice_burst($urandom_range(0, max_q - min_q) + min_q,
                       $urandom_range(0, max_q - min_q) + min_q,
                       $urandom_range(0, max_q - min_q) + min_q,
                       pixel % 29 == 28 || pixel == 2999, 11 + (pixel % 7 >= 4), pixel % 3);
        drain();

        if ($value$plusargs("FIXTURE_DIR=%s", fixture_dir)) begin
            @(negedge clk); nrst = 0; raw_mode = 1;
            repeat (3) @(negedge clk); nrst = 1;
            $readmemh({fixture_dir, "/codes.hex"}, fixture_codes);
            $readmemh({fixture_dir, "/packed.hex"}, fixture_words);
            $readmemh({fixture_dir, "/counts.hex"}, fixture_counts);
            fixture_mode = 1;
            for (int pixel = 0; pixel < 50176; pixel++) begin
                for (int cam = 0; cam < 3; cam++) begin
                    @(negedge clk);
                    raw_word.d = fixture_codes[pixel * 3 + cam][21:6];
                    raw_word.length = fixture_codes[pixel * 3 + cam][5:1];
                    raw_word.frame_end = fixture_codes[pixel * 3 + cam][0];
                    raw_word.sel = u2'(cam);
                    raw_word.valid = 1;
                end
                @(negedge clk); raw_word.valid = 0;
                repeat (7 + (pixel % 7 >= 4)) @(negedge clk);
            end
            drain();
            for (int cam = 0; cam < 3; cam++)
                if (rd[cam] != fixture_counts[cam] || frames[cam] != 1)
                    $fatal(1, "Image fixture count/frame mismatch for camera %d", cam);
            $display("IMAGE STREAM PASS: %0d / %0d / %0d words match stored fixtures exactly", rd[0], rd[1], rd[2]);
        end
        $display("PASS TB_ENTROPY3_PIPELINE: %0d Rice codes, %0d packed words; max pending output %0d",
                 rice_checked, packed_checked, max_pending);
        $finish;
    end
endmodule
