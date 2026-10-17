`timescale 1ns/1ps
module TB_FOUR_STATE;
    wire med_done, ram_done, dvp_done, ahb_done;
    FOUR_STATE_MED med(med_done);
    FOUR_STATE_RAM ram(ram_done);
    FOUR_STATE_DVP dvp(dvp_done);
    FOUR_STATE_AHB ahb(ahb_done);
    initial begin
        wait(med_done && ram_done && dvp_done && ahb_done);
        $display("PASS TB_FOUR_STATE: MED X, DVP X/Z payload, AHB X/Z waits, vendor RAM reference");
        $finish;
    end
    initial begin #2000000; $fatal(1,"four-state timeout"); end
endmodule

module FOUR_STATE_MED(output logic done = 0);
    logic clk = 0, nrst = 0;
    always #3.125 clk = ~clk;
    u8 a = 'x, b = 'x, c = 'x, prediction;
    logic x0 = 0, y0 = 0, valid = 0, result_valid;
    u2 tag = 0, result_tag;
    MED_PREDICTOR dut(.nrst(nrst), .clk(clk), .sel_in(tag), .valid_in(valid),
        .a(a), .b(b), .c(c), .xeq0(x0), .yeq0(y0),
        .x_hat(prediction), .valid_out(result_valid), .sel_out(result_tag));
    logic [3:0] expected_valid = 0;
    u8 expected_data[0:3];
    u2 expected_tag[0:3];
    integer checked = 0, bubbles = 0, sent = 0;
    function automatic u8 predict(input u8 va, vb, vc, input logic xx, yy);
        u8 lo, hi;
        if (yy) return xx ? 8'h80 : va;
        if (xx) return vb;
        lo = va < vb ? va : vb;
        hi = va > vb ? va : vb;
        if (vc >= hi) return lo;
        if (vc <= lo) return hi;
        return 8'(int'(va) + int'(vb) - int'(vc));
    endfunction
    always @(posedge clk) begin
        if (!nrst) expected_valid = 0;
        else begin
            expected_valid = {expected_valid[2:0], valid};
            for (integer i = 3; i > 0; i--) begin
                expected_data[i] = expected_data[i-1];
                expected_tag[i] = expected_tag[i-1];
            end
            expected_data[0] = predict(a, b, c, x0, y0);
            expected_tag[0] = tag;
        end
        #0.1;
        if (result_valid !== expected_valid[3]) $fatal(1, "MED valid/reset latency");
        if (expected_valid[3]) begin
            if (prediction !== expected_data[3] || result_tag !== expected_tag[3])
                $fatal(1, "MED border/interior/tag got %h/%d expected %h/%d", prediction,
                    result_tag, expected_data[3], expected_tag[3]);
            checked++;
        end else if (nrst && prediction === 8'hxx) bubbles++;
    end
    task automatic send(input u8 va, vb, vc, input logic xx, yy, vv);
        @(negedge clk);
        a = va; b = vb; c = vc; x0 = xx; y0 = yy; valid = vv;
        tag = 2'(sent % 3); sent++;
    endtask
    initial begin
        #0.2;
        if (prediction !== 8'hxx) $fatal(1, "MED startup payload should remain unreset X");
        repeat (2) @(negedge clk);
        nrst = 1;
        send('x, 'x, 'x, 1, 1, 1);
        for (integer value = 0; value < 256; value += 17) begin
            send(8'(value), 'x, 'x, 0, 1, 1);
            send('x, 8'(value), 'x, 1, 0, 1);
            send('x, 'x, 'x, 0, 0, 0);
        end
        send(20, 100, 60, 0, 0, 1);
        send(20, 100, 200, 0, 0, 1);
        send(20, 100, 0, 0, 0, 1);
        send(11, 99, 45, 0, 0, 1);
        @(negedge clk); nrst = 0; valid = 0;
        #0.1;
        if (result_valid !== 0) $fatal(1, "MED asynchronous reset failed");
        repeat (2) @(negedge clk); nrst = 1;
        send('x, 'x, 'x, 1, 1, 1);
        send(77, 'x, 'x, 0, 1, 1);
        send('x, 33, 'x, 1, 0, 1);
        repeat (8) send('x, 'x, 'x, 0, 0, 0);
        @(negedge clk);
        if (checked < 36 || bubbles == 0) $fatal(1, "MED coverage incomplete");
        $display("PASS four-state MED: %0d valid predictions, %0d X bubbles", checked, bubbles);
        done = 1;
    end
endmodule

module FOUR_STATE_RAM(output logic done = 0);
    logic clk = 0, clk_b = 0, nrst = 0;
    logic rea = 1, reb = 1, wea = 0;
    logic [8:0] addr_a = 0, addr_b = 0;
    logic [3:0] mask_a = 0;
    logic [35:0] data_a = 0;
    wire [17:0] quant_a, quant_b;
    wire [35:0] fifo_a, fifo_b;
    wire reference_bad;
    ram_wrapper dut(.*);
    integer seed = 32'h61c0ffee, unused_random, samples = 0;
    task automatic sample;
        #0.1;
        if (reference_bad !== 0)
            $fatal(1, "RAM vendor-derived mismatch sample=%0d q=%h/%h f=%h/%h",
                samples, quant_a, quant_b, fifo_a, fifo_b);
        samples++;
    endtask
    task automatic clock_edge(input logic a, b);
        #3; clk = a; clk_b = b; sample();
        #3; clk = 0; clk_b = 0; sample();
    endtask
    initial begin
        unused_random = $urandom(seed);
        sample();
        if ({quant_a, quant_b, fifo_a, fifo_b} !== 108'b0)
            $fatal(1, "RAM startup output pipelines must be zero before the first edge");
        // Explicit one-shot E/E+1/E+2 check. nrst gates FIFO writes but
        // must neither clear memory nor discard a requested read payload.
        rea = 0; reb = 1; wea = 1; mask_a = 12;
        addr_a = 17; addr_b = 17;
        clock_edge(1, 1);
        if (fifo_b !== 0 || quant_b !== 0)
            $fatal(1, "RAM request edge exposed payload early");
        reb = 0; addr_b = 99;
        clock_edge(1, 1);
        if (fifo_b !== 0 || quant_b !== 18'((17*197) ^ (17<<9) ^ 'h2a155))
            $fatal(1, "RAM E+1 did not preserve the one-shot address");
        clock_edge(1, 1);
        if (fifo_b !== {18'((35*197) ^ (35<<9) ^ 'h2a155),
                       18'((34*197) ^ (34<<9) ^ 'h2a155)})
            $fatal(1, "RAM E+2/reset startup INIT or suppressed write mismatch");
        wea = 0; mask_a = 0; rea = 1; reb = 1;
        nrst = 1;
        // Initial-content sweep of both ports (ROM and FIFO readback).
        for (integer i = 0; i < 516; i++) begin
            addr_a = 9'(i); addr_b = 9'(511-i); clock_edge(1, 1);
        end
        // FIFO write sweep with varied byte-enable lanes.
        rea = 0; reb = 0; wea = 1;
        for (integer i = 0; i < 512; i++) begin
            addr_a = 9'(i); mask_a = 4'(i);
            data_a = {4'($urandom), $urandom}; clock_edge(1, 0);
        end
        // Readback after writes.
        wea = 0; rea = 1; reb = 1;
        for (integer i = 0; i < 516; i++) begin
            addr_a = 9'(i); addr_b = 9'(i); clock_edge(1, 1);
        end
        // Random production-legal reads and writes: clocks enabled, no
        // address stalls or primitive resets, ROM read-only, independent
        // clock edges and system reset pulses.
        for (integer i = 0; i < 4096; i++) begin
            rea = 1'($urandom); reb = 1'($urandom);
            wea = $urandom_range(0, 7) == 0;
            addr_a = 9'($urandom); addr_b = 9'($urandom);
            data_a = {4'($urandom), $urandom};
            mask_a = 4'($urandom);
            nrst = i % 269 != 0;
            sample(); clock_edge(i % 3 != 0, i % 5 != 0);
        end
        $display("PASS RAM vendor-derived reference: %0d samples across both production configurations", samples);
        done = 1;
    end
endmodule

module FOUR_STATE_DVP(output logic done=0);
    logic nrst=0, gate=0;
    dvp_if camera();
    pixel_t pixel;
    wire active;
    DVP_CAPTURE dut(.nrst(nrst), .capture_gate(gate), .dvp(camera), .pixel(pixel), .active(active));
    task automatic edge_pclk;
        camera.PCLK=0; #5; camera.PCLK=1; #5;
    endtask
    initial begin
        camera.PCLK=0; camera.VSYNC=0; camera.HSYNC=0; camera.D='x;
        edge_pclk(); nrst=1; gate=1;
        repeat(10) edge_pclk();
        camera.VSYNC=1; repeat(4) edge_pclk(); camera.VSYNC=0;
        camera.HSYNC=1; camera.D='z; edge_pclk();
        if(pixel.data !== { $bits(pixel.data){1'bz} }) $fatal(1,"DVP Z payload lost");
        camera.D='x; edge_pclk();
        if(pixel.data !== { $bits(pixel.data){1'bx} }) $fatal(1,"DVP X payload lost");
        gate=0; repeat(10) edge_pclk();
        if(active !== 0 || pixel.req_valid !== 0) $fatal(1,"DVP stopped baseline");
        done=1;
    end
endmodule

module FOUR_STATE_AHB(output logic done=0);
    logic clk=0, nrst=0;
    always #5 clk=~clk;
    packed32_t data32;
    ahb_master_if bus();
    wire [2:0] interrupts;
    wire overflow;
    AHB_PIPELINE dut(.nrst(nrst), .clk(clk), .data32(data32), .ahb(bus), .interrupts_out(interrupts), .overflow_out(overflow));
    logic [31:0] address, payload;
    logic [1:0] trans;
    initial begin
        data32='0; bus.hreadyout=0; bus.hresp=0; bus.hrdata=0;
        repeat(4) @(negedge clk); nrst=1;
        data32='{d:32'ha5c35a3c, valid:1'b1, sel:2'd0};
        @(negedge clk); data32.valid=0;
        wait(bus.hsel); @(negedge clk);
        address=bus.haddr; payload=bus.hwdata; trans=bus.htrans;
        bus.hreadyout=1'bx;
        repeat(4) @(negedge clk);
        if(bus.haddr !== address || bus.hwdata !== payload || bus.htrans !== trans) $fatal(1,"AHB advanced through X ready");
        bus.hreadyout=1'bz;
        repeat(4) @(negedge clk);
        if(bus.haddr !== address || bus.hwdata !== payload || bus.htrans !== trans) $fatal(1,"AHB advanced through Z ready");
        bus.hreadyout=1;
        repeat(8) @(negedge clk);
        if(bus.hsel !== 0) $fatal(1,"AHB did not complete after ready");
        done=1;
    end
endmodule
