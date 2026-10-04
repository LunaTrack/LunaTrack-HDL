// Headless-only controls and independent writer-completion evidence.
// Caller supplies aligned, in-range accesses and writes only while stopped.
module MEM_AHB_DIAGNOSTIC_SLAVE(
    input logic SYSCLK,
    input logic nRST,
    input logic [1:0] HTRANS,
    input logic HREADY,
    input logic HWRITE,
    input logic [31:0] HADDR,
    input logic [31:0] HWDATA,
    input logic writer_resetn,
    input logic [2:0] chunk_events,
    output logic [15:0] cadence_reload_short,
    output logic [7:0] rate_remainder,
    output logic [7:0] rate_denominator,
    output logic stream_skew,
    output logic [15:0] frame_last0,
    output logic [15:0] frame_last1,
    output logic [15:0] frame_last2,
    output logic [21:0] burst_window_last,
    output logic [21:0] burst_active_last,
    output logic [7:0] max_chunks,
    output logic HREADYOUT,
    output logic HRESP,
    output logic [31:0] HRDATA
);
    logic data_pending, publish_pending, transfer_is_write;
    logic [8:0] write_enable;
    logic [1:0] read_stream;
    logic [19:0] read_snapshot;
    logic [9:0] completed_low [0:2];
    logic [9:0] completed_high [0:2];
    logic [2:0] carry_at_wrap;
    wire [19:0] completed_chunks [0:2];
    logic [2:0] previous_chunks;
    logic previous_writer_active;
    wire accepted = HREADY && HTRANS[1];
    wire clear_counts = data_pending && write_enable[8];

    assign HRESP = 1'b0;

    genvar stream_index;
    generate
        for (stream_index = 0; stream_index < 3; stream_index++) begin : g_completed_count
            assign completed_chunks[stream_index] = {
                completed_high[stream_index], completed_low[stream_index]
            };
        end
    endgenerate

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            previous_chunks <= 0;
            previous_writer_active <= 0;
            carry_at_wrap <= 0;
            for (integer stream = 0; stream < 3; stream++) begin
                completed_low[stream] <= 0;
                completed_high[stream] <= 0;
            end
        end else begin
            // Continuously rebaseline during reset: reset-to-zero toggles
            // are never chunk completions and STOP never erases evidence.
            previous_chunks <= chunk_events;
            previous_writer_active <= writer_resetn;
            for (integer stream = 0; stream < 3; stream++) begin
                if (clear_counts) begin
                    completed_low[stream] <= 0;
                    completed_high[stream] <= 0;
                    carry_at_wrap[stream] <= 1'b0;
                end else if (writer_resetn && previous_writer_active &&
                             chunk_events[stream] != previous_chunks[stream]) begin
                    completed_low[stream] <= completed_low[stream] + 1'b1;
                    if (carry_at_wrap[stream])
                        completed_high[stream] <= completed_high[stream] + 1'b1;
                    carry_at_wrap[stream] <= completed_low[stream] == 10'd1022;
                end else begin
                    carry_at_wrap[stream] <= completed_low[stream] == 10'd1023;
                end
            end
        end
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            data_pending <= 0;
            publish_pending <= 0;
            transfer_is_write <= 0;
            write_enable <= 0;
            read_stream <= 0;
            read_snapshot <= 0;
            HRDATA <= 0;
            HREADYOUT <= 1;
        end else begin
            if (data_pending) begin
                data_pending <= 0;
                publish_pending <= 1;
                if (!transfer_is_write) begin
                    case (read_stream)
                        2'd1: read_snapshot <= completed_chunks[0];
                        2'd2: read_snapshot <= completed_chunks[1];
                        2'd3: read_snapshot <= completed_chunks[2];
                        default: read_snapshot <= 0;
                    endcase
                end
            end
            if (publish_pending) begin
                publish_pending <= 0;
                HREADYOUT <= 1;
                if (!transfer_is_write)
                    HRDATA <= {12'd0, read_snapshot};
            end
            if (accepted) begin
                transfer_is_write <= HWRITE;
                data_pending <= 1;
                HREADYOUT <= 0;
                // Local field enables replace shared data buffers and the
                // old global 21-register read/write selection cone.
                write_enable[0] <= HWRITE && HADDR[5:2] == 4'h0;
                write_enable[1] <= HWRITE && HADDR[5:2] == 4'h1;
                write_enable[2] <= HWRITE && HADDR[5:2] == 4'h2;
                write_enable[3] <= HWRITE && HADDR[5:2] == 4'h3;
                write_enable[4] <= HWRITE && HADDR[5:2] == 4'h4;
                write_enable[5] <= HWRITE && HADDR[5:2] == 4'h5;
                write_enable[6] <= HWRITE && HADDR[5:2] == 4'h6;
                write_enable[7] <= HWRITE && HADDR[5:2] == 4'h7;
                write_enable[8] <= HWRITE && HADDR[5:2] == 4'h8;
                read_stream <= HADDR[3:2];
            end
        end
    end

    // HWDATA is stable throughout the stalled data phase; every bank has
    // its own address enable and captures only its relevant data bits.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            cadence_reload_short <= 16'd2559;
            rate_remainder <= 0;
            rate_denominator <= 8'd1;
            stream_skew <= 0;
            frame_last0 <= 16'd15832;
            frame_last1 <= 16'd15832;
            frame_last2 <= 16'd15832;
            burst_window_last <= 22'h3fffff;
            burst_active_last <= 22'h3fffff;
            max_chunks <= 0;
        end else if (data_pending) begin
            if (write_enable[0]) cadence_reload_short <= HWDATA[15:0];
            if (write_enable[1]) begin
                rate_remainder <= HWDATA[7:0];
                rate_denominator <= HWDATA[15:8];
            end
            if (write_enable[2]) begin
                stream_skew <= HWDATA[0];
                max_chunks <= HWDATA[15:8];
            end
            if (write_enable[3]) frame_last0 <= HWDATA[15:0];
            if (write_enable[4]) frame_last1 <= HWDATA[15:0];
            if (write_enable[5]) frame_last2 <= HWDATA[15:0];
            if (write_enable[6]) burst_window_last <= HWDATA[21:0];
            if (write_enable[7]) burst_active_last <= HWDATA[21:0];
        end
    end
endmodule
