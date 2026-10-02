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
    input logic [31:0] frame_count0,
    input logic [31:0] frame_count1,
    input logic [31:0] frame_count2,
    output logic [15:0] period_cycles,
    output logic [26:0] rate_remainder,
    output logic [26:0] rate_denominator,
    output logic stream_skew,
    output logic [15:0] frame_words0,
    output logic [15:0] frame_words1,
    output logic [15:0] frame_words2,
    output logic [21:0] burst_window_cycles,
    output logic [21:0] burst_active_cycles,
    output logic [19:0] max_chunks,
    output logic HREADYOUT,
    output logic HRESP,
    output logic [31:0] HRDATA
);
    logic write_pending;
    logic [7:0] write_offset;
    logic [31:0] cycle_count;
    logic [19:0] completed_chunks [0:2];
    logic [23:0] completed_at [0:2];
    logic [2:0] previous_chunks;
    logic [7:0] rejected_writes;
    wire accepted = HREADY && HTRANS[1];
    wire selected = HADDR[31:8] == 24'h600000 && HADDR[1:0] == 0 && HSIZE == 3'd2;

    assign HREADYOUT = 1'b1;
    assign HRESP = 1'b0;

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
            write_offset <= 0;
            HRDATA <= 0;
            period_cycles <= 16'd2560;
            rate_remainder <= 0;
            rate_denominator <= 27'd1000000;
            stream_skew <= 0;
            frame_words0 <= 24'd15833;
            frame_words1 <= 24'd15833;
            frame_words2 <= 24'd15833;
            burst_window_cycles <= 0;
            burst_active_cycles <= 0;
            max_chunks <= 0;
            rejected_writes <= 0;
        end else if (HREADY) begin
            write_pending <= accepted && selected && HWRITE;
            if (accepted && selected && HWRITE) write_offset <= HADDR[7:0];
            // HWDATA belongs to the prior accepted address phase.
            if (write_pending) begin
                if (capture_stopped && capture_state == 0) begin
                    case (write_offset)
                        8'h10: period_cycles <= HWDATA[15:0];
                        8'h14: rate_remainder <= HWDATA[26:0];
                        8'h18: rate_denominator <= HWDATA[26:0];
                        8'h1C: stream_skew <= HWDATA[0];
                        8'h20: frame_words0 <= HWDATA[15:0];
                        8'h24: frame_words1 <= HWDATA[15:0];
                        8'h28: frame_words2 <= HWDATA[15:0];
                        8'h2C: burst_window_cycles <= HWDATA;
                        8'h30: burst_active_cycles <= HWDATA;
                        8'h34: max_chunks <= HWDATA;
                        default: rejected_writes <= rejected_writes + 1'b1;
                    endcase
                end else begin
                    rejected_writes <= rejected_writes + 1'b1;
                end
            end
            if (accepted && !HWRITE) begin
                HRDATA <= 0;
                if (selected) begin
                    case (HADDR[7:0])
                        8'h00: HRDATA <= XCLK_PERIOD;
                        8'h04: HRDATA <= {30'd0, capture_state};
                        8'h08: HRDATA <= 32'h484C0001;
                        8'h0C: HRDATA <= cycle_count;
                        8'h10: HRDATA <= {16'd0, period_cycles};
                        8'h14: HRDATA <= {5'd0, rate_remainder};
                        8'h18: HRDATA <= {5'd0, rate_denominator};
                        8'h1C: HRDATA <= {31'd0, stream_skew};
                        8'h20: HRDATA <= {8'd0, frame_words0};
                        8'h24: HRDATA <= {8'd0, frame_words1};
                        8'h28: HRDATA <= {8'd0, frame_words2};
                        8'h2C: HRDATA <= burst_window_cycles;
                        8'h30: HRDATA <= burst_active_cycles;
                        8'h34: HRDATA <= max_chunks;
                        8'h38: HRDATA <= produced_words;
                        8'h3C: HRDATA <= rejected_writes;
                        8'h40: HRDATA <= completed_chunks[0];
                        8'h44: HRDATA <= completed_chunks[1];
                        8'h48: HRDATA <= completed_chunks[2];
                        8'h4C: HRDATA <= completed_at[0];
                        8'h50: HRDATA <= completed_at[1];
                        8'h54: HRDATA <= completed_at[2];
                        8'h58: HRDATA <= frame_count0;
                        8'h5C: HRDATA <= frame_count1;
                        8'h60: HRDATA <= frame_count2;
                        default: HRDATA <= 0;
                    endcase
                end
            end
        end
    end
endmodule
