// Headless-only register bank. Production capture uses a GPIO handshake.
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
    output logic producer_config_settled,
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
    logic [5:0] address_snapshot;
    logic transfer_stage1_pending;
    logic transfer_stage2_pending;
    logic response_publish_pending;
    logic transfer_is_write;
    logic read_response_pending;
    logic write_response_pending;
    logic write_apply_pending;
    logic write_reject_pending;
    logic config_settle_pending;
    logic [20:0] register_select;
    logic [31:0] shared_data_buffer;
    logic [15:0] read_narrow_snapshot;
    logic [31:0] cycle_count;
    logic [19:0] completed_chunks [0:2];
    logic [23:0] completed_at [0:2];
    logic [2:0] previous_chunks;
    logic [7:0] rejected_writes;
    wire accepted = HREADY && HTRANS[1];

    localparam logic [20:0] SEL_XCLK = 21'h000001;
    localparam logic [20:0] SEL_CAPTURE_STATE = 21'h000002;
    localparam logic [20:0] SEL_SIGNATURE = 21'h000004;
    localparam logic [20:0] SEL_CYCLE_COUNT = 21'h000008;
    localparam logic [20:0] SEL_PERIOD = 21'h000010;
    localparam logic [20:0] SEL_REMAINDER = 21'h000020;
    localparam logic [20:0] SEL_DENOMINATOR = 21'h000040;
    localparam logic [20:0] SEL_STREAM_SKEW = 21'h000080;
    localparam logic [20:0] SEL_FRAME_LAST0 = 21'h000100;
    localparam logic [20:0] SEL_FRAME_LAST1 = 21'h000200;
    localparam logic [20:0] SEL_FRAME_LAST2 = 21'h000400;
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
                6'h08: decode_register_select = SEL_FRAME_LAST0;
                6'h09: decode_register_select = SEL_FRAME_LAST1;
                6'h0A: decode_register_select = SEL_FRAME_LAST2;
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

    function automatic logic [31:0] read_wide_selected(
        input logic [20:0] selected
    );
        begin
            read_wide_selected =
                ({32{selected[0]}} & XCLK_PERIOD) |
                ({32{selected[3]}} & cycle_count) |
                ({32{selected[11]}} & {10'd0, burst_window_last}) |
                ({32{selected[12]}} & {10'd0, burst_active_last}) |
                ({32{selected[15]}} & {12'd0, completed_chunks[0]}) |
                ({32{selected[16]}} & {12'd0, completed_chunks[1]}) |
                ({32{selected[17]}} & {12'd0, completed_chunks[2]}) |
                ({32{selected[18]}} & {8'd0, completed_at[0]}) |
                ({32{selected[19]}} & {8'd0, completed_at[1]}) |
                ({32{selected[20]}} & {8'd0, completed_at[2]});
        end
    endfunction

    function automatic logic [15:0] read_narrow_selected(
        input logic [20:0] selected
    );
        begin
            read_narrow_selected =
                ({16{selected[1]}} & {14'd0, capture_state}) |
                ({16{selected[4]}} & cadence_reload_short) |
                ({16{selected[5]}} & {8'd0, rate_remainder}) |
                ({16{selected[6]}} & {8'd0, rate_denominator}) |
                ({16{selected[7]}} & {15'd0, stream_skew}) |
                ({16{selected[8]}} & frame_last0) |
                ({16{selected[9]}} & frame_last1) |
                ({16{selected[10]}} & frame_last2) |
                ({16{selected[13]}} & {8'd0, max_chunks}) |
                ({16{selected[14]}} & {8'd0, rejected_writes});
        end
    endfunction

    assign HRESP = 1'b0;
    assign producer_config_settled =
        !(write_response_pending || write_apply_pending ||
          write_reject_pending || config_settle_pending ||
          (transfer_is_write &&
           (transfer_stage1_pending || transfer_stage2_pending ||
            response_publish_pending)));

    always_ff @(posedge SYSCLK) begin
        address_snapshot <= HADDR[7:2];
    end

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
            transfer_stage1_pending <= 1'b0;
            transfer_stage2_pending <= 1'b0;
            response_publish_pending <= 1'b0;
            transfer_is_write <= 1'b0;
            read_response_pending <= 1'b0;
            write_response_pending <= 1'b0;
            write_apply_pending <= 1'b0;
            write_reject_pending <= 1'b0;
            config_settle_pending <= 1'b0;
            register_select <= 0;
            shared_data_buffer <= 0;
            read_narrow_snapshot <= 0;
            HRDATA <= 0;
            HREADYOUT <= 1'b1;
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
            rejected_writes <= 0;
        end else begin
            if (transfer_stage1_pending) begin
                register_select <= decode_register_select(address_snapshot);
                if (transfer_is_write)
                    shared_data_buffer <= HWDATA;
                transfer_stage1_pending <= 1'b0;
                transfer_stage2_pending <= 1'b1;
            end

            if (transfer_stage2_pending) begin
                if (transfer_is_write) begin
                    HREADYOUT <= 1'b1;
                    write_response_pending <= 1'b1;
                end else begin
                    shared_data_buffer <= read_wide_selected(register_select);
                    read_narrow_snapshot <= read_narrow_selected(register_select);
                    response_publish_pending <= 1'b1;
                end
                transfer_stage2_pending <= 1'b0;
            end

            if (response_publish_pending) begin
                response_publish_pending <= 1'b0;
                HREADYOUT <= 1'b1;
                if (transfer_is_write) begin
                    write_response_pending <= 1'b1;
                end else begin
                    HRDATA <= shared_data_buffer |
                              {16'd0, read_narrow_snapshot} |
                              ({32{register_select[2]}} & 32'h484C0003);
                    read_response_pending <= 1'b1;
                end
            end

            if (read_response_pending && HREADY)
                read_response_pending <= 1'b0;

            if (write_response_pending && HREADY) begin
                write_response_pending <= 1'b0;
                if (capture_stopped && capture_state == 2'd0) begin
                    write_apply_pending <= 1'b1;
                    config_settle_pending <= 1'b1;
                end else begin
                    write_reject_pending <= 1'b1;
                end
            end

            if (write_apply_pending) begin
                if (register_select[4]) cadence_reload_short <= shared_data_buffer[15:0];
                if (register_select[5]) rate_remainder <= shared_data_buffer[7:0];
                if (register_select[6]) rate_denominator <= shared_data_buffer[7:0];
                if (register_select[7]) stream_skew <= shared_data_buffer[0];
                if (register_select[8]) frame_last0 <= shared_data_buffer[15:0];
                if (register_select[9]) frame_last1 <= shared_data_buffer[15:0];
                if (register_select[10]) frame_last2 <= shared_data_buffer[15:0];
                if (register_select[11]) burst_window_last <= shared_data_buffer[21:0];
                if (register_select[12]) burst_active_last <= shared_data_buffer[21:0];
                if (register_select[13]) max_chunks <= shared_data_buffer[7:0];
                if (!(|register_select[13:4]))
                    rejected_writes <= rejected_writes + 1'b1;
                write_apply_pending <= 1'b0;
            end

            if (write_reject_pending) begin
                rejected_writes <= rejected_writes + 1'b1;
                write_reject_pending <= 1'b0;
            end

            if (config_settle_pending && !write_apply_pending)
                config_settle_pending <= 1'b0;

            if (accepted) begin
                transfer_is_write <= HWRITE;
                transfer_stage1_pending <= 1'b1;
                HREADYOUT <= 1'b0;
            end
        end
    end
endmodule
