`timescale 1ns/1ps
module TB_DIAGNOSTIC_WRITE_PIPELINE;
    logic SYSCLK = 0;
    always #5 SYSCLK = ~SYSCLK;
    logic nRST = 1;
    logic [1:0] HTRANS = 0;
    logic HREADY = 1;
    logic HWRITE = 0;
    logic [31:0] HADDR = 0;
    logic [2:0] HSIZE = 3'd2;
    logic [31:0] HWDATA = 0;
    logic [1:0] capture_state = 0;
    logic capture_stopped = 1;
    wire [15:0] cadence_reload_short;
    wire [7:0] rate_remainder, rate_denominator;
    wire stream_skew;
    wire [15:0] frame_words0, frame_words1, frame_words2;
    wire [21:0] burst_window_last, burst_active_last;
    wire [7:0] max_chunks;
    wire HREADYOUT, HRESP;
    wire [31:0] HRDATA;

    MEM_AHB_DIAGNOSTIC_SLAVE dut(
        .SYSCLK(SYSCLK), .nRST(nRST), .HTRANS(HTRANS), .HREADY(HREADY),
        .HWRITE(HWRITE), .HADDR(HADDR), .HSIZE(HSIZE), .HWDATA(HWDATA),
        .XCLK_PERIOD(32'd8), .capture_state(capture_state),
        .capture_stopped(capture_stopped), .writer_resetn(1'b1),
        .chunk_events(3'd0), .produced_words(32'd0),
        .frame_count0(16'd0), .frame_count1(16'd0), .frame_count2(16'd0),
        .cadence_reload_short(cadence_reload_short),
        .rate_remainder(rate_remainder), .rate_denominator(rate_denominator),
        .stream_skew(stream_skew), .frame_words0(frame_words0),
        .frame_words1(frame_words1), .frame_words2(frame_words2),
        .burst_window_last(burst_window_last), .burst_active_last(burst_active_last),
        .max_chunks(max_chunks), .HREADYOUT(HREADYOUT), .HRESP(HRESP), .HRDATA(HRDATA)
    );

    task automatic reset_now;
        begin
            HTRANS = 0;
            HWRITE = 0;
            HWDATA = 0;
            HREADY = 1;
            capture_state = 0;
            capture_stopped = 1;
            nRST = 0;
            #0.2;
            if (HREADYOUT !== 1'b1 || dut.transfer_stage1_pending !== 1'b0 ||
                dut.transfer_stage2_pending !== 1'b0 ||
                dut.write_response_pending !== 1'b0)
                $fatal(1, "reset did not abort pending diagnostic transfer");
            repeat (2) @(posedge SYSCLK);
            @(negedge SYSCLK); nRST = 1;
            @(posedge SYSCLK); #0.2;
        end
    endtask

    task automatic start_write(input integer byte_offset, input logic [31:0] data);
        begin
            while (HREADYOUT !== 1'b1 || HREADY !== 1'b1) @(negedge SYSCLK);
            @(negedge SYSCLK);
            HTRANS = 2'b10;
            HWRITE = 1;
            HADDR = 32'h60000000 + byte_offset;
            @(posedge SYSCLK); #0.2;
            if (dut.transfer_stage1_pending !== 1'b1 || HREADYOUT !== 1'b0)
                $fatal(1, "write address did not enter stage one");
            @(negedge SYSCLK);
            HTRANS = 0;
            HWRITE = 0;
            HWDATA = data;
        end
    endtask

    task automatic finish_write;
        integer waits;
        begin
            waits = 0;
            while (HREADYOUT !== 1'b1 && waits < 8) begin
                @(negedge SYSCLK); waits = waits + 1;
            end
            if (HREADYOUT !== 1'b1 || waits != 2 ||
                dut.write_response_pending !== 1'b1)
                $fatal(1, "write pipeline wait/response mismatch waits=%0d", waits);
            @(posedge SYSCLK); #0.2;
            @(negedge SYSCLK); HWDATA = 0;
        end
    endtask

    task automatic write_register(input integer byte_offset, input logic [31:0] data);
        logic [31:0] encoded;
        begin
            encoded = encode_mmio_value(byte_offset, data);
            start_write(byte_offset, encoded);
            finish_write();
        end
    endtask

    function automatic logic [31:0] encode_mmio_value(
        input integer byte_offset,
        input logic [31:0] raw_value
    );
        begin
            case (byte_offset & 8'hFF)
                8'h10: encode_mmio_value = raw_value[15:0] == 0 ? 32'd0 :
                    {16'd0, raw_value[15:0] - 16'd1};
                8'h2C, 8'h30: encode_mmio_value =
                    {10'd0, raw_value[21:0] - 22'd1};
                default: encode_mmio_value = raw_value;
            endcase
        end
    endfunction

    task automatic read_register(input integer byte_offset, output logic [31:0] data);
        integer waits;
        begin
            while (HREADYOUT !== 1'b1 || HREADY !== 1'b1) @(negedge SYSCLK);
            @(negedge SYSCLK);
            HTRANS = 2'b10;
            HWRITE = 0;
            HADDR = 32'h60000000 + byte_offset;
            @(posedge SYSCLK); #0.2;
            @(negedge SYSCLK); HTRANS = 0;
            waits = 0;
            while (HREADYOUT !== 1'b1 && waits < 8) begin
                @(negedge SYSCLK); waits = waits + 1;
            end
            if (HREADYOUT !== 1'b1 || waits != 2)
                $fatal(1, "read pipeline wait mismatch waits=%0d", waits);
            data = HRDATA;
        end
    endtask

    logic [31:0] readback;
    initial begin
        #1 nRST = 0;
        repeat (2) @(posedge SYSCLK);
        @(negedge SYSCLK); nRST = 1;
        @(posedge SYSCLK); #0.2;

        // The pipeline completes both stages while external HREADY is LOW.
        // It must hold the write and permission decision until HREADY returns.
        capture_stopped = 0;
        capture_state = 1;
        start_write('h10, 32'd63);
        HREADY = 0;
        @(posedge SYSCLK); #0.2;
        if (HREADYOUT !== 1'b0 || cadence_reload_short !== 16'd2559)
            $fatal(1, "write changed configuration during stage one");
        @(posedge SYSCLK); #0.2;
        if (HREADYOUT !== 1'b1 || dut.write_response_pending !== 1'b1 ||
            cadence_reload_short !== 16'd2559)
            $fatal(1, "write did not wait for external HREADY after stage two");
        repeat (2) begin
            @(posedge SYSCLK); #0.2;
            if (cadence_reload_short !== 16'd2559 ||
                dut.write_response_pending !== 1'b1)
                $fatal(1, "stalled write committed before aggregate HREADY");
        end
        @(negedge SYSCLK); capture_stopped = 1; capture_state = 0; HREADY = 1;
        @(posedge SYSCLK); #0.2;
        if (cadence_reload_short !== 16'd63 || dut.write_response_pending !== 1'b0)
            $fatal(1, "late STOPPED permission did not commit the buffered write");
        @(negedge SYSCLK); HWDATA = 0;

        // Permission is checked at commit: a transfer that becomes RUNNING
        // while externally stalled is rejected exactly once.
        start_write('h20, 32'h12345678);
        HREADY = 0;
        @(posedge SYSCLK); #0.2;
        @(posedge SYSCLK); #0.2;
        if (HREADYOUT !== 1'b1 || dut.write_response_pending !== 1'b1)
            $fatal(1, "permission test did not reach buffered response");
        @(negedge SYSCLK); capture_stopped = 0; capture_state = 1; HREADY = 1;
        @(posedge SYSCLK); #0.2;
        if (frame_words0 !== 16'd15833 || dut.rejected_writes !== 8'd1)
            $fatal(1, "live RUNNING permission did not reject once");
        repeat (3) @(posedge SYSCLK);
        #0.2;
        if (dut.rejected_writes !== 8'd1)
            $fatal(1, "buffered write rejection repeated");
        @(negedge SYSCLK); HWDATA = 0; capture_stopped = 1; capture_state = 0;

        // Reset aborts without a late commit/rejection during each pipeline
        // phase: address/stage one, captured-data/stage two, and response wait.
        start_write('h20, 32'h11112222);
        reset_now();
        if (frame_words0 !== 16'd15833 || dut.rejected_writes !== 8'd0)
            $fatal(1, "stage-one reset did not abort write");

        start_write('h20, 32'h33334444);
        @(posedge SYSCLK); #0.2;
        if (dut.transfer_stage2_pending !== 1'b1)
            $fatal(1, "stage-two reset setup did not advance");
        reset_now();
        if (frame_words0 !== 16'd15833 || dut.rejected_writes !== 8'd0)
            $fatal(1, "stage-two reset did not abort write");

        start_write('h3C, 32'd77);
        HREADY = 0;
        @(posedge SYSCLK); #0.2;
        @(posedge SYSCLK); #0.2;
        if (dut.write_response_pending !== 1'b1)
            $fatal(1, "response reset setup did not reach response wait");
        reset_now();
        if (dut.rejected_writes !== 8'd0)
            $fatal(1, "reset during response wait counted a rejection");

        // A write may commit on the same edge as the next address capture;
        // the next write's later data stage must not overwrite the old value.
        start_write('h10, 32'd63);
        @(posedge SYSCLK); #0.2;
        @(posedge SYSCLK); #0.2;
        @(negedge SYSCLK);
        HTRANS = 2'b10; HWRITE = 1; HADDR = 32'h60000020;
        @(posedge SYSCLK); #0.2;
        if (cadence_reload_short !== 16'd63 || frame_words0 !== 16'd15833)
            $fatal(1, "adjacent write commit used the following address/data");
        @(negedge SYSCLK); HTRANS = 0; HWRITE = 0; HWDATA = 32'h12345678;
        @(posedge SYSCLK); #0.2;
        @(posedge SYSCLK); #0.2;
        @(posedge SYSCLK); #0.2;
        if (frame_words0 !== 16'h5678)
            $fatal(1, "adjacent write lost its own buffered data");
        @(negedge SYSCLK); HWDATA = 0;

        // Repeat with a read accepted on the old write commit edge. The read
        // must observe the newly committed register through its normal stages.
        start_write('h10, 32'd84);
        @(posedge SYSCLK); #0.2;
        @(posedge SYSCLK); #0.2;
        @(negedge SYSCLK); HTRANS = 2'b10; HWRITE = 0; HADDR = 32'h60000010;
        @(posedge SYSCLK); #0.2;
        if (cadence_reload_short !== 16'd84)
            $fatal(1, "write did not commit alongside following read address");
        @(negedge SYSCLK); HTRANS = 0;
        @(posedge SYSCLK); #0.2;
        @(posedge SYSCLK); #0.2;
        if (HRDATA !== 32'd84 || HREADYOUT !== 1'b1)
            $fatal(1, "adjacent write/read used stale buffered data");

        // Public MMIO values remain reversible at arithmetic endpoints.
        write_register('h10, 32'd0);
        read_register('h10, readback);
        if (readback !== 32'd0) $fatal(1, "period zero round trip");
        write_register('h10, 32'd1);
        read_register('h10, readback);
        if (readback !== 32'd0) $fatal(1, "period one preload round trip");
        write_register('h10, 32'd65535);
        read_register('h10, readback);
        if (readback !== 32'd65534) $fatal(1, "period maximum preload round trip");
        write_register('h2C, 32'd0);
        read_register('h2C, readback);
        if (readback !== 32'h003fffff) $fatal(1, "burst zero terminal round trip");
        write_register('h2C, 32'h003fffff);
        read_register('h2C, readback);
        if (readback !== 32'h003ffffe) $fatal(1, "burst maximum terminal round trip");

        $display("DIAGNOSTIC WRITE PIPELINE PASS: two-stage buffer, external stalls, live permission, reset abort, adjacent transfers and arithmetic endpoints");
        $finish;
    end
endmodule
