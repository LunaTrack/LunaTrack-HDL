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

    wire producer_config_settled;
    wire [15:0] cadence_reload_short;
    wire [7:0] rate_remainder;
    wire [7:0] rate_denominator;
    wire stream_skew;
    wire [15:0] frame_last0;
    wire [15:0] frame_last1;
    wire [15:0] frame_last2;
    wire [21:0] burst_window_last;
    wire [21:0] burst_active_last;
    wire [7:0] max_chunks;
    wire HREADYOUT;
    wire HRESP;
    wire [31:0] HRDATA;

    MEM_AHB_DIAGNOSTIC_SLAVE dut(
        .SYSCLK(SYSCLK),
        .nRST(nRST),
        .HTRANS(HTRANS),
        .HREADY(HREADY),
        .HWRITE(HWRITE),
        .HADDR(HADDR),
        .HSIZE(HSIZE),
        .HWDATA(HWDATA),
        .XCLK_PERIOD(32'd8),
        .capture_state(capture_state),
        .capture_stopped(capture_stopped),
        .writer_resetn(1'b1),
        .chunk_events(3'd0),
        .produced_words(32'd0),
        .frame_count0(16'd0),
        .frame_count1(16'd0),
        .frame_count2(16'd0),
        .producer_config_settled(producer_config_settled),
        .cadence_reload_short(cadence_reload_short),
        .rate_remainder(rate_remainder),
        .rate_denominator(rate_denominator),
        .stream_skew(stream_skew),
        .frame_last0(frame_last0),
        .frame_last1(frame_last1),
        .frame_last2(frame_last2),
        .burst_window_last(burst_window_last),
        .burst_active_last(burst_active_last),
        .max_chunks(max_chunks),
        .HREADYOUT(HREADYOUT),
        .HRESP(HRESP),
        .HRDATA(HRDATA)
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
            if (HREADYOUT !== 1'b1 ||
                dut.transfer_stage1_pending !== 1'b0 ||
                dut.transfer_stage2_pending !== 1'b0 ||
                dut.response_publish_pending !== 1'b0 ||
                dut.write_response_pending !== 1'b0 ||
                dut.write_apply_pending !== 1'b0 ||
                dut.write_reject_pending !== 1'b0 ||
                dut.read_response_pending !== 1'b0)
                $fatal(1, "global reset did not abort all pending diagnostic work");
            if (cadence_reload_short !== 16'd2559 ||
                rate_remainder !== 8'd0 || rate_denominator !== 8'd1 ||
                stream_skew !== 1'b0 || frame_last0 !== 16'd15832 ||
                frame_last1 !== 16'd15832 || frame_last2 !== 16'd15832 ||
                burst_window_last !== 22'h3fffff ||
                burst_active_last !== 22'h3fffff || max_chunks !== 8'd0 ||
                dut.rejected_writes !== 8'd0)
                $fatal(1, "global reset did not restore the complete diagnostic bank");
            repeat (2) @(posedge SYSCLK);
            @(negedge SYSCLK);
            nRST = 1;
            @(posedge SYSCLK);
            #0.2;
        end
    endtask

    task automatic start_write(
        input integer byte_offset,
        input logic [31:0] data
    );
        begin
            while (HREADYOUT !== 1'b1 || HREADY !== 1'b1 ||
                   producer_config_settled !== 1'b1)
                @(negedge SYSCLK);
            @(negedge SYSCLK);
            HTRANS = 2'b10;
            HWRITE = 1'b1;
            HADDR = 32'h60000000 + byte_offset;
            HWDATA = 0;
            @(posedge SYSCLK);
            #0.2;
            if (dut.transfer_stage1_pending !== 1'b1 || HREADYOUT !== 1'b0)
                $fatal(1, "write address did not enter registered stage one");
            @(negedge SYSCLK);
            HTRANS = 0;
            HWRITE = 0;
            HWDATA = data;
        end
    endtask

    task automatic start_read(input integer byte_offset);
        begin
            while (HREADYOUT !== 1'b1 || HREADY !== 1'b1)
                @(negedge SYSCLK);
            @(negedge SYSCLK);
            HTRANS = 2'b10;
            HWRITE = 1'b0;
            HADDR = 32'h60000000 + byte_offset;
            @(posedge SYSCLK);
            #0.2;
            if (dut.transfer_stage1_pending !== 1'b1 || HREADYOUT !== 1'b0)
                $fatal(1, "read address did not enter registered stage one");
            @(negedge SYSCLK);
            HTRANS = 0;
            HWRITE = 0;
        end
    endtask

    task automatic wait_write_response;
        integer waits;
        begin
            waits = 0;
            while (HREADYOUT !== 1'b1 && waits < 8) begin
                @(negedge SYSCLK);
                waits = waits + 1;
            end
            if (HREADYOUT !== 1'b1 || waits != 2 ||
                dut.write_response_pending !== 1'b1)
                $fatal(1, "write wait/response mismatch waits=%0d", waits);
        end
    endtask

    task automatic wait_read_response;
        integer waits;
        begin
            waits = 0;
            while (HREADYOUT !== 1'b1 && waits < 8) begin
                @(negedge SYSCLK);
                waits = waits + 1;
            end
            if (HREADYOUT !== 1'b1 || waits != 3 ||
                dut.read_response_pending !== 1'b1)
                $fatal(1, "read wait/response mismatch waits=%0d", waits);
        end
    endtask

    function automatic logic [31:0] encode_mmio_value(
        input integer byte_offset,
        input logic [31:0] raw_value
    );
        begin
            case (byte_offset & 8'hFF)
                8'h10: encode_mmio_value = raw_value[15:0] == 16'd0 ? 32'd0 :
                    {16'd0, raw_value[15:0] - 16'd1};
                8'h2C, 8'h30: encode_mmio_value =
                    {10'd0, raw_value[21:0] - 22'd1};
                default: encode_mmio_value = raw_value;
            endcase
        end
    endfunction

    task automatic write_register(
        input integer byte_offset,
        input logic [31:0] public_value
    );
        begin
            start_write(byte_offset, encode_mmio_value(byte_offset, public_value));
            wait_write_response();
            @(posedge SYSCLK);
            #0.2;
            if (dut.write_response_pending !== 1'b0 ||
                dut.write_apply_pending !== 1'b1)
                $fatal(1, "STOPPED write did not latch its completion decision");
            @(posedge SYSCLK);
            #0.2;
            if (dut.write_apply_pending !== 1'b0)
                $fatal(1, "configuration did not apply one clock after completion");
            @(posedge SYSCLK);
            #0.2;
            if (producer_config_settled !== 1'b1)
                $fatal(1, "producer configuration settlement fence did not clear");
            @(negedge SYSCLK);
            HWDATA = 0;
        end
    endtask

    task automatic read_register(
        input integer byte_offset,
        output logic [31:0] data
    );
        begin
            start_read(byte_offset);
            wait_read_response();
            data = HRDATA;
            @(posedge SYSCLK);
            #0.2;
            if (dut.read_response_pending !== 1'b0)
                $fatal(1, "read response did not retire on aggregate HREADY");
        end
    endtask

    logic [31:0] readback;
    logic [31:0] cycle_snapshot;
    logic [31:0] cycle_before_stall;
    initial begin
        #1;
        reset_now();

        read_register('h08, readback);
        if (readback !== 32'h484C0003)
            $fatal(1, "diagnostic ABI3 signature mismatch");

        // ABI3 cadence and burst terminals retain the public inverse encoding.
        write_register('h10, 32'd0);
        read_register('h10, readback);
        if (readback !== 32'd0) $fatal(1, "period zero preload round trip");
        write_register('h10, 32'd1);
        read_register('h10, readback);
        if (readback !== 32'd0) $fatal(1, "period one preload round trip");
        write_register('h10, 32'd65535);
        read_register('h10, readback);
        if (readback !== 32'd65534) $fatal(1, "period maximum preload round trip");
        write_register('h2C, 32'd0);
        read_register('h2C, readback);
        if (readback !== 32'h003fffff) $fatal(1, "burst-window zero terminal round trip");
        write_register('h2C, 32'h003fffff);
        read_register('h2C, readback);
        if (readback !== 32'h003ffffe) $fatal(1, "burst-window maximum terminal round trip");
        write_register('h30, 32'd0);
        read_register('h30, readback);
        if (readback !== 32'h003fffff) $fatal(1, "burst-active zero terminal round trip");
        write_register('h30, 32'h003fffff);
        read_register('h30, readback);
        if (readback !== 32'h003ffffe) $fatal(1, "burst-active maximum terminal round trip");

        // Frame registers now store MCU-supplied terminal values directly.
        write_register('h20, 32'd0);
        write_register('h24, 32'd1);
        write_register('h28, 32'h0000ffff);
        if (frame_last0 !== 16'd0 || frame_last1 !== 16'd1 ||
            frame_last2 !== 16'hffff)
            $fatal(1, "frame-terminal write ports did not preserve ABI3 values");
        read_register('h20, readback);
        if (readback !== 32'd0) $fatal(1, "FRAME_LAST0 zero round trip");
        read_register('h24, readback);
        if (readback !== 32'd1) $fatal(1, "FRAME_LAST1 one round trip");
        read_register('h28, readback);
        if (readback !== 32'h0000ffff) $fatal(1, "FRAME_LAST2 maximum round trip");

        // External HREADY holds a response. STOPPED permission is sampled only
        // when that response completes, and the decision survives later changes.
        reset_now();
        capture_stopped = 0;
        capture_state = 2'd2;
        start_write('h10, 32'd63);
        HREADY = 0;
        repeat (3) begin
            @(posedge SYSCLK);
            #0.2;
        end
        if (HREADYOUT !== 1'b1 || dut.write_response_pending !== 1'b1 ||
            cadence_reload_short !== 16'd2559 ||
            dut.write_apply_pending !== 1'b0 || dut.write_reject_pending !== 1'b0)
            $fatal(1, "stalled write changed configuration or sampled permission early");
        @(negedge SYSCLK);
        capture_stopped = 1;
        capture_state = 2'd0;
        HREADY = 1;
        @(posedge SYSCLK);
        #0.2;
        if (dut.write_response_pending !== 1'b0 ||
            dut.write_apply_pending !== 1'b1 ||
            cadence_reload_short !== 16'd2559)
            $fatal(1, "ACK did not latch STOPPED apply before the next edge");
        @(negedge SYSCLK);
        capture_stopped = 0;
        capture_state = 2'd2;
        @(posedge SYSCLK);
        #0.2;
        if (cadence_reload_short !== 16'd63 ||
            dut.write_apply_pending !== 1'b0 ||
            producer_config_settled !== 1'b0)
            $fatal(1, "post-ACK permission change altered or delayed the apply decision");
        @(posedge SYSCLK);
        #0.2;
        if (producer_config_settled !== 1'b1)
            $fatal(1, "delayed apply did not release the producer settlement fence");

        // The opposite permission transition latches rejection at ACK; changing
        // back to STOPPED cannot turn it into an apply or suppress its one count.
        reset_now();
        start_write('h20, 32'h00000001);
        HREADY = 0;
        repeat (3) begin
            @(posedge SYSCLK);
            #0.2;
        end
        if (dut.write_response_pending !== 1'b1 || frame_last0 !== 16'd15832 ||
            dut.rejected_writes !== 8'd0)
            $fatal(1, "externally stalled write applied or rejected before ACK");
        @(negedge SYSCLK);
        capture_stopped = 0;
        capture_state = 2'd1;
        HREADY = 1;
        @(posedge SYSCLK);
        #0.2;
        if (dut.write_reject_pending !== 1'b1 ||
            dut.write_apply_pending !== 1'b0 ||
            dut.rejected_writes !== 8'd0 || frame_last0 !== 16'd15832)
            $fatal(1, "RUNNING permission was not latched at the ACK edge");
        @(negedge SYSCLK);
        capture_stopped = 1;
        capture_state = 2'd0;
        @(posedge SYSCLK);
        #0.2;
        if (dut.write_reject_pending !== 1'b0 ||
            dut.rejected_writes !== 8'd1 || frame_last0 !== 16'd15832)
            $fatal(1, "post-ACK STOPPED change altered the rejection decision");
        repeat (3) begin
            @(posedge SYSCLK);
            #0.2;
            if (dut.rejected_writes !== 8'd1)
                $fatal(1, "latched rejection counted more than once");
        end

        // Asynchronous global reset aborts stage one, stage two, response wait,
        // and the edge between ACK decision and local configuration application.
        reset_now();
        start_write('h20, 32'h11112222);
        reset_now();

        start_write('h20, 32'h33334444);
        @(posedge SYSCLK);
        #0.2;
        if (dut.transfer_stage2_pending !== 1'b1)
            $fatal(1, "stage-two reset setup did not advance");
        reset_now();

        start_write('h38, 32'd77);
        HREADY = 0;
        repeat (2) begin
            @(posedge SYSCLK);
            #0.2;
        end
        if (dut.write_response_pending !== 1'b1 || HREADYOUT !== 1'b1)
            $fatal(1, "response-reset setup did not reach the stalled response");
        reset_now();

        start_write('h20, 32'h55556666);
        wait_write_response();
        @(posedge SYSCLK);
        #0.2;
        if (dut.write_apply_pending !== 1'b1 || frame_last0 !== 16'd15832)
            $fatal(1, "post-ACK reset setup did not reach pre-apply state");
        reset_now();
        repeat (3) begin
            @(posedge SYSCLK);
            #0.2;
            if (frame_last0 !== 16'd15832 || dut.rejected_writes !== 8'd0)
                $fatal(1, "reset allowed an aborted command to reappear");
        end

        // Accept a following write on the old write's ACK edge. NBA ownership
        // must apply the old selector and buffer, then capture the new command.
        start_write('h10, 32'h00000055);
        wait_write_response();
        HTRANS = 2'b10;
        HWRITE = 1'b1;
        HADDR = 32'h60000020;
        @(posedge SYSCLK);
        #0.2;
        if (dut.write_apply_pending !== 1'b1 ||
            dut.transfer_stage1_pending !== 1'b1 ||
            dut.register_select[4] !== 1'b1 ||
            dut.shared_data_buffer !== 32'h00000055 ||
            HREADYOUT !== 1'b0)
            $fatal(1, "ACK-edge next address displaced the preceding write ownership");
        @(negedge SYSCLK);
        HTRANS = 0;
        HWRITE = 0;
        HWDATA = 32'h0000a55a;
        @(posedge SYSCLK);
        #0.2;
        if (cadence_reload_short !== 16'h0055 ||
            frame_last0 !== 16'd15832 ||
            dut.register_select[4] !== 1'b0 ||
            dut.register_select[8] !== 1'b1 ||
            dut.shared_data_buffer !== 32'h0000a55a ||
            dut.transfer_stage2_pending !== 1'b1)
            $fatal(1, "NBA edge did not apply old command and capture adjacent write");
        @(posedge SYSCLK);
        #0.2;
        if (HREADYOUT !== 1'b1 || dut.write_response_pending !== 1'b1)
            $fatal(1, "adjacent write did not use its two-wait response");
        @(posedge SYSCLK);
        #0.2;
        if (dut.write_apply_pending !== 1'b1 || frame_last0 !== 16'd15832)
            $fatal(1, "adjacent frame write did not defer application until after ACK");
        @(posedge SYSCLK);
        #0.2;
        if (frame_last0 !== 16'ha55a)
            $fatal(1, "adjacent frame write lost its own selector or buffered data");
        @(posedge SYSCLK);
        #0.2;
        if (producer_config_settled !== 1'b1)
            $fatal(1, "adjacent write did not finish its settlement fence");

        // A read of the same register accepted on the write ACK edge snapshots
        // the newly applied value in stage two and publishes it in stage three.
        start_write('h10, 32'h00000084);
        wait_write_response();
        HTRANS = 2'b10;
        HWRITE = 1'b0;
        HADDR = 32'h60000010;
        @(posedge SYSCLK);
        #0.2;
        if (dut.write_apply_pending !== 1'b1 ||
            dut.transfer_stage1_pending !== 1'b1 || HREADYOUT !== 1'b0)
            $fatal(1, "same-register read was not accepted on write completion");
        @(negedge SYSCLK);
        HTRANS = 0;
        @(posedge SYSCLK);
        #0.2;
        if (cadence_reload_short !== 16'h0084 ||
            dut.register_select[4] !== 1'b1 ||
            dut.transfer_stage2_pending !== 1'b1)
            $fatal(1, "same-register read did not decode after write application");
        @(posedge SYSCLK);
        #0.2;
        if (dut.response_publish_pending !== 1'b1 ||
            dut.read_narrow_snapshot !== 16'h0084)
            $fatal(1, "same-register read snapshot was stale");
        @(posedge SYSCLK);
        #0.2;
        if (HRDATA !== 32'h00000084 || HREADYOUT !== 1'b1 ||
            dut.read_response_pending !== 1'b1)
            $fatal(1, "same-register read did not publish the new terminal");
        @(posedge SYSCLK);
        #0.2;
        if (dut.read_response_pending !== 1'b0)
            $fatal(1, "same-register read did not complete on aggregate HREADY");

        // Reserved writes acknowledge normally, then count exactly once on the
        // following local apply edge. Reserved reads continue to return zero.
        reset_now();
        start_write('h38, 32'hdeadbeef);
        wait_write_response();
        @(posedge SYSCLK);
        #0.2;
        if (dut.write_apply_pending !== 1'b1 || dut.rejected_writes !== 8'd0)
            $fatal(1, "reserved write was rejected before its completion edge");
        @(posedge SYSCLK);
        #0.2;
        if (dut.rejected_writes !== 8'd1 || dut.write_apply_pending !== 1'b0)
            $fatal(1, "reserved write did not count once after completion");
        repeat (3) begin
            @(posedge SYSCLK);
            #0.2;
            if (dut.rejected_writes !== 8'd1)
                $fatal(1, "reserved write rejection repeated");
        end
        read_register('h38, readback);
        if (readback !== 32'd0) $fatal(1, "reserved register did not read zero");
        read_register('h3C, readback);
        if (readback !== 32'd1) $fatal(1, "rejected-write count readback mismatch");

        // Dynamic cycle data is captured in the read snapshot. It stays stable
        // while the external master stalls response completion and the counter
        // continues to advance.
        reset_now();
        start_read('h0C);
        HREADY = 0;
        wait_read_response();
        cycle_snapshot = HRDATA;
        cycle_before_stall = dut.cycle_count;
        if (HREADYOUT !== 1'b1 || dut.read_response_pending !== 1'b1)
            $fatal(1, "cycle read did not publish before external completion");
        repeat (5) begin
            @(posedge SYSCLK);
            #0.2;
            if (HRDATA !== cycle_snapshot || HREADYOUT !== 1'b1 ||
                dut.read_response_pending !== 1'b1)
                $fatal(1, "dynamic cycle snapshot changed during external stall");
        end
        if (dut.cycle_count <= cycle_before_stall)
            $fatal(1, "cycle source did not advance during external stall");
        @(negedge SYSCLK);
        HREADY = 1;
        @(posedge SYSCLK);
        #0.2;
        if (dut.read_response_pending !== 1'b0 || HRDATA !== cycle_snapshot)
            $fatal(1, "stalled cycle read did not retire its frozen snapshot");

        $display("DIAGNOSTIC WRITE PIPELINE PASS: ABI3 waits, terminals, ACK ownership, external stalls, reset abort, reserved rejection and read snapshots");
        $finish;
    end
endmodule
