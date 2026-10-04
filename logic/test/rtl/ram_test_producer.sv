// Test-only deterministic source using one shared x36 RAM-backed record engine.
module RAM_TEST_PRODUCER(
    input logic SYSCLK,
    input logic nRST,
    input logic [15:0] cadence_reload_short,
    input logic [7:0] rate_remainder,
    input logic [7:0] rate_denominator,
    input logic stream_skew,
    input logic [15:0] frame_last0,
    input logic [15:0] frame_last1,
    input logic [15:0] frame_last2,
    input logic [21:0] burst_window_last,
    input logic [21:0] burst_active_last,
    input logic [7:0] max_chunks,
    output packed16_t word_out,
    output logic [31:0] produced_words,
    output logic [15:0] frame_count0,
    output logic [15:0] frame_count1,
    output logic [15:0] frame_count2
);
    localparam logic [2:0] ST_IDLE = 3'd0;
    localparam logic [2:0] ST_E1 = 3'd1;
    localparam logic [2:0] ST_E2 = 3'd2;
    localparam logic [2:0] ST_E3 = 3'd3;
    localparam logic [2:0] ST_E4 = 3'd4;
    localparam logic [2:0] ST_E5 = 3'd5;
    localparam logic [2:0] ST_E6 = 3'd6;

    logic [2:0] token_stage;
    logic [1:0] token_stream;
    logic token_emit;
    logic token_invalid;
    logic [15:0] token_frame_last;
    logic [33:0] work_record;
    logic work_frame_end;
    logic work_chunk_end;
    logic work_final_chunk;
    logic [2:0] work_marker;

    logic [2:0] slot_valid;
    logic [2:0] slot_done;
    logic [3:0] schedule;

    logic [15:0] cadence;
    logic cadence_due;
    logic extra_hold;
    logic [7:0] rate_phase;
    logic [21:0] burst_cycle;
    logic burst_window_enabled;
    logic burst_active_nonzero;
    logic burst_active;
    logic unlimited_chunks;
    logic [7:0] finite_last_chunk;

    logic [29:0] produced_words_count;
    logic [15:0] frame_count [0:2];

    logic [35:0] ram_data_a;
    logic [35:0] ram_data_b;
    logic [35:0] ram_write_data;
    logic [7:0] ram_address_a;
    logic [7:0] ram_address_b;
    logic ram_write;
    logic ram_read;
    logic [1:0] scheduled_stream;
    logic [33:0] selected_record;
    logic [15:0] scheduled_frame_last;
    logic [8:0] phase_sum;
    logic [9:0] phase_delta;
    logic extra_cycle;
    logic [7:0] phase_next;
    logic tick;
    logic request_fire;

    packed16_t raw_word;

    assign scheduled_stream = schedule[1] ? 2'd1 :
                              schedule[2] ? 2'd2 : 2'd0;
    assign scheduled_frame_last = token_stream == 2'd0 ? frame_last0 :
                                  token_stream == 2'd1 ? frame_last1 : frame_last2;
    assign ram_address_a = {6'd0, token_stream};
    assign ram_address_b = {6'd0, scheduled_stream};
    assign ram_write_data = {2'b00, work_record};
    assign ram_write = nRST && token_stage == ST_E6 && token_emit;
    assign ram_read = request_fire;
    assign tick = burst_active && cadence_due && !extra_hold;
    assign request_fire = nRST && tick;

    always_comb begin
        phase_sum = {1'b0, rate_phase} + {1'b0, rate_remainder};
        phase_delta = {1'b0, phase_sum} - {2'b00, rate_denominator};
        extra_cycle = rate_denominator != 0 && !phase_delta[9];
        phase_next = extra_cycle ? phase_delta[7:0] : phase_sum[7:0];

        if (token_invalid)
            selected_record = 34'd0;
        else
            selected_record = ram_data_b[33:0];

        raw_word = '0;
        if (nRST && token_stage == ST_E5 && token_emit) begin
            raw_word.sel = token_stream;
            raw_word.valid = 1'b1;
            raw_word.frame_end = work_frame_end;
            case (work_marker)
                3'b001: raw_word.d = 16'hD000 | {14'd0, token_stream};
                3'b010: raw_word.d = 16'hC000 | {11'd0, work_record[14:10]};
                3'b100: raw_word.d = 16'hA000 |
                                    {9'd0, token_stream, work_record[14:10]};
                default: begin
                    case (token_stream)
                        2'd0: raw_word.d = 16'h1D0F;
                        2'd1: raw_word.d = 16'h2A5B;
                        default: raw_word.d = 16'h5A31;
                    endcase
                    raw_word.d = raw_word.d ^
                                 {3'd0, work_record[14:10], 8'd0} ^
                                 {6'd0, work_record[9:0]};
                end
            endcase
        end
    end

    alta_ram9k #(
        .DATA_WIDTH_A(36),
        .ADDR_WIDTH_A(8),
        .BYTE_WIDTH_A(4),
        .DATA_WIDTH_B(36),
        .ADDR_WIDTH_B(8),
        .BYTE_WIDTH_B(4),
        .CLKMODE("read_write"),
        .OPERATION_MODE("simple_dual_port"),
        .PACKEDMODE("no"),
        .PORTA_OUTREG("yes"),
        .PORTB_OUTREG("yes")
    ) state_ram (
        .DataInA(ram_write_data),
        .DataInB(36'd0),
        .DataOutA(ram_data_a),
        .DataOutB(ram_data_b),
        .AddressA(ram_address_a),
        .AddressB(ram_address_b),
        .ByteEnA(4'b1111),
        .ByteEnB(4'b0000),
        .Clk0(SYSCLK),
        .ClkEn0(1'b1),
        .AsyncReset0(1'b0),
        .Clk1(SYSCLK),
        .ClkEn1(1'b1),
        .AsyncReset1(1'b0),
        .AddressStallA(1'b0),
        .WeA(ram_write),
        .ReA(1'b0),
        .AddressStallB(1'b0),
        .WeB(1'b0),
        .ReB(ram_read)
    );

    // The burst controller continues to run while a record token is owned.
    // The stored terminal counts keep the same wrap and active-window edges.
    always_ff @(posedge SYSCLK) begin
        if (!nRST) begin
            burst_window_enabled <= burst_window_last != 22'h3fffff;
            burst_active_nonzero <= burst_active_last != 22'h3fffff;
            burst_active <= burst_window_last == 22'h3fffff ||
                            burst_active_last != 22'h3fffff;
            unlimited_chunks <= max_chunks == 0;
            finite_last_chunk <= max_chunks - 8'd1;
        end else begin
            if (!burst_window_enabled) begin
                burst_active <= 1'b1;
            end else if (burst_cycle == burst_window_last) begin
                burst_active <= burst_active_nonzero;
            end else if (burst_active && burst_active_nonzero &&
                         burst_cycle == burst_active_last) begin
                burst_active <= 1'b0;
            end
        end
    end

    // cadence_due localizes the wide zero comparison from request enables.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            cadence <= 0;
            cadence_due <= 1'b1;
            extra_hold <= 1'b0;
            rate_phase <= 0;
            burst_cycle <= 0;
            schedule <= 4'b0001;
        end else begin
            if (burst_window_enabled) begin
                burst_cycle <= burst_cycle == burst_window_last ?
                               22'd0 : burst_cycle + 1'b1;
            end

            if (extra_hold) begin
                extra_hold <= 1'b0;
            end else if (!cadence_due) begin
                cadence <= cadence - 1'b1;
                if (cadence == 16'd1)
                    cadence_due <= 1'b1;
            end

            if (request_fire) begin
                cadence <= cadence_reload_short;
                cadence_due <= 1'b0;
                extra_hold <= extra_cycle;
                rate_phase <= phase_next;
                schedule <= (!stream_skew && schedule[2]) ?
                            4'b0001 : {schedule[2:0], schedule[3]};
            end
        end
    end

    // One request owns its stream through RAM writeback. Reset invalidates
    // records through slot_valid and never assumes RAM contents were cleared.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            token_stage <= ST_IDLE;
            token_stream <= 0;
            token_emit <= 1'b0;
            token_invalid <= 1'b0;
            token_frame_last <= 0;
            work_record <= 0;
            work_frame_end <= 1'b0;
            work_chunk_end <= 1'b0;
            work_final_chunk <= 1'b0;
            work_marker <= 3'b000;
            slot_valid <= 3'b000;
            slot_done <= 3'b000;
            produced_words_count <= 0;
            for (integer stream = 0; stream < 3; stream++)
                frame_count[stream] <= 0;
        end else begin
            case (token_stage)
                ST_IDLE: begin
                    if (request_fire) begin
                        token_stage <= ST_E1;
                        token_stream <= scheduled_stream;
                        token_emit <= !slot_done[scheduled_stream];
                        token_invalid <= !slot_valid[scheduled_stream];
                    end
                end
                ST_E1: begin
                    token_frame_last <= scheduled_frame_last;
                    token_stage <= ST_E2;
                end
                ST_E2: begin
                    token_stage <= ST_E3;
                end
                ST_E3: begin
                    // E2 publishes the registered RAM output after NBA. E3
                    // owns that record before any terminal or marker decode.
                    work_record <= selected_record;
                    token_stage <= ST_E4;
                end
                ST_E4: begin
                    // Compare a local FF bank, separating RAM/invalid-slot
                    // substitution from the equality trees. Marker predicates
                    // also separate the wide position decode from payload muxes.
                    work_frame_end <= work_record[33:18] == token_frame_last;
                    work_chunk_end <= work_record[9:0] == 10'd699;
                    work_final_chunk <= !unlimited_chunks &&
                                        work_record[17:10] == finite_last_chunk;
                    case (work_record[9:0])
                        10'd0: work_marker <= 3'b001;
                        10'd1: work_marker <= 3'b010;
                        10'd2: work_marker <= 3'b100;
                        default: work_marker <= 3'b000;
                    endcase
                    token_stage <= ST_E5;
                end
                ST_E5: begin
                    if (token_emit) begin
                        work_record[33:18] <= work_frame_end ? 16'd0 :
                                              work_record[33:18] + 16'd1;
                        work_record[17:10] <= work_chunk_end ?
                                              work_record[17:10] + 8'd1 :
                                              work_record[17:10];
                        work_record[9:0] <= work_chunk_end ? 10'd0 :
                                            work_record[9:0] + 10'd1;
                        produced_words_count <= produced_words_count + 1'b1;
                        if (work_frame_end)
                            frame_count[token_stream] <=
                                frame_count[token_stream] + 1'b1;
                    end
                    token_stage <= ST_E6;
                end
                ST_E6: begin
                    if (token_emit) begin
                        slot_valid[token_stream] <= 1'b1;
                        if (work_chunk_end && work_final_chunk)
                            slot_done[token_stream] <= 1'b1;
                    end
                    token_emit <= 1'b0;
                    token_invalid <= 1'b0;
                    token_stage <= ST_IDLE;
                end
                default: begin
                    token_stage <= ST_IDLE;
                end
            endcase
        end
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            word_out <= '0;
        end else begin
            word_out <= raw_word;
        end
    end

    assign frame_count0 = frame_count[0];
    assign frame_count1 = frame_count[1];
    assign frame_count2 = frame_count[2];
    assign produced_words = {2'd0, produced_words_count};

`ifdef RAM_PRODUCER_SIM_CHECKS
    always @(posedge SYSCLK) begin
        if (nRST && cadence_reload_short < 16'd7)
            $fatal(1, "RAM_TEST_PRODUCER requires cadence_reload_short >= 7");
        if (nRST && cadence_due !== (cadence == 16'd0))
            $fatal(1, "RAM_TEST_PRODUCER cadence_due/countdown invariant failed");
        if (request_fire && token_stage != ST_IDLE)
            $fatal(1, "RAM_TEST_PRODUCER tick collided with an owned RAM token");
    end
`endif
endmodule
