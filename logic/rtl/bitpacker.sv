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

// Shared serialized Rice/bit-packing controller. One active codeword and one
// nibble append datapath are shared; each stream retains only its bit buffer,
// flush state, and output holding register.
module SHARED_RICE_PACKER3_SERIAL(
    input logic nRST,
    input logic CLK,
    input sqsize residual_data[3],
    input boolean residual_valid[3],
    input boolean residual_frame_end[3],
    output boolean residual_ready[3],
    output u16 packed_data[3],
    output boolean packed_valid[3],
    output boolean packed_frame_end[3],
    input boolean packed_ready[3]
);
    logic [18:0] buffer[3];
    logic [4:0] bit_count[3];
    boolean flush_pending[3];
    u16 held_data[3];
    boolean held_valid[3], held_end[3];
    boolean active, active_end;
    logic [1:0] active_channel, round_robin, service_channel;
    u16 active_code;
    logic [4:0] active_bits;
    boolean service_valid, service_input, service_flush;
    u16 service_code;
    logic [4:0] service_length, remaining_bits;
    boolean service_frame_end;
    logic [2:0] chunk_bits;
    logic [18:0] next_buffer;
    logic [4:0] next_count;
    boolean emits_word, final_chunk;
    u16 emitted_word;

    // The Rice encoder is a separate combinational stage.  The packer owns
    // scheduling and stream-local bit buffers; this interface carries only
    // the currently selected work item.
    rice_work_if rice_work();
    rice_code_if rice_code();

    assign rice_work.valid = service_input;
    assign rice_work.stream_id = service_channel;
    assign rice_work.residual = residual_data[service_channel];
    assign rice_work.frame_end = residual_frame_end[service_channel];

    RICE_ENCODE_STAGE rice_stage(
        .input_work(rice_work),
        .output_code(rice_code)
    );

    assign packed_data = held_data;
    assign packed_valid = held_valid;
    assign packed_frame_end = held_end;

    always_comb begin
        residual_ready = '{default: 0};
        service_valid = 0;
        service_input = 0;
        service_flush = 0;
        service_channel = round_robin;

        if (active) begin
            if (!held_valid[active_channel]) begin
                service_valid = 1;
                service_channel = active_channel;
            end
        end else begin
            case (round_robin)
                0: begin
                    if (flush_pending[0] && !held_valid[0]) begin service_valid=1; service_flush=1; service_channel=0; end
                    else if (residual_valid[0] && !held_valid[0]) begin service_valid=1; service_input=1; service_channel=0; end
                    else if (flush_pending[1] && !held_valid[1]) begin service_valid=1; service_flush=1; service_channel=1; end
                    else if (residual_valid[1] && !held_valid[1]) begin service_valid=1; service_input=1; service_channel=1; end
                    else if (flush_pending[2] && !held_valid[2]) begin service_valid=1; service_flush=1; service_channel=2; end
                    else if (residual_valid[2] && !held_valid[2]) begin service_valid=1; service_input=1; service_channel=2; end
                end
                1: begin
                    if (flush_pending[1] && !held_valid[1]) begin service_valid=1; service_flush=1; service_channel=1; end
                    else if (residual_valid[1] && !held_valid[1]) begin service_valid=1; service_input=1; service_channel=1; end
                    else if (flush_pending[2] && !held_valid[2]) begin service_valid=1; service_flush=1; service_channel=2; end
                    else if (residual_valid[2] && !held_valid[2]) begin service_valid=1; service_input=1; service_channel=2; end
                    else if (flush_pending[0] && !held_valid[0]) begin service_valid=1; service_flush=1; service_channel=0; end
                    else if (residual_valid[0] && !held_valid[0]) begin service_valid=1; service_input=1; service_channel=0; end
                end
                default: begin
                    if (flush_pending[2] && !held_valid[2]) begin service_valid=1; service_flush=1; service_channel=2; end
                    else if (residual_valid[2] && !held_valid[2]) begin service_valid=1; service_input=1; service_channel=2; end
                    else if (flush_pending[0] && !held_valid[0]) begin service_valid=1; service_flush=1; service_channel=0; end
                    else if (residual_valid[0] && !held_valid[0]) begin service_valid=1; service_input=1; service_channel=0; end
                    else if (flush_pending[1] && !held_valid[1]) begin service_valid=1; service_flush=1; service_channel=1; end
                    else if (residual_valid[1] && !held_valid[1]) begin service_valid=1; service_input=1; service_channel=1; end
                end
            endcase
        end

        if (service_input) residual_ready[service_channel] = 1;
        service_code = active ? active_code : 0;
        service_length = active ? active_bits : 0;
        service_frame_end = active ? active_end : 0;
        if (service_input) begin
            service_code = rice_code.bits;
            service_length = rice_code.length;
            service_frame_end = rice_code.frame_end;
        end
        chunk_bits = (service_length >= 4) ? 4 : service_length;
        next_buffer = (buffer[service_channel] << chunk_bits) |
                      (service_code & ((16'd1 << chunk_bits) - 1'b1));
        next_count = bit_count[service_channel] + chunk_bits;
        emits_word = next_count >= 16;
        emitted_word = next_buffer[15:0];
        if (emits_word) begin
            next_buffer = next_buffer >> 16;
            next_count = next_count - 16;
        end
        final_chunk = service_length == chunk_bits;
    end

    always_ff @(posedge CLK or negedge nRST) begin
        if (!nRST) begin
            buffer <= '{default: 0};
            bit_count <= '{default: 0};
            flush_pending <= '{default: 0};
            held_data <= '{default: 0};
            held_valid <= '{default: 0};
            held_end <= '{default: 0};
            active <= 0;
            active_channel <= 0;
            active_code <= 0;
            active_bits <= 0;
            active_end <= 0;
            round_robin <= 0;
        end else begin
            for (integer i = 0; i < 3; i = i + 1)
                if (held_valid[i] && packed_ready[i]) held_valid[i] <= 0;
            if (service_valid) begin
                round_robin <= (service_channel == 2) ? 0 : service_channel + 1'b1;
                if (service_flush) begin
                    held_data[service_channel] <= buffer[service_channel][15:0];
                    held_valid[service_channel] <= 1;
                    held_end[service_channel] <= 1;
                    buffer[service_channel] <= 0;
                    bit_count[service_channel] <= 0;
                    flush_pending[service_channel] <= 0;
                end else begin
                    buffer[service_channel] <= next_buffer;
                    bit_count[service_channel] <= next_count;
                    if (emits_word) begin
                        held_data[service_channel] <= emitted_word;
                        held_valid[service_channel] <= 1;
                        held_end[service_channel] <= 0;
                    end
                    if (final_chunk) begin
                        active <= 0;
                        if (service_frame_end) begin
                            if (emits_word && next_count == 0) begin
                                held_end[service_channel] <= 1;
                                buffer[service_channel] <= 0;
                                bit_count[service_channel] <= 0;
                            end else if (emits_word) begin
                                flush_pending[service_channel] <= 1;
                            end else begin
                                held_data[service_channel] <= next_buffer[15:0];
                                held_valid[service_channel] <= 1;
                                held_end[service_channel] <= 1;
                                buffer[service_channel] <= 0;
                                bit_count[service_channel] <= 0;
                            end
                        end
                    end else begin
                        active <= 1;
                        active_channel <= service_channel;
                        active_code <= service_code >> chunk_bits;
                        active_bits <= service_length - chunk_bits;
                        active_end <= service_frame_end;
                    end
                end
            end
        end
    end
endmodule
