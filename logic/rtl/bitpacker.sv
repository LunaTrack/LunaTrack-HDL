// Packs the LSB-first, variable-length Rice words in var16 into 16-bit words.
//
// There is deliberately no variable barrel shifter in this block. RICE_VAR16
// emits lengths 3..10 or the 16-bit escape. The first nibble is consumed in
// the acceptance cycle, so a 16-bit word takes four SYSCLK cycles total.
// A frame-only flush consumes one extra cycle, but there is no following pixel
// to lose at a frame boundary. The packer itself therefore has ample margin
// at the selected 96 MHz SYSCLK; the end-to-end DPCM limit is measured below.
module BITPACKER16_VAR16(
    input logic nRST,

    var16_if var16,

    input logic CLK,

    output u16 packed_data,
    output boolean packed_frame_end,
    output boolean packed_valid
);
    // buffer contains 0..15 valid bits. cnt_oh has exactly one asserted bit:
    // bit N means the buffer currently contains N bits.  This intentionally
    // avoids a cnt + 4 carry chain in the nibble-rate critical path.
    typedef logic[18:0] buf_t;

    buf_t buffer;
    logic[15:0] cnt_oh;

    u16 input_shift;
    logic[2:0] nibbles_left; // 0..4
    logic[1:0] tail_bits;    // 0..3
    boolean input_frame_end;

    // One-hot work flags avoid a state decoder on the datapath controls.
    boolean run_nibble;
    boolean run_tail;
    boolean run_flush;

    // Register the output boundary explicitly. The FIFO is shared by all
    // three cameras, so this decouples packing control from its write route.
    u16 emit_data;
    boolean emit_valid;
    boolean emit_frame_end;

    // These are already registered at the emit boundary. Exposing them
    // directly avoids a redundant second output register bank and removes a
    // long emit_data -> packed_data timing path in the 2K fabric.
    assign packed_data = emit_data;
    assign packed_valid = emit_valid;
    assign packed_frame_end = emit_frame_end;

    // All shifts below are compile-time constants. These are wires rather
    // than a shared variable shift operation, so Yosys maps each as wiring.
    buf_t nibble_buffer;
    buf_t first_nibble_buffer;
    buf_t tail1_buffer;
    buf_t tail2_buffer;
    buf_t tail3_buffer;

    assign nibble_buffer = (buffer << 4) | input_shift[3:0];
    assign first_nibble_buffer = (buffer << 4) | var16.d[3:0];
    assign tail1_buffer = (buffer << 1) | input_shift[0];
    assign tail2_buffer = (buffer << 2) | input_shift[1:0];
    assign tail3_buffer = (buffer << 3) | input_shift[2:0];

    always_ff @(posedge CLK or negedge nRST) begin
        if (!nRST) begin
            emit_data <= 0;
            emit_valid <= 0;
            emit_frame_end <= 0;
            buffer <= 0;
            cnt_oh <= 16'b0000_0000_0000_0001;
            input_shift <= 0;
            nibbles_left <= 0;
            tail_bits <= 0;
            input_frame_end <= 0;
            run_nibble <= 0;
            run_tail <= 0;
            run_flush <= 0;
        end else begin
            emit_valid <= 0;
            emit_frame_end <= 0;

            if (run_nibble) begin
                // Append four bits and emit when the old count was 12..15.
                if (|cnt_oh[15:12]) begin
                    emit_data <= nibble_buffer[15:0];
                    emit_valid <= 1;
                    buffer <= nibble_buffer[18:16];
                end else begin
                    buffer <= nibble_buffer;
                end
                // Count advances by four modulo 16 in either case.
                cnt_oh <= {cnt_oh[11:0], cnt_oh[15:12]};
                input_shift <= input_shift >> 4;

                if (nibbles_left == 1) begin
                    run_nibble <= 0;

                    if (tail_bits != 0) begin
                        run_tail <= 1;
                    end else if (input_frame_end) begin
                        // count == 12 is the only case in which this final
                        // nibble emitted a word and left no buffered bits.
                        if (cnt_oh[12]) begin
                            emit_frame_end <= 1;
                        end else begin
                            run_flush <= 1;
                        end
                    end
                end else begin
                    nibbles_left <= nibbles_left - 1;
                end

            end else if (run_tail) begin
                // tail_bits is non-zero whenever run_tail is asserted.
                // Each branch has only constant shifts and constant add/sub.
                case (tail_bits)
                    2'd1: begin
                        if (cnt_oh[15]) begin
                            emit_data <= tail1_buffer[15:0];
                            emit_valid <= 1;
                            buffer <= tail1_buffer[18:16];
                        end else begin
                            buffer <= tail1_buffer;
                        end
                        cnt_oh <= {cnt_oh[14:0], cnt_oh[15]};

                        if (input_frame_end) begin
                            if (cnt_oh[15])
                                emit_frame_end <= 1;
                            else
                                run_flush <= 1;
                        end
                    end

                    2'd2: begin
                        if (|cnt_oh[15:14]) begin
                            emit_data <= tail2_buffer[15:0];
                            emit_valid <= 1;
                            buffer <= tail2_buffer[18:16];
                        end else begin
                            buffer <= tail2_buffer;
                        end
                        cnt_oh <= {cnt_oh[13:0], cnt_oh[15:14]};

                        if (input_frame_end) begin
                            if (cnt_oh[14])
                                emit_frame_end <= 1;
                            else
                                run_flush <= 1;
                        end
                    end

                    default: begin // tail_bits == 3
                        if (|cnt_oh[15:13]) begin
                            emit_data <= tail3_buffer[15:0];
                            emit_valid <= 1;
                            buffer <= tail3_buffer[18:16];
                        end else begin
                            buffer <= tail3_buffer;
                        end
                        cnt_oh <= {cnt_oh[12:0], cnt_oh[15:13]};

                        if (input_frame_end) begin
                            if (cnt_oh[13])
                                emit_frame_end <= 1;
                            else
                                run_flush <= 1;
                        end
                    end
                endcase

                run_tail <= 0;

            end else if (run_flush) begin
                // A frame ends on a 16-bit boundary only when the previous
                // final append asserted emit_frame_end. All other endings
                // need one padded output word.
                emit_data <= buffer[15:0];
                emit_valid <= 1;
                emit_frame_end <= 1;
                buffer <= 0;
                cnt_oh <= 16'b0000_0000_0000_0001;
                run_flush <= 0;

            end else if (var16.valid) begin
                // RICE_VAR16 never produces length zero. Keeping this check
                // makes a malformed producer visible in simulation instead of
                // silently making the bitpacker busy forever.
                assert (var16.length != 0)
                    else $error("BITPACKER16_VAR16 received a zero-length word");

                tail_bits <= var16.length[1:0];
                input_frame_end <= var16.frame_end;
                input_shift <= var16.d;

                if (var16.length >= 4) begin
                    // Consume the first nibble in the acceptance cycle.
                    if (|cnt_oh[15:12]) begin
                        emit_data <= first_nibble_buffer[15:0];
                        emit_valid <= 1;
                        buffer <= first_nibble_buffer[18:16];
                    end else begin
                        buffer <= first_nibble_buffer;
                    end
                    cnt_oh <= {cnt_oh[11:0], cnt_oh[15:12]};
                    input_shift <= var16.d >> 4;

                    if (var16.length[4:2] == 1) begin
                        if (var16.length[1:0] != 0)
                            run_tail <= 1;
                        else if (var16.frame_end) begin
                            if (cnt_oh[12]) emit_frame_end <= 1;
                            else run_flush <= 1;
                        end
                    end else begin
                        nibbles_left <= var16.length[4:2] - 1;
                        run_nibble <= 1;
                    end
                end else begin
                    run_tail <= 1;
                end
            end
        end
    end
endmodule
