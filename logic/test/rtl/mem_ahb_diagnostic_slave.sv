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
    // decodes only the word offset, matching that selected-slave contract.
    // The accepted address registers a shared read/write one-hot selector.
    logic [20:0] register_select;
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

    // Selector bit positions follow the readable word-offset order, omitting
    // reserved 0x0E and retaining 0x0F and 0x10..0x15.
    localparam logic [20:0] SEL_XCLK = 21'h000001;
    localparam logic [20:0] SEL_CAPTURE_STATE = 21'h000002;
    localparam logic [20:0] SEL_SIGNATURE = 21'h000004;
    localparam logic [20:0] SEL_CYCLE_COUNT = 21'h000008;
    localparam logic [20:0] SEL_PERIOD = 21'h000010;
    localparam logic [20:0] SEL_REMAINDER = 21'h000020;
    localparam logic [20:0] SEL_DENOMINATOR = 21'h000040;
    localparam logic [20:0] SEL_STREAM_SKEW = 21'h000080;
    localparam logic [20:0] SEL_FRAME_WORDS0 = 21'h000100;
    localparam logic [20:0] SEL_FRAME_WORDS1 = 21'h000200;
    localparam logic [20:0] SEL_FRAME_WORDS2 = 21'h000400;
    localparam logic [20:0] SEL_BURST_WINDOW = 21'h000800;
    localparam logic [20:0] SEL_BURST_ACTIVE = 21'h001000;
    localparam logic [20:0] SEL_MAX_CHUNKS = 21'h002000;
    localparam logic [20:0] SEL_REJECTED_WRITES = 21'h004000;
    localparam logic [20:0] SEL_COMPLETED_CHUNKS0 = 21'h008000;
    localparam logic [20:0] SEL_COMPLETED_CHUNKS1 = 21'h010000;
    localparam logic [20:0] SEL_COMPLETED_CHUNKS2 = 21'h020000;
    localparam logic [20:0] SEL_COMPLETED_AT0 = 21'h040000;
    localparam logic [20:0] SEL_COMPLETED_AT1 = 21'h080000;
    localparam logic [20:0] SEL_COMPLETED_AT2 = 21'h100000;

    // Two read wait states keep register selection and reversible-value
    // reconstruction in separate stages. Writes retain their ordinary
    // address/data pairing and no wait state.
    assign HREADYOUT = !(read_stage1_pending || read_stage2_pending);
    assign HRESP = 1'b0;

    function automatic logic [20:0] decode_register_select(input logic [5:0] offset);
        begin
            case (offset)
                6'h00: decode_register_select = SEL_XCLK;
                6'h01: decode_register_select = SEL_CAPTURE_STATE;
                6'h02: decode_register_select = SEL_SIGNATURE;
                6'h03: decode_register_select = SEL_CYCLE_COUNT;
                6'h04: decode_register_select = SEL_PERIOD;
                6'h05: decode_register_select = SEL_REMAINDER;
                6'h06: decode_register_select = SEL_DENOMINATOR;
                6'h07: decode_register_select = SEL_STREAM_SKEW;
                6'h08: decode_register_select = SEL_FRAME_WORDS0;
                6'h09: decode_register_select = SEL_FRAME_WORDS1;
                6'h0A: decode_register_select = SEL_FRAME_WORDS2;
                6'h0B: decode_register_select = SEL_BURST_WINDOW;
                6'h0C: decode_register_select = SEL_BURST_ACTIVE;
                6'h0D: decode_register_select = SEL_MAX_CHUNKS;
                6'h0F: decode_register_select = SEL_REJECTED_WRITES;
                6'h10: decode_register_select = SEL_COMPLETED_CHUNKS0;
                6'h11: decode_register_select = SEL_COMPLETED_CHUNKS1;
                6'h12: decode_register_select = SEL_COMPLETED_CHUNKS2;
                6'h13: decode_register_select = SEL_COMPLETED_AT0;
                6'h14: decode_register_select = SEL_COMPLETED_AT1;
                6'h15: decode_register_select = SEL_COMPLETED_AT2;
                default: decode_register_select = 21'd0;
            endcase
        end
    endfunction

    function automatic logic [31:0] read_register_selected(
        input logic [20:0] selected
    );
        begin
            // One shared 32-bit OR tree feeds the stage-one data register.
            // Each bank value is explicitly zero-extended before masking.
            read_register_selected =
                ({32{selected[0]}} & XCLK_PERIOD) |
                ({32{selected[1]}} & {30'd0, capture_state}) |
                ({32{selected[2]}} & 32'h484C0001) |
                ({32{selected[3]}} & cycle_count) |
                ({32{selected[4]}} & {16'd0, cadence_reload_short}) |
                ({32{selected[5]}} & {24'd0, rate_remainder}) |
                ({32{selected[6]}} & {24'd0, rate_denominator}) |
                ({32{selected[7]}} & {31'd0, stream_skew}) |
                ({32{selected[8]}} & {16'd0, frame_words0}) |
                ({32{selected[9]}} & {16'd0, frame_words1}) |
                ({32{selected[10]}} & {16'd0, frame_words2}) |
                ({32{selected[11]}} & {10'd0, burst_window_last}) |
                ({32{selected[12]}} & {10'd0, burst_active_last}) |
                ({32{selected[13]}} & {24'd0, max_chunks}) |
                ({32{selected[14]}} & {24'd0, rejected_writes}) |
                ({32{selected[15]}} & {12'd0, completed_chunks[0]}) |
                ({32{selected[16]}} & {12'd0, completed_chunks[1]}) |
                ({32{selected[17]}} & {12'd0, completed_chunks[2]}) |
                ({32{selected[18]}} & {8'd0, completed_at[0]}) |
                ({32{selected[19]}} & {8'd0, completed_at[1]}) |
                ({32{selected[20]}} & {8'd0, completed_at[2]});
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
            register_select <= 0;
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
                read_encoded_data <= read_register_selected(register_select);
                read_conversion <= register_select[4] ? READ_CONVERT_PERIOD :
                    ((register_select[11] || register_select[12]) ?
                     READ_CONVERT_BURST : READ_CONVERT_NONE);
                read_period_zero <= period_was_zero;
                read_stage1_pending <= 0;
                read_stage2_pending <= 1;
            end
            if (HREADY) begin
                write_pending <= accepted && HWRITE;
                if (accepted)
                    register_select <= decode_register_select(HADDR[7:2]);
                // HWDATA belongs to the prior accepted address phase.
                if (write_pending) begin
                    if (capture_stopped && capture_state == 0) begin
                        if (register_select[4]) begin
                            period_was_zero <= HWDATA[15:0] == 0;
                            cadence_reload_short <=
                                (HWDATA[15:0] == 0 ? 16'd1 : HWDATA[15:0]) - 16'd1;
                        end
                        if (register_select[5]) rate_remainder <= HWDATA[7:0];
                        if (register_select[6]) rate_denominator <= HWDATA[7:0];
                        if (register_select[7]) stream_skew <= HWDATA[0];
                        if (register_select[8]) frame_words0 <= HWDATA[15:0];
                        if (register_select[9]) frame_words1 <= HWDATA[15:0];
                        if (register_select[10]) frame_words2 <= HWDATA[15:0];
                        if (register_select[11]) burst_window_last <= HWDATA[21:0] - 22'd1;
                        if (register_select[12]) burst_active_last <= HWDATA[21:0] - 22'd1;
                        if (register_select[13]) max_chunks <= HWDATA[7:0];
                        if (!(|register_select[13:4]))
                            rejected_writes <= rejected_writes + 1'b1;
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
