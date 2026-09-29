`timescale 1ns/1ps
module TB_HEADLESS_TEST;
    localparam integer SYSCLK_MHZ = 160;
    localparam integer REGION_HALFWORDS = 10500;
    localparam integer TOTAL_WRITES = 11200;

    logic sys_clock = 1'b0;
    logic xclk = 1'b0;
    logic resetn = 1'b0;
    logic cam_stabilized = 1'b0;
    always #(500.0 / SYSCLK_MHZ) sys_clock = ~sys_clock;
    always #25.0 xclk = ~xclk;

    wire [2:0] chunk_events;
    wire [2:0] frame_events;
    wire slave_hsel;
    wire slave_hready;
    wire [1:0] slave_htrans;
    wire [2:0] slave_hsize;
    wire [2:0] slave_hburst;
    wire slave_hwrite;
    wire [31:0] slave_haddr;
    wire [31:0] slave_hwdata;
    wire [31:0] xclk_period;
    wire [31:0] diagnostic_read_data;
    wire diagnostic_ready;

    logic diag_htrans_valid = 1'b0;
    HEADLESS_MAIN dut(
        .sys_clock(sys_clock),
        .resetn(resetn),
        .cam_stabilized(cam_stabilized),
        .cambuf_int0_in(chunk_events[0]),
        .cambuf_int1_in(chunk_events[1]),
        .cambuf_int2_in(chunk_events[2]),
        .cam_frame_end0_in(frame_events[0]),
        .cam_frame_end1_in(frame_events[1]),
        .cam_frame_end2_in(frame_events[2]),
        .slave_ahb_hsel(slave_hsel),
        .slave_ahb_hready(slave_hready),
        .slave_ahb_htrans(slave_htrans),
        .slave_ahb_hsize(slave_hsize),
        .slave_ahb_hburst(slave_hburst),
        .slave_ahb_hwrite(slave_hwrite),
        .slave_ahb_haddr(slave_haddr),
        .slave_ahb_hwdata(slave_hwdata),
        .slave_ahb_hresp(1'b0),
        .slave_ahb_hrdata(32'd0)
    );

    XCLK_PERIOD_MONITOR monitor(
        .SYSCLK(sys_clock),
        .nRST(resetn),
        .XCLK(xclk),
        .XCLK_EN(1'b1),
        .period_cycles(xclk_period)
    );

    MEM_AHB_DIAGNOSTIC_SLAVE diagnostic(
        .SYSCLK(sys_clock),
        .nRST(resetn),
        .HTRANS(diag_htrans_valid ? 2'b10 : 2'b00),
        .HREADY(1'b1),
        .HWRITE(1'b0),
        .XCLK_PERIOD(xclk_period),
        .HREADYOUT(diagnostic_ready),
        .HRESP(),
        .HRDATA(diagnostic_read_data)
    );

    logic [15:0] memory [0:3 * REGION_HALFWORDS - 1];
    integer chunk_edge_count [0:2];
    integer frame_edge_count [0:2];
    logic [2:0] previous_chunks = 3'd0;
    logic [2:0] previous_frames = 3'd0;
    logic pending_write = 1'b0;
    logic [31:0] pending_address = 32'd0;

    always @(posedge sys_clock) begin
        if (!resetn) begin
            pending_write = 1'b0;
            pending_address = 32'd0;
            previous_chunks = 3'd0;
            previous_frames = 3'd0;
        end else begin
            if (pending_write) begin
                #0.1;
                if (
                    pending_address >= 32'h20010000 &&
                    pending_address < 32'h2001F800
                ) begin
                    memory[(pending_address - 32'h20010000) >> 1] =
                        slave_hwdata[15:0];
                end else begin
                    $fatal(1, "AHB address out of SRAM test range: %h", pending_address);
                end
            end
            pending_write = slave_hsel && slave_hready && slave_htrans[1] &&
                            slave_hwrite;
            pending_address = slave_haddr;

            for (integer stream = 0; stream < 3; stream = stream + 1) begin
                if (chunk_events[stream] != previous_chunks[stream])
                    chunk_edge_count[stream] = chunk_edge_count[stream] + 1;
                if (frame_events[stream] != previous_frames[stream])
                    frame_edge_count[stream] = frame_edge_count[stream] + 1;
            end
            previous_chunks = chunk_events;
            previous_frames = frame_events;
        end
    end

    function automatic [15:0] read_word(input integer stream, input integer word);
        read_word = memory[stream * REGION_HALFWORDS + word];
    endfunction

    initial begin
        for (integer index = 0; index < 3 * REGION_HALFWORDS; index = index + 1)
            memory[index] = 16'd0;
        for (integer stream = 0; stream < 3; stream = stream + 1) begin
            chunk_edge_count[stream] = 0;
            frame_edge_count[stream] = 0;
        end

        repeat (12) @(negedge sys_clock);
        resetn = 1'b1;
        repeat (80) @(posedge sys_clock);
        if (xclk_period < 7 || xclk_period > 9)
            $fatal(1, "XCLK period monitor expected 8, got %0d", xclk_period);

        diag_htrans_valid = 1'b1;
        @(posedge sys_clock);
        diag_htrans_valid = 1'b0;
        repeat (2) @(posedge sys_clock);
        #0.1;
        if (!diagnostic_ready || diagnostic_read_data !== xclk_period)
            $fatal(1, "diagnostic AHB read failed: ready=%b data=%h period=%0d",
                   diagnostic_ready, diagnostic_read_data, xclk_period);

        repeat (200) @(posedge sys_clock);
        if (chunk_events !== 3'd0 || frame_events !== 3'd0)
            $fatal(1, "producer ran before cam_stabilized");

        cam_stabilized = 1'b1;
        wait (dut.producer.running);
        while (dut.producer.running) @(posedge sys_clock);
        repeat (30) @(posedge sys_clock);

        if (pending_write) begin
            @(posedge sys_clock);
            pending_write = 1'b0;
        end
        for (integer stream = 0; stream < 3; stream = stream + 1) begin
            if (read_word(stream, 0) !== (16'hD000 | stream[15:0])) begin
                $display("stream %0d markers: %h %h %h %h %h %h", stream,
                         read_word(stream, 0), read_word(stream, 1),
                         read_word(stream, 2), read_word(stream, 3),
                         read_word(stream, 4), read_word(stream, 5));
                $fatal(1, "stream %0d start marker mismatch: %h", stream, read_word(stream, 0));
            end
            if (read_word(stream, 1) !== 16'hC00F)
                $fatal(1, "stream %0d chunk marker mismatch: %h", stream, read_word(stream, 1));
            if (read_word(stream, 2) !== (16'hA00F | (stream[15:0] << 4)))
                $fatal(1, "stream %0d tail marker mismatch: %h", stream, read_word(stream, 2));
            if (chunk_edge_count[stream] !== 16)
                $fatal(1, "stream %0d chunk events=%0d", stream, chunk_edge_count[stream]);
            if (frame_edge_count[stream] !== 1)
                $fatal(1, "stream %0d frame events=%0d", stream, frame_edge_count[stream]);
            $display("HEADLESS stream %0d PASS: chunks=%0d frames=%0d", stream,
                     chunk_edge_count[stream], frame_edge_count[stream]);
        end
        $display("TB_HEADLESS_TEST PASS: XCLK diagnostic, cam_stabilized gating, 3-stream LFSR AHB ring");
        $finish;
    end
endmodule
