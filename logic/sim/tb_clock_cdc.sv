`timescale 1ns/1ps

module TB_CLOCK_CDC;
    logic bus_clk = 0, sys_clk = 0, nrst = 0;
    always #6.25 bus_clk = ~bus_clk;  // 80 MHz
    always #3.125 sys_clk = ~sys_clk; // 160 MHz

    logic [15:0] bus_data;
    logic bus_frame_end, bus_valid;
    logic [15:0] sys_data;
    logic sys_frame_end, sys_valid, sys_ready;

    BUS_TO_SYS_WORD_CDC dut(
        .nRST(nrst), .BUSCLK(bus_clk), .SYSCLK(sys_clk),
        .bus_data(bus_data), .bus_frame_end(bus_frame_end),
        .bus_valid(bus_valid), .sys_data(sys_data),
        .sys_frame_end(sys_frame_end), .sys_valid(sys_valid),
        .sys_ready(sys_ready)
    );

    integer seed = 32'h4c3a1209;
    integer sent, received, guard;
    logic [15:0] expected_data[0:255];
    logic expected_end[0:255];

    always @(negedge sys_clk) begin
        if (nrst)
            sys_ready <= (($urandom(seed) % 7) != 0);
        else
            sys_ready <= 0;
    end

    always @(posedge sys_clk) begin
        if (nrst && sys_valid && sys_ready) begin
            if (sys_data !== expected_data[received] ||
                sys_frame_end !== expected_end[received])
                $fatal(1, "CDC mismatch %0d got %h/%b expected %h/%b",
                       received, sys_data, sys_frame_end,
                       expected_data[received], expected_end[received]);
            received = received + 1;
        end
    end

    task automatic send_word(input integer value, input integer is_end);
        begin
            @(negedge bus_clk);
            bus_data = value;
            bus_frame_end = is_end;
            bus_valid = 1;
            expected_data[sent] = value;
            expected_end[sent] = is_end;
            sent = sent + 1;
            @(negedge bus_clk);
            bus_valid = 0;
            bus_frame_end = 0;
        end
    endtask

    initial begin
        bus_data = 0;
        bus_frame_end = 0;
        bus_valid = 0;
        sys_ready = 0;
        sent = 0;
        received = 0;
        repeat (4) @(posedge sys_clk);
        nrst = 1;

        // Six BUSCLK cycles between words approximates the current 14-MHz
        // camera service cadence at 80 MHz. Interleave frame markers and
        // then drain under stalls.
        for (integer i = 0; i < 128; i = i + 1) begin
            send_word(16'h5000 + i, ((i % 32) == 31));
            repeat (5) @(negedge bus_clk);
        end
        bus_valid = 0;

        guard = 0;
        while (received != sent) begin
            @(posedge sys_clk);
            guard = guard + 1;
            if (guard > 10000)
                $fatal(1, "CDC drain timeout sent=%0d received=%0d", sent, received);
        end
        repeat (10) @(posedge sys_clk);
        $display("TB_CLOCK_CDC PASS: %0d words", received);
        $finish;
    end
endmodule
