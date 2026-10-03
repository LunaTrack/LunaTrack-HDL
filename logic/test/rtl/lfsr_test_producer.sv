// Test-only deterministic source. No compression or producer backpressure.
module LFSR_TEST_PRODUCER(
    input logic SYSCLK,
    input logic nRST,
    input logic [15:0] period_cycles,
    input logic [7:0] rate_remainder,
    input logic [7:0] rate_denominator,
    input logic stream_skew,
    input logic [15:0] frame_words0,
    input logic [15:0] frame_words1,
    input logic [15:0] frame_words2,
    input logic [21:0] burst_window_cycles,
    input logic [21:0] burst_active_cycles,
    // Finite test epochs are bounded to 255 chunks.  Continuous 300-second
    // profiles use zero (unlimited); chunk_index wraps without changing its
    // low-five-bit payload pattern.
    input logic [7:0] max_chunks,
    output packed16_t word_out,
    output logic [31:0] produced_words,
    output logic [15:0] frame_count0,
    output logic [15:0] frame_count1,
    output logic [15:0] frame_count2
);
    logic [15:0] cadence;
    logic [7:0] rate_phase;
    logic [21:0] burst_cycle;
    logic [15:0] cadence_reload_short;
    logic [15:0] cadence_reload_long;
    logic [7:0] cadence_rate_remainder;
    logic [7:0] cadence_rate_denominator;
    logic [21:0] burst_active_last;
    logic [21:0] burst_window_last;
    logic burst_window_enabled;
    logic burst_active_nonzero;
    logic burst_active;
    // The agreed 300-second profiles produce fewer than 2^30 words.  Keep
    // the public diagnostic counter 32 bits wide while narrowing the state
    // element; the documented custom-soak bound is modulo 2^30.
    logic [29:0] produced_words_count;
    // One-hot slot schedule keeps the stream grant decode local to each
    // producer lane.  Slot 3 is enabled only for the skewed four-slot
    // schedule; the balanced schedule skips its fourth grant so an
    // exhausted stream cannot hold the other lanes.
    logic [3:0] schedule;
    logic grant0, grant1, grant2;
    logic [1:0] raw_sel;
    logic [9:0] chunk_word [0:2];
    logic [7:0] chunk_index [0:2];
    logic [15:0] frame_word [0:2];
    logic [15:0] frame_count [0:2];
    logic [15:0] lfsr [0:2];
    logic [9:0] raw_chunk_word;
    logic [4:0] raw_chunk_pattern;
    logic [15:0] raw_lfsr;
    logic local_frame_end0, local_frame_end1, local_frame_end2;
    logic local_fire0, local_fire1, local_fire2;
    // Keep the test source's combinational state advance separate from the
    // writer-facing input.  The registered bundle prevents the stream-select
    // cone from reaching the AHB pending-data enables in the same cycle.
    packed16_t raw_word;
    wire [15:0] effective_period = period_cycles == 0 ? 16'd1 : period_cycles;
    wire [8:0] phase_sum = {1'b0, rate_phase} + {1'b0, cadence_rate_remainder};
    wire extra_cycle = cadence_rate_denominator != 0 &&
                       phase_sum >= {1'b0, cadence_rate_denominator};
    wire tick = nRST && burst_active && cadence == 0;
    wire slot3 = schedule[3] && stream_skew;
    wire slot0 = schedule[0];
    wire slot1 = schedule[1];
    wire slot2 = schedule[2];
    assign grant0 = slot0 || slot3;
    assign grant1 = slot1;
    assign grant2 = slot2;
    assign raw_sel = {grant2, grant1};
    assign local_fire0 = tick && grant0 &&
                         (max_chunks == 0 || chunk_index[0] < max_chunks);
    assign local_fire1 = tick && grant1 &&
                         (max_chunks == 0 || chunk_index[1] < max_chunks);
    assign local_fire2 = tick && grant2 &&
                         (max_chunks == 0 || chunk_index[2] < max_chunks);
    assign local_frame_end0 = frame_word[0] == frame_words0 - 1'b1;
    assign local_frame_end1 = frame_word[1] == frame_words1 - 1'b1;
    assign local_frame_end2 = frame_word[2] == frame_words2 - 1'b1;

    // Configuration is writable only while capture reset is held. Mirror it
    // on every stopped SYSCLK so a write made during STOP is ready before the
    // first raw tick after START. The registered burst-active flag toggles at
    // the active and window terminals; rollover takes priority when the
    // active duration equals or exceeds the window.
    always_ff @(posedge SYSCLK) begin
        if (!nRST) begin
            cadence_reload_short <= effective_period - 1'b1;
            cadence_reload_long <= effective_period;
            cadence_rate_remainder <= rate_remainder;
            cadence_rate_denominator <= rate_denominator;
            burst_active_last <= burst_active_cycles - 1'b1;
            burst_window_last <= burst_window_cycles - 1'b1;
            burst_window_enabled <= burst_window_cycles != 0;
            burst_active_nonzero <= burst_active_cycles != 0;
            burst_active <= burst_window_cycles == 0 || burst_active_cycles != 0;
        end else if (!burst_window_enabled) begin
            burst_active <= 1'b1;
        end else if (burst_cycle == burst_window_last) begin
            burst_active <= burst_active_nonzero;
        end else if (burst_active && burst_active_nonzero &&
                     burst_cycle == burst_active_last) begin
            burst_active <= 1'b0;
        end
    end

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
        // Only the payload path uses a selected-stream read.  All accepted
        // state transitions below remain lane-local, which removes the
        // binary selected-stream feedback cone from the producer enables.
        case (raw_sel)
            2'd0: begin
                raw_chunk_word = chunk_word[0];
                raw_chunk_pattern = chunk_index[0][4:0];
                raw_lfsr = lfsr[0];
            end
            2'd1: begin
                raw_chunk_word = chunk_word[1];
                raw_chunk_pattern = chunk_index[1][4:0];
                raw_lfsr = lfsr[1];
            end
            default: begin
                raw_chunk_word = chunk_word[2];
                raw_chunk_pattern = chunk_index[2][4:0];
                raw_lfsr = lfsr[2];
            end
        endcase

        raw_word = '0;
        raw_word.sel = raw_sel;
        raw_word.valid = local_fire0 || local_fire1 || local_fire2;
        raw_word.frame_end = (local_fire0 && local_frame_end0) ||
                             (local_fire1 && local_frame_end1) ||
                             (local_fire2 && local_frame_end2);
        case (raw_chunk_word)
            0: raw_word.d = 16'hD000 | {14'd0, raw_sel};
            1: raw_word.d = 16'hC000 | {11'd0, raw_chunk_pattern};
            2: raw_word.d = 16'hA000 | {9'd0, raw_sel, raw_chunk_pattern};
            default: raw_word.d = raw_lfsr;
        endcase
    end

    assign frame_count0 = frame_count[0];
    assign frame_count1 = frame_count[1];
    assign frame_count2 = frame_count[2];
    assign produced_words = {2'd0, produced_words_count};

    // Capture every raw bundle on SYSCLK without a data-dependent clock enable.
    // Capture reset clears a queued producer word before STOP drains the writer,
    // matching the existing reset-driven discard contract.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) word_out <= '0;
        else word_out <= raw_word;
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            cadence <= 0;
            rate_phase <= 0;
            burst_cycle <= 0;
            schedule <= 4'b0001;
            produced_words_count <= 0;
            for (integer stream = 0; stream < 3; stream++) begin
                chunk_word[stream] <= 0;
                chunk_index[stream] <= 0;
                frame_word[stream] <= 0;
                frame_count[stream] <= 0;
                lfsr[stream] <= seed(stream[1:0]);
            end
        end else begin
            if (burst_window_enabled) begin
                burst_cycle <= burst_cycle == burst_window_last ?
                               22'd0 : burst_cycle + 1'b1;
            end
            if (cadence != 0) cadence <= cadence - 1'b1;
            // The round robin also advances after a finite stream reaches its
            // limit, so one stream cannot prevent the others from finishing.
            if (tick) begin
                cadence <= extra_cycle ? cadence_reload_long : cadence_reload_short;
                rate_phase <= extra_cycle ?
                              phase_sum[7:0] - cadence_rate_denominator : phase_sum[7:0];
                // Balanced mode uses the first three slots and returns
                // directly after slot 2.  Skew mode visits the fourth slot
                // for its additional stream-0 grant.
                schedule <= (!stream_skew && schedule[2]) ?
                            4'b0001 : {schedule[2:0], schedule[3]};
            end
            if (raw_word.valid) begin
                produced_words_count <= produced_words_count + 1'b1;
                if (local_fire0) begin
                    if (local_frame_end0) begin
                        frame_word[0] <= 0;
                        frame_count[0] <= frame_count[0] + 1'b1;
                    end else frame_word[0] <= frame_word[0] + 1'b1;
                    if (chunk_word[0] == 699) begin
                        chunk_word[0] <= 0;
                        chunk_index[0] <= chunk_index[0] + 1'b1;
                        lfsr[0] <= seed(2'd0) ^
                            {3'd0, (chunk_index[0][4:0] + 5'd1), 8'd0};
                    end else begin
                        chunk_word[0] <= chunk_word[0] + 1'b1;
                        lfsr[0] <= next_lfsr(lfsr[0]);
                    end
                end
                if (local_fire1) begin
                    if (local_frame_end1) begin
                        frame_word[1] <= 0;
                        frame_count[1] <= frame_count[1] + 1'b1;
                    end else frame_word[1] <= frame_word[1] + 1'b1;
                    if (chunk_word[1] == 699) begin
                        chunk_word[1] <= 0;
                        chunk_index[1] <= chunk_index[1] + 1'b1;
                        lfsr[1] <= seed(2'd1) ^
                            {3'd0, (chunk_index[1][4:0] + 5'd1), 8'd0};
                    end else begin
                        chunk_word[1] <= chunk_word[1] + 1'b1;
                        lfsr[1] <= next_lfsr(lfsr[1]);
                    end
                end
                if (local_fire2) begin
                    if (local_frame_end2) begin
                        frame_word[2] <= 0;
                        frame_count[2] <= frame_count[2] + 1'b1;
                    end else frame_word[2] <= frame_word[2] + 1'b1;
                    if (chunk_word[2] == 699) begin
                        chunk_word[2] <= 0;
                        chunk_index[2] <= chunk_index[2] + 1'b1;
                        lfsr[2] <= seed(2'd2) ^
                            {3'd0, (chunk_index[2][4:0] + 5'd1), 8'd0};
                    end else begin
                        chunk_word[2] <= chunk_word[2] + 1'b1;
                        lfsr[2] <= next_lfsr(lfsr[2]);
                    end
                end
            end
        end
    end
endmodule
