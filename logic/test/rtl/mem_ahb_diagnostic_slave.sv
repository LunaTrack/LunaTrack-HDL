// Headless-only register bank. Production capture uses GPIO4.4 handshake.
module MEM_AHB_DIAGNOSTIC_SLAVE(
    input logic SYSCLK,
    input logic nRST,
    input logic [1:0] HTRANS,
    input logic HREADY,
    input logic HWRITE,
    input logic [31:0] HADDR,
    input logic [2:0] HSIZE,
    input logic [31:0] HWDATA,
    input logic [31:0] XCLK_PERIOD,
    input logic [1:0] capture_state,
    input logic capture_stopped,
    input logic writer_resetn,
    input logic [2:0] chunk_events,
    input logic [31:0] produced_words,
    input logic [15:0] frame_count0,
    input logic [15:0] frame_count1,
    input logic [15:0] frame_count2,
    // Store the cadence countdown preload directly. The original MMIO period
    // remains reversible through period_was_zero and preload+1.
    output logic [15:0] cadence_reload_short,
    // Rates are supplied in reduced fractional form.  The 8-bit denominator
    // covers all current headless profiles (38/40/48/60 Mbps); the MCU must
    // reject reduced fractions above 255 before writing these registers.
    output logic [7:0] rate_remainder,
    output logic [7:0] rate_denominator,
    output logic stream_skew,
    output logic [15:0] frame_words0,
    output logic [15:0] frame_words1,
    output logic [15:0] frame_words2,
    // Raw burst values are encoded as (value - 1) modulo 2^22. This keeps
    // all 22-bit values reversible while feeding terminal compares directly.
    output logic [21:0] burst_window_last,
    output logic [21:0] burst_active_last,
    output logic [7:0] max_chunks,
    output logic HREADYOUT,
    output logic HRESP,
    output logic [31:0] HRDATA
);
    logic write_pending;
    logic read_stage1_pending;
    logic read_stage2_pending;
    // The SoC selects the FPGA window upstream. The test bank intentionally
    // decodes only the register offset, matching that selected-slave contract.
    logic [5:0] transfer_offset;
    logic [31:0] cycle_count;
    logic period_was_zero;
    logic [31:0] read_encoded_data;
    logic [1:0] read_conversion;
    logic read_period_zero;
    logic [19:0] completed_chunks [0:2];
    logic [23:0] completed_at [0:2];
    logic [2:0] previous_chunks;
    logic [7:0] rejected_writes;
    wire accepted = HREADY && HTRANS[1];
    localparam logic [1:0] READ_CONVERT_NONE = 2'd0;
    localparam logic [1:0] READ_CONVERT_PERIOD = 2'd1;
    localparam logic [1:0] READ_CONVERT_BURST = 2'd2;

    // Two read wait states keep register selection and reversible-value
    // reconstruction in separate stages. Writes retain their ordinary
    // address/data pairing and no wait state.
    assign HREADYOUT = !(read_stage1_pending || read_stage2_pending);
    assign HRESP = 1'b0;

    function automatic logic [31:0] read_register_encoded(input logic [5:0] offset);
        begin
            case (offset)
                6'h00: read_register_encoded = XCLK_PERIOD;
                6'h01: read_register_encoded = {30'd0, capture_state};
                6'h02: read_register_encoded = 32'h484C0001;
                6'h03: read_register_encoded = cycle_count;
                6'h04: read_register_encoded = {16'd0, cadence_reload_short};
                6'h05: read_register_encoded = {24'd0, rate_remainder};
                6'h06: read_register_encoded = {24'd0, rate_denominator};
                6'h07: read_register_encoded = {31'd0, stream_skew};
                6'h08: read_register_encoded = {8'd0, frame_words0};
                6'h09: read_register_encoded = {8'd0, frame_words1};
                6'h0A: read_register_encoded = {8'd0, frame_words2};
                6'h0B: read_register_encoded = {10'd0, burst_window_last};
                6'h0C: read_register_encoded = {10'd0, burst_active_last};
                6'h0D: read_register_encoded = {24'd0, max_chunks};
                // 0x0E is reserved.  The producer counter remains a
                // simulation-visible port for focused RTL probes, but no
                // MCU regression consumes it and omitting the read cone lets
                // synthesis discard its counter state.
                6'h0F: read_register_encoded = rejected_writes;
                6'h10: read_register_encoded = completed_chunks[0];
                6'h11: read_register_encoded = completed_chunks[1];
                6'h12: read_register_encoded = completed_chunks[2];
                6'h13: read_register_encoded = completed_at[0];
                6'h14: read_register_encoded = completed_at[1];
                6'h15: read_register_encoded = completed_at[2];
                // 0x16..0x18 are reserved for the same reason.  Keep the
                // input ports so simulation can still observe frame counts.
                default: read_register_encoded = 32'd0;
            endcase
        end
    endfunction

    function automatic logic [31:0] reconstruct_read(
        input logic [31:0] encoded_data,
        input logic [1:0] conversion,
        input logic zero_period
    );
        begin
            case (conversion)
                READ_CONVERT_PERIOD: reconstruct_read = zero_period ? 32'd0 :
                    {16'd0, encoded_data[15:0] + 16'd1};
                READ_CONVERT_BURST: reconstruct_read =
                    {10'd0, encoded_data[21:0] + 22'd1};
                default: reconstruct_read = encoded_data;
            endcase
        end
    endfunction

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            cycle_count <= 0;
            previous_chunks <= 0;
            for (integer stream = 0; stream < 3; stream++) begin
                completed_chunks[stream] <= 0;
                completed_at[stream] <= 0;
            end
        end else begin
            cycle_count <= cycle_count + 1'b1;
            previous_chunks <= chunk_events;
            for (integer stream = 0; stream < 3; stream++) begin
                if (!writer_resetn) begin
                    completed_chunks[stream] <= 0;
                    completed_at[stream] <= 0;
                end else if (chunk_events[stream] != previous_chunks[stream]) begin
                    completed_chunks[stream] <= completed_chunks[stream] + 1'b1;
                    completed_at[stream] <= cycle_count;
                end
            end
        end
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            write_pending <= 0;
            read_stage1_pending <= 0;
            read_stage2_pending <= 0;
            transfer_offset <= 0;
            read_encoded_data <= 0;
            read_conversion <= READ_CONVERT_NONE;
            read_period_zero <= 0;
            HRDATA <= 0;
            cadence_reload_short <= 16'd2559;
            period_was_zero <= 1'b0;
            rate_remainder <= 0;
            rate_denominator <= 8'd1;
            stream_skew <= 0;
            frame_words0 <= 16'd15833;
            frame_words1 <= 16'd15833;
            frame_words2 <= 16'd15833;
            burst_window_last <= 22'h3fffff;
            burst_active_last <= 22'h3fffff;
            max_chunks <= 0;
            rejected_writes <= 0;
        end else begin
            // Both read stages advance independently of HREADY while their
            // wait states hold the AHB data phase.
            if (read_stage2_pending) begin
                HRDATA <= reconstruct_read(
                    read_encoded_data, read_conversion, read_period_zero
                );
                read_stage2_pending <= 0;
            end
            if (read_stage1_pending) begin
                read_encoded_data <= read_register_encoded(transfer_offset);
                read_conversion <= READ_CONVERT_NONE;
                case (transfer_offset)
                    6'h04: read_conversion <= READ_CONVERT_PERIOD;
                    6'h0B, 6'h0C: read_conversion <= READ_CONVERT_BURST;
                    default: begin end
                endcase
                read_period_zero <= period_was_zero;
                read_stage1_pending <= 0;
                read_stage2_pending <= 1;
            end
            if (HREADY) begin
                write_pending <= accepted && HWRITE;
                if (accepted) transfer_offset <= HADDR[7:2];
                // HWDATA belongs to the prior accepted address phase.
                if (write_pending) begin
                    if (capture_stopped && capture_state == 0) begin
                        case (transfer_offset)
                            6'h04: begin
                                period_was_zero <= HWDATA[15:0] == 0;
                                cadence_reload_short <=
                                    (HWDATA[15:0] == 0 ? 16'd1 : HWDATA[15:0]) - 16'd1;
                            end
                            6'h05: rate_remainder <= HWDATA[7:0];
                            6'h06: rate_denominator <= HWDATA[7:0];
                            6'h07: stream_skew <= HWDATA[0];
                            6'h08: frame_words0 <= HWDATA[15:0];
                            6'h09: frame_words1 <= HWDATA[15:0];
                            6'h0A: frame_words2 <= HWDATA[15:0];
                            6'h0B: burst_window_last <= HWDATA[21:0] - 22'd1;
                            6'h0C: burst_active_last <= HWDATA[21:0] - 22'd1;
                            6'h0D: max_chunks <= HWDATA[7:0];
                            default: rejected_writes <= rejected_writes + 1'b1;
                        endcase
                    end else begin
                        rejected_writes <= rejected_writes + 1'b1;
                    end
                end
                if (accepted && !HWRITE) begin
                    read_stage1_pending <= 1;
                end
            end
        end
    end
endmodule
