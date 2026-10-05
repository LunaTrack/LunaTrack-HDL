// Headless-only fixed-period camera-like source.
// The producer emits one tagged halfword every period_cycles SYSCLKs. The
// source has no RAM, rate accumulator, burst controller, or backpressure path.
module SIMPLE_TEST_PRODUCER(
    input logic SYSCLK,
    input logic nRST,
    input logic [15:0] period_cycles,
    input logic stream_skew,
    input logic [7:0] max_chunks,
    input logic [15:0] frame_last0,
    input logic [15:0] frame_last1,
    input logic [15:0] frame_last2,
    output packed16_t word_out
);
    logic [15:0] countdown;
    logic timer_armed;
    logic emit_due;
    logic [1:0] schedule_slot;
    wire [1:0] scheduled_stream = schedule_slot == 2'd3 ? 2'd0 : schedule_slot;

    logic [9:0] chunk_position [0:2];
    logic [7:0] chunk_index [0:2];
    logic [15:0] frame_position [0:2];
    logic [2:0] stream_done;

    // These registered lane controls settle during the N-cycle idle interval.
    logic [2:0] lane_eligible;
    logic [2:0] lane_chunk_terminal;
    logic [2:0] lane_frame_terminal;
    logic [2:0] lane_finite_terminal;
    logic [2:0] lane_position0;
    logic [2:0] lane_position1;
    logic [2:0] lane_position2;
    logic [7:0] max_last_chunk;
    logic finite_enabled;

    // Request capture stage. These fields are independent of the later
    // payload decode and output register.
    logic request_valid;
    logic [1:0] request_stream;
    logic [9:0] request_position;
    logic [7:0] request_chunk;
    logic request_frame_end;
    logic [2:0] request_marker_flags;

    // Payload decode stage and public output stage.
    logic decoded_valid;
    packed16_t decoded_word;

    function automatic logic [15:0] payload_word(
        input logic [1:0] stream,
        input logic [7:0] chunk,
        input logic [9:0] position,
        input logic [2:0] marker_flags
    );
        logic [15:0] seed_value;
        logic [4:0] pattern_value;
        begin
            pattern_value = chunk[4:0];
            case (stream)
                2'd0: seed_value = 16'h1D0F;
                2'd1: seed_value = 16'h2A5B;
                default: seed_value = 16'h5A31;
            endcase

            if (marker_flags[0])
                payload_word = 16'hD000 | {14'd0, stream};
            else if (marker_flags[1])
                payload_word = 16'hC000 | {11'd0, pattern_value};
            else if (marker_flags[2])
                payload_word = 16'hA000 | {9'd0, stream, pattern_value};
            else
                payload_word = seed_value ^
                               {3'd0, pattern_value, 8'd0} ^
                               {6'd0, position};
        end
    endfunction

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            lane_eligible <= 3'b000;
            lane_chunk_terminal <= 3'b000;
            lane_frame_terminal <= 3'b000;
            lane_finite_terminal <= 3'b000;
            lane_position0 <= 3'b000;
            lane_position1 <= 3'b000;
            lane_position2 <= 3'b000;
            max_last_chunk <= 8'd0;
            finite_enabled <= 1'b0;
        end else begin
            max_last_chunk <= max_chunks - 8'd1;
            finite_enabled <= max_chunks != 8'd0;

            lane_eligible[0] <=
                scheduled_stream == 2'd0 && !stream_done[0];
            lane_eligible[1] <=
                scheduled_stream == 2'd1 && !stream_done[1];
            lane_eligible[2] <=
                scheduled_stream == 2'd2 && !stream_done[2];

            lane_chunk_terminal[0] <= chunk_position[0] == 10'd699;
            lane_chunk_terminal[1] <= chunk_position[1] == 10'd699;
            lane_chunk_terminal[2] <= chunk_position[2] == 10'd699;

            lane_frame_terminal[0] <= frame_position[0] == frame_last0;
            lane_frame_terminal[1] <= frame_position[1] == frame_last1;
            lane_frame_terminal[2] <= frame_position[2] == frame_last2;

            lane_finite_terminal[0] <=
                finite_enabled && chunk_index[0] == max_last_chunk;
            lane_finite_terminal[1] <=
                finite_enabled && chunk_index[1] == max_last_chunk;
            lane_finite_terminal[2] <=
                finite_enabled && chunk_index[2] == max_last_chunk;

            lane_position0[0] <= chunk_position[0] == 10'd0;
            lane_position0[1] <= chunk_position[1] == 10'd0;
            lane_position0[2] <= chunk_position[2] == 10'd0;
            lane_position1[0] <= chunk_position[0] == 10'd1;
            lane_position1[1] <= chunk_position[1] == 10'd1;
            lane_position1[2] <= chunk_position[2] == 10'd1;
            lane_position2[0] <= chunk_position[0] == 10'd2;
            lane_position2[1] <= chunk_position[1] == 10'd2;
            lane_position2[2] <= chunk_position[2] == 10'd2;
        end
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            countdown <= 16'd0;
            timer_armed <= 1'b0;
            emit_due <= 1'b0;
        end else if (!timer_armed) begin
            // The first active edge samples the final stopped-state period.
            // Request capture remains at active edge N, followed by output
            // publication at N+2 and subsequent outputs N cycles apart.
            timer_armed <= 1'b1;
            countdown <= period_cycles - 16'd2;
            emit_due <= 1'b0;
        end else if (emit_due) begin
            countdown <= period_cycles - 16'd1;
            emit_due <= 1'b0;
        end else begin
            countdown <= countdown - 16'd1;
            emit_due <= countdown == 16'd1;
        end
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            schedule_slot <= 2'd0;
            stream_done <= 3'b000;
            request_valid <= 1'b0;
            request_stream <= 2'd0;
            request_position <= 10'd0;
            request_chunk <= 8'd0;
            request_frame_end <= 1'b0;
            request_marker_flags <= 3'b000;
            for (integer stream = 0; stream < 3; stream++) begin
                chunk_position[stream] <= 10'd0;
                chunk_index[stream] <= 8'd0;
                frame_position[stream] <= 16'd0;
            end
        end else begin
            request_valid <= 1'b0;

            if (emit_due) begin
                // Registered lane predicates are stable through the idle
                // interval, so each stream updates from its own enable.
                request_valid <= lane_eligible[0] |
                                 lane_eligible[1] |
                                 lane_eligible[2];
                request_stream <= {lane_eligible[2], lane_eligible[1]};
                request_position <=
                    ({10{lane_eligible[0]}} & chunk_position[0]) |
                    ({10{lane_eligible[1]}} & chunk_position[1]) |
                    ({10{lane_eligible[2]}} & chunk_position[2]);
                request_chunk <=
                    ({8{lane_eligible[0]}} & chunk_index[0]) |
                    ({8{lane_eligible[1]}} & chunk_index[1]) |
                    ({8{lane_eligible[2]}} & chunk_index[2]);
                request_frame_end <=
                    (lane_eligible[0] & lane_frame_terminal[0]) |
                    (lane_eligible[1] & lane_frame_terminal[1]) |
                    (lane_eligible[2] & lane_frame_terminal[2]);
                request_marker_flags <= {
                    (lane_eligible[0] & lane_position2[0]) |
                    (lane_eligible[1] & lane_position2[1]) |
                    (lane_eligible[2] & lane_position2[2]),
                    (lane_eligible[0] & lane_position1[0]) |
                    (lane_eligible[1] & lane_position1[1]) |
                    (lane_eligible[2] & lane_position1[2]),
                    (lane_eligible[0] & lane_position0[0]) |
                    (lane_eligible[1] & lane_position0[1]) |
                    (lane_eligible[2] & lane_position0[2])
                };

                if (lane_eligible[0]) begin
                    frame_position[0] <= lane_frame_terminal[0] ?
                                         16'd0 : frame_position[0] + 16'd1;
                    if (lane_chunk_terminal[0]) begin
                        chunk_position[0] <= 10'd0;
                        chunk_index[0] <= chunk_index[0] + 8'd1;
                        if (lane_finite_terminal[0])
                            stream_done[0] <= 1'b1;
                    end else begin
                        chunk_position[0] <= chunk_position[0] + 10'd1;
                    end
                end

                if (lane_eligible[1]) begin
                    frame_position[1] <= lane_frame_terminal[1] ?
                                         16'd0 : frame_position[1] + 16'd1;
                    if (lane_chunk_terminal[1]) begin
                        chunk_position[1] <= 10'd0;
                        chunk_index[1] <= chunk_index[1] + 8'd1;
                        if (lane_finite_terminal[1])
                            stream_done[1] <= 1'b1;
                    end else begin
                        chunk_position[1] <= chunk_position[1] + 10'd1;
                    end
                end

                if (lane_eligible[2]) begin
                    frame_position[2] <= lane_frame_terminal[2] ?
                                         16'd0 : frame_position[2] + 16'd1;
                    if (lane_chunk_terminal[2]) begin
                        chunk_position[2] <= 10'd0;
                        chunk_index[2] <= chunk_index[2] + 8'd1;
                        if (lane_finite_terminal[2])
                            stream_done[2] <= 1'b1;
                    end else begin
                        chunk_position[2] <= chunk_position[2] + 10'd1;
                    end
                end

                if (stream_skew) begin
                    schedule_slot <= schedule_slot == 2'd3 ? 2'd0 :
                                     schedule_slot + 2'd1;
                end else begin
                    schedule_slot <= schedule_slot == 2'd2 ? 2'd0 :
                                     schedule_slot + 2'd1;
                end
            end
        end
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            decoded_valid <= 1'b0;
            decoded_word <= '0;
            word_out <= '0;
        end else begin
            decoded_valid <= request_valid;
            if (request_valid) begin
                decoded_word.sel <= request_stream;
                decoded_word.valid <= 1'b1;
                decoded_word.frame_end <= request_frame_end;
                decoded_word.d <= payload_word(request_stream, request_chunk,
                                               request_position,
                                               request_marker_flags);
            end else begin
                decoded_word <= '0;
            end

            word_out <= decoded_valid ? decoded_word : '0;
        end
    end

`ifdef SIMPLE_PRODUCER_SIM_CHECKS
    always @(posedge SYSCLK) begin
        if (nRST && period_cycles < 16'd8)
            $fatal(1, "SIMPLE_TEST_PRODUCER requires period_cycles >= 8");
        if (nRST && timer_armed &&
            emit_due !== (countdown == 16'd0))
            $fatal(1, "SIMPLE_TEST_PRODUCER emit_due/countdown mismatch");
        if (nRST && emit_due && !timer_armed)
            $fatal(1, "SIMPLE_TEST_PRODUCER due before timer armed");
        if (nRST && emit_due) begin
            if (max_last_chunk !== max_chunks - 8'd1 ||
                finite_enabled !== (max_chunks != 8'd0))
                $fatal(1, "SIMPLE_TEST_PRODUCER finite config cache stale");

            if (lane_eligible[0] !==
                    ((scheduled_stream == 2'd0) && !stream_done[0]) ||
                lane_eligible[1] !==
                    ((scheduled_stream == 2'd1) && !stream_done[1]) ||
                lane_eligible[2] !==
                    ((scheduled_stream == 2'd2) && !stream_done[2]))
                $fatal(1, "SIMPLE_TEST_PRODUCER lane eligibility cache stale");

            if (lane_chunk_terminal[0] !== (chunk_position[0] == 10'd699) ||
                lane_chunk_terminal[1] !== (chunk_position[1] == 10'd699) ||
                lane_chunk_terminal[2] !== (chunk_position[2] == 10'd699))
                $fatal(1, "SIMPLE_TEST_PRODUCER chunk terminal cache stale");

            if (lane_frame_terminal[0] !==
                    (frame_position[0] == frame_last0) ||
                lane_frame_terminal[1] !==
                    (frame_position[1] == frame_last1) ||
                lane_frame_terminal[2] !==
                    (frame_position[2] == frame_last2))
                $fatal(1, "SIMPLE_TEST_PRODUCER frame terminal cache stale");

            if (lane_finite_terminal[0] !==
                    ((max_chunks != 8'd0) &&
                     (chunk_index[0] == max_chunks - 8'd1)) ||
                lane_finite_terminal[1] !==
                    ((max_chunks != 8'd0) &&
                     (chunk_index[1] == max_chunks - 8'd1)) ||
                lane_finite_terminal[2] !==
                    ((max_chunks != 8'd0) &&
                     (chunk_index[2] == max_chunks - 8'd1)))
                $fatal(1, "SIMPLE_TEST_PRODUCER finite terminal cache stale");

            if (lane_position0[0] !== (chunk_position[0] == 10'd0) ||
                lane_position0[1] !== (chunk_position[1] == 10'd0) ||
                lane_position0[2] !== (chunk_position[2] == 10'd0) ||
                lane_position1[0] !== (chunk_position[0] == 10'd1) ||
                lane_position1[1] !== (chunk_position[1] == 10'd1) ||
                lane_position1[2] !== (chunk_position[2] == 10'd1) ||
                lane_position2[0] !== (chunk_position[0] == 10'd2) ||
                lane_position2[1] !== (chunk_position[1] == 10'd2) ||
                lane_position2[2] !== (chunk_position[2] == 10'd2))
                $fatal(1, "SIMPLE_TEST_PRODUCER marker cache stale");
        end
        if (request_valid && request_position > 10'd699)
            $fatal(1, "SIMPLE_TEST_PRODUCER request position exceeded chunk");
        if (request_valid && request_stream > 2'd2)
            $fatal(1, "SIMPLE_TEST_PRODUCER selected invalid stream");
        if (request_valid &&
            ((request_position == 10'd0 && request_marker_flags !== 3'b001) ||
             (request_position == 10'd1 && request_marker_flags !== 3'b010) ||
             (request_position == 10'd2 && request_marker_flags !== 3'b100) ||
             (request_position > 10'd2 && request_marker_flags !== 3'b000)))
            $fatal(1, "SIMPLE_TEST_PRODUCER request marker flags mismatch");
    end
`endif
endmodule
