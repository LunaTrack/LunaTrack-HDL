// Test-only deterministic source. No compression or producer backpressure.
module LFSR_TEST_PRODUCER(
    input logic SYSCLK,
    input logic nRST,
    input logic [15:0] period_cycles,
    input logic [15:0] rate_remainder,
    input logic [15:0] rate_denominator,
    input logic stream_skew,
    input logic [15:0] frame_words0,
    input logic [15:0] frame_words1,
    input logic [15:0] frame_words2,
    input logic [21:0] burst_window_cycles,
    input logic [21:0] burst_active_cycles,
    // Finite test epochs are bounded to 65535 chunks.  Continuous 300-second
    // profiles use zero (unlimited); chunk_index wraps without changing its
    // low-five-bit payload pattern.
    input logic [15:0] max_chunks,
    output packed16_t word_out,
    output logic [31:0] produced_words,
    output logic [15:0] frame_count0,
    output logic [15:0] frame_count1,
    output logic [15:0] frame_count2
);
    logic [15:0] cadence;
    logic [15:0] rate_phase;
    logic [21:0] burst_cycle;
    // The agreed 300-second profiles produce fewer than 2^30 words.  Keep
    // the public diagnostic counter 32 bits wide while narrowing the state
    // element; the documented custom-soak bound is modulo 2^30.
    logic [29:0] produced_words_count;
    logic [1:0] turn;
    logic [1:0] selected_stream;
    logic [9:0] chunk_word [0:2];
    logic [15:0] chunk_index [0:2];
    logic [15:0] frame_word [0:2];
    logic [15:0] frame_count [0:2];
    logic [15:0] lfsr [0:2];
    logic [15:0] selected_frame_words;
    wire burst_active = burst_window_cycles == 0 ||
                        burst_cycle < burst_active_cycles;
    wire [16:0] phase_sum = {1'b0, rate_phase} + {1'b0, rate_remainder};
    wire extra_cycle = rate_denominator != 0 && phase_sum >= {1'b0, rate_denominator};

    function automatic logic [15:0] seed(input logic [1:0] stream);
        case (stream)
            0: seed = 16'h1D0F;
            1: seed = 16'h2A5B;
            default: seed = 16'h5A31;
        endcase
    endfunction

    function automatic logic [15:0] next_lfsr(input logic [15:0] value);
        next_lfsr = {value[14:0], value[15] ^ value[13] ^ value[12] ^ value[10]};
    endfunction

    always_comb begin
        selected_stream = turn == 3 ? 2'd0 : turn;
        case (selected_stream)
            0: selected_frame_words = frame_words0;
            1: selected_frame_words = frame_words1;
            default: selected_frame_words = frame_words2;
        endcase
        word_out = '0;
        word_out.sel = selected_stream;
        word_out.valid = nRST && burst_active && cadence == 0 &&
                         (max_chunks == 0 || chunk_index[selected_stream] < max_chunks);
        case (chunk_word[selected_stream])
            0: word_out.d = 16'hD000 | {14'd0, selected_stream};
            1: word_out.d = 16'hC000 | {11'd0, chunk_index[selected_stream][4:0]};
            2: word_out.d = 16'hA000 | {9'd0, selected_stream, chunk_index[selected_stream][4:0]};
            default: word_out.d = lfsr[selected_stream];
        endcase
        word_out.frame_end = word_out.valid &&
                             frame_word[selected_stream] == selected_frame_words - 1'b1;
    end

    assign frame_count0 = frame_count[0];
    assign frame_count1 = frame_count[1];
    assign frame_count2 = frame_count[2];
    assign produced_words = {2'd0, produced_words_count};

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            cadence <= 0;
            rate_phase <= 0;
            burst_cycle <= 0;
            turn <= 0;
            produced_words_count <= 0;
            for (integer stream = 0; stream < 3; stream++) begin
                chunk_word[stream] <= 0;
                chunk_index[stream] <= 0;
                frame_word[stream] <= 0;
                frame_count[stream] <= 0;
                lfsr[stream] <= seed(stream[1:0]);
            end
        end else begin
            if (burst_window_cycles != 0) begin
                burst_cycle <= burst_cycle == burst_window_cycles - 1 ?
                               32'd0 : burst_cycle + 1'b1;
            end
            if (cadence != 0) cadence <= cadence - 1'b1;
            // The round robin also advances after a finite stream reaches its
            // limit, so one stream cannot prevent the others from finishing.
            if (burst_active && cadence == 0) begin
                cadence <= (period_cycles == 0 ? 16'd1 : period_cycles) -
                           1'b1 + {15'd0, extra_cycle};
                rate_phase <= extra_cycle ?
                              phase_sum[15:0] - rate_denominator : phase_sum[15:0];
                turn <= turn == (stream_skew ? 2'd3 : 2'd2) ? 2'd0 : turn + 1'b1;
            end
            if (word_out.valid) begin
                produced_words_count <= produced_words_count + 1'b1;
                if (word_out.frame_end) begin
                    frame_word[selected_stream] <= 0;
                    frame_count[selected_stream] <= frame_count[selected_stream] + 1'b1;
                end else begin
                    frame_word[selected_stream] <= frame_word[selected_stream] + 1'b1;
                end
                if (chunk_word[selected_stream] == 699) begin
                    chunk_word[selected_stream] <= 0;
                    chunk_index[selected_stream] <= chunk_index[selected_stream] + 1'b1;
                    lfsr[selected_stream] <= seed(selected_stream) ^
                        {3'd0, (chunk_index[selected_stream][4:0] + 5'd1), 8'd0};
                end else begin
                    chunk_word[selected_stream] <= chunk_word[selected_stream] + 1'b1;
                    lfsr[selected_stream] <= next_lfsr(lfsr[selected_stream]);
                end
            end
        end
    end
endmodule
