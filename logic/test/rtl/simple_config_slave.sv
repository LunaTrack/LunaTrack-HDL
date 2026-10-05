// Headless-only stopped-state configuration and completion-count readback.
// The surrounding AG32 decoder selects the 0x60000000 window; this block
// decodes only the low local word-address bits. Callers provide aligned,
// in-range accesses and issue configuration writes only while capture is
// stopped. HREADYOUT is low for two SYSCLKs after an accepted transfer.
module SIMPLE_CONFIG_SLAVE(
    input logic SYSCLK,
    input logic nRST,
    input logic [1:0] HTRANS,
    input logic HREADY,
    input logic HWRITE,
    input logic [31:0] HADDR,
    input logic [31:0] HWDATA,
    input logic writer_resetn,
    input logic [2:0] chunk_events,
    output logic [15:0] period_cycles,
    output logic stream_skew,
    output logic [7:0] max_chunks,
    output logic [15:0] frame_last0,
    output logic [15:0] frame_last1,
    output logic [15:0] frame_last2,
    output logic HREADYOUT,
    output logic HRESP,
    output logic [31:0] HRDATA
);
    logic data_pending, publish_pending, transfer_is_write;
    logic [3:0] transfer_word;
    logic [9:0] completed_low [0:2];
    logic [9:0] completed_high [0:2];
    logic [2:0] carry_at_wrap;
    logic [2:0] raw_event;
    logic previous_clear;
    wire [2:0] event_pulse;
    logic [2:0] previous_chunks;
    logic previous_writer_active;
    logic [19:0] read_snapshot;

    wire [19:0] completed_chunks [0:2];
    wire accepted = HREADY && HTRANS[1];
    wire clear_counts = data_pending && transfer_is_write &&
                        transfer_word == 4'd5;

    assign HRESP = 1'b0;
    assign event_pulse = raw_event & {3{!previous_clear}};

    genvar stream_index;
    generate
        for (stream_index = 0; stream_index < 3; stream_index++) begin : g_completed_count
            assign completed_chunks[stream_index] = {
                completed_high[stream_index], completed_low[stream_index]
            };
        end
    endgenerate

    // Sample GPIO toggles independently from the clear path. The registered
    // clear suppressor preserves the event_pulse visibility and counter
    // priority while keeping config decode out of raw event qualification.
    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            previous_chunks <= 3'b000;
            previous_writer_active <= 1'b0;
            raw_event <= 3'b000;
            previous_clear <= 1'b0;
        end else begin
            previous_chunks <= chunk_events;
            previous_writer_active <= writer_resetn;
            previous_clear <= clear_counts;

            for (integer stream = 0; stream < 3; stream++) begin
                raw_event[stream] <= writer_resetn &&
                    previous_writer_active &&
                    (chunk_events[stream] != previous_chunks[stream]);
            end
        end
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            for (integer stream = 0; stream < 3; stream++) begin
                completed_low[stream] <= 10'd0;
                completed_high[stream] <= 10'd0;
                carry_at_wrap[stream] <= 1'b0;
            end
        end else begin
            for (integer stream = 0; stream < 3; stream++) begin
                // Clear takes effect at the registered publish/ACK edge.
                // The caller cannot accept the next read until HREADYOUT
                // returns high on this edge.
                if (previous_clear) begin
                    completed_low[stream] <= 10'd0;
                    completed_high[stream] <= 10'd0;
                    carry_at_wrap[stream] <= 1'b0;
                end else begin
                    if (event_pulse[stream]) begin
                        completed_low[stream] <= completed_low[stream] + 10'd1;
                        if (carry_at_wrap[stream])
                            completed_high[stream] <= completed_high[stream] + 10'd1;
                        carry_at_wrap[stream] <= completed_low[stream] == 10'd1022;
                    end else begin
                        carry_at_wrap[stream] <= completed_low[stream] == 10'd1023;
                    end
                end
            end
        end
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            data_pending <= 1'b0;
            publish_pending <= 1'b0;
            transfer_is_write <= 1'b0;
            transfer_word <= 4'd0;
            read_snapshot <= 20'd0;
            HRDATA <= 32'd0;
            HREADYOUT <= 1'b1;
        end else begin
            if (data_pending) begin
                data_pending <= 1'b0;
                publish_pending <= 1'b1;
                if (!transfer_is_write) begin
                    case (transfer_word)
                        4'd6: read_snapshot <= completed_chunks[0];
                        4'd7: read_snapshot <= completed_chunks[1];
                        4'd8: read_snapshot <= completed_chunks[2];
                        default: read_snapshot <= 20'd0;
                    endcase
                end
            end

            if (publish_pending) begin
                publish_pending <= 1'b0;
                HREADYOUT <= 1'b1;
                if (!transfer_is_write)
                    HRDATA <= {12'd0, read_snapshot};
            end

            if (accepted) begin
                transfer_is_write <= HWRITE;
                transfer_word <= HADDR[5:2];
                data_pending <= 1'b1;
                HREADYOUT <= 1'b0;
            end
        end
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            period_cycles <= 16'd2560;
            stream_skew <= 1'b0;
            max_chunks <= 8'd0;
            frame_last0 <= 16'd15832;
            frame_last1 <= 16'd15832;
            frame_last2 <= 16'd15832;
        end else if (data_pending && transfer_is_write) begin
            case (transfer_word)
                4'd0: period_cycles <= HWDATA[15:0];
                4'd1: begin
                    stream_skew <= HWDATA[0];
                    max_chunks <= HWDATA[15:8];
                end
                4'd2: frame_last0 <= HWDATA[15:0];
                4'd3: frame_last1 <= HWDATA[15:0];
                4'd4: frame_last2 <= HWDATA[15:0];
                default: ;
            endcase
        end
    end

`ifdef SIMPLE_CONFIG_SIM_CHECKS
    always @(posedge SYSCLK) begin
        if (clear_counts && event_pulse != 3'b000)
            $display("SIMPLE_CONFIG clear suppressed pending event pulse");
        if (nRST && !HREADYOUT && !data_pending && !publish_pending)
            $fatal(1, "SIMPLE_CONFIG response state lost its transfer");
    end
`endif
endmodule
