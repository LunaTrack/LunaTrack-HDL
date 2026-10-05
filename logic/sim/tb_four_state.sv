`timescale 1ns/1ps

// Small tests for semantics a two-state simulator cannot prove. Exhaustive and
// golden workloads run in C++; historical SV benches are preserved in Git.
module TB_FOUR_STATE;
    wire med_done, dvp_done, main_done, ram_done, ahb_capture_done;
    FOUR_STATE_MED med(med_done);
    FOUR_STATE_DVP dvp(dvp_done);
    FOUR_STATE_MAIN main_pins(main_done);
    FOUR_STATE_RAM ram(ram_done);
    FOUR_STATE_AHB_CAPTURE ahb_capture(ahb_capture_done);
    initial begin
        wait (med_done && dvp_done && main_done && ram_done && ahb_capture_done);
        $display("PASS TB_FOUR_STATE: MED X/borders/invalid/reset, DVP CDC startup, MAIN Z, RAM reference, AHB pending capture equivalence");
        $finish;
    end
    initial begin
        #2000000;
        $fatal(1, "four-state suite timeout");
    end
endmodule

module FOUR_STATE_AHB_CAPTURE(output logic done = 0);
    logic clk = 0, nrst = 0, stop_request = 0;
    always #3.125 clk = ~clk;
    packed16_t word_in;
    ahb_master_if ahb();
    wire [2:0] interrupts_out, frame_end_out;
    wire drain_done;
    AHB_MEM32_PIPELINE dut(
        .nRST(nrst), .SYSCLK(clk), .stop_request(stop_request),
        .word_in(word_in), .ahb(ahb), .interrupts_out(interrupts_out),
        .frame_end_out(frame_end_out), .drain_done(drain_done)
    );
    logic hreadyout = 1'b1;
    assign ahb.hreadyout = hreadyout;
    assign ahb.hresp = 1'b0;
    assign ahb.hrdata = 32'b0;

    logic four_state[0:3];
    logic [2:0] expected_phase = 3'b000;
    logic [2:0] expected_frames = 3'b000;
    logic [2:0] expected_interrupts = 3'b000;

    task automatic check_completion_state(input string where);
        if (dut.frame_phase !== expected_phase ||
            frame_end_out !== expected_frames ||
            interrupts_out !== expected_interrupts)
            $fatal(1, "%s completion mismatch phase/frame/irq=%b/%b/%b expected=%b/%b/%b",
                   where, dut.frame_phase, frame_end_out, interrupts_out,
                   expected_phase, expected_frames, expected_interrupts);
    endtask

    task automatic completion_oracle(
        input logic [1:0] selector,
        input logic frame_end,
        input logic chunk_end
    );
        logic [2:0] next_phase, next_frames, next_interrupts;
        begin
            next_phase = expected_phase;
            next_frames = expected_frames;
            next_interrupts = expected_interrupts;
            case (selector)
                2'd0: begin
                    if (frame_end) next_phase[0] = ~expected_phase[0];
                    if (chunk_end) begin
                        next_frames[0] = frame_end ? ~expected_phase[0] : expected_phase[0];
                        next_interrupts[0] = ~expected_interrupts[0];
                    end
                end
                2'd1: begin
                    if (frame_end) next_phase[1] = ~expected_phase[1];
                    if (chunk_end) begin
                        next_frames[1] = frame_end ? ~expected_phase[1] : expected_phase[1];
                        next_interrupts[1] = ~expected_interrupts[1];
                    end
                end
                2'd2: begin
                    if (frame_end) next_phase[2] = ~expected_phase[2];
                    if (chunk_end) begin
                        next_frames[2] = frame_end ? ~expected_phase[2] : expected_phase[2];
                        next_interrupts[2] = ~expected_interrupts[2];
                    end
                end
                default: ;
            endcase
            expected_phase = next_phase;
            expected_frames = next_frames;
            expected_interrupts = next_interrupts;
        end
    endtask

    task automatic completion_command(
        input logic [1:0] selector,
        input logic frame_end,
        input logic chunk_end
    );
        logic [2:0] before_phase, before_frames, before_interrupts;
        begin
            @(negedge clk);
            dut.command_word = '0;
            dut.command_word.sel = selector;
            dut.command_word.frame_end = frame_end;
            dut.command_word.chunk_end = chunk_end;
            dut.command_valid = 1'b1;
            @(posedge clk); #0.1;
            if (dut.bus_state !== 2'd1 || dut.bus_word.sel !== selector ||
                dut.bus_word.frame_end !== frame_end ||
                dut.bus_word.chunk_end !== chunk_end)
                $fatal(1, "BUS_IDLE failed to capture completion command");

            hreadyout = 1'bx;
            @(posedge clk); #0.1;
            if (dut.bus_state !== 2'd1) $fatal(1, "ADDRESS advanced on X HREADYOUT");
            hreadyout = 1'b1;
            @(posedge clk); #0.1;
            if (dut.bus_state !== 2'd2) $fatal(1, "ADDRESS did not advance on ready");

            before_phase = dut.frame_phase;
            before_frames = frame_end_out;
            before_interrupts = interrupts_out;
            hreadyout = 1'b0;
            @(posedge clk); #0.1;
            if (dut.bus_state !== 2'd2 || dut.frame_phase !== before_phase ||
                frame_end_out !== before_frames || interrupts_out !== before_interrupts)
                $fatal(1, "DATA completed on zero HREADYOUT");
            hreadyout = 1'bz;
            @(posedge clk); #0.1;
            if (dut.bus_state !== 2'd2 || dut.frame_phase !== before_phase ||
                frame_end_out !== before_frames || interrupts_out !== before_interrupts)
                $fatal(1, "DATA completed on Z HREADYOUT");
            hreadyout = 1'bx;
            @(posedge clk); #0.1;
            if (dut.bus_state !== 2'd2 || dut.frame_phase !== before_phase ||
                frame_end_out !== before_frames || interrupts_out !== before_interrupts)
                $fatal(1, "DATA completed on X HREADYOUT");

            completion_oracle(selector, frame_end, chunk_end);
            hreadyout = 1'b1;
            @(posedge clk); #0.1;
            if (dut.bus_state !== 2'd0) $fatal(1, "DATA did not complete on ready");
            check_completion_state("ready completion");
        end
    endtask
    task automatic check_vector(
        input logic pending,
        input logic parity,
        input logic frame_end,
        input logic [1:0] selector,
        input logic valid,
        input logic stop
    );
        logic selected_pending;
        logic selected_parity;
        logic group_single;
        logic [2:0] expected_pending;
        logic [2:0] expected_parity;
        logic [2:0] expected_pending_frame;
        logic [15:0] expected_data[0:2];
        begin
            @(negedge clk);
            stop_request = stop;
            word_in = {16'hA5C3, valid, frame_end, selector};
            dut.pending_valid0 = pending;
            dut.pending_valid1 = pending;
            dut.pending_valid2 = pending;
            dut.input_offset_parity0 = parity;
            dut.input_offset_parity1 = parity;
            dut.input_offset_parity2 = parity;
            dut.pending_frame_end0 = 1'b0;
            dut.pending_frame_end1 = 1'b1;
            dut.pending_frame_end2 = 1'bx;
            dut.pending_data0 = 16'h1000;
            dut.pending_data1 = 16'h1001;
            dut.pending_data2 = 16'h1002;
            expected_pending = {pending, pending, pending};
            expected_parity = {parity, parity, parity};
            expected_pending_frame = 3'bx10;
            expected_data[0] = 16'h1000;
            expected_data[1] = 16'h1001;
            expected_data[2] = 16'h1002;

            // Independent oracle for the saved global group_single equation.
            selected_pending = 1'b0;
            selected_parity = 1'b0;
            case (selector)
                2'd0: begin selected_pending = pending; selected_parity = parity; end
                2'd1: begin selected_pending = pending; selected_parity = parity; end
                2'd2: begin selected_pending = pending; selected_parity = parity; end
                default: ;
            endcase
            group_single = 1'b0;
            if (valid && selector < 2'd3) begin
                if (selected_pending) begin end
                else if (selected_parity || frame_end) group_single = 1'b1;
            end

            if (!stop && valid && selector < 2'd3) begin
                case (selector)
                    2'd0: begin
                        expected_parity[0] = ~parity;
                        expected_pending[0] = !(pending || group_single);
                        if (!pending && !group_single) begin
                            expected_data[0] = 16'hA5C3;
                            expected_pending_frame[0] = frame_end;
                        end
                    end
                    2'd1: begin
                        expected_parity[1] = ~parity;
                        expected_pending[1] = !(pending || group_single);
                        if (!pending && !group_single) begin
                            expected_data[1] = 16'hA5C3;
                            expected_pending_frame[1] = frame_end;
                        end
                    end
                    2'd2: begin
                        expected_parity[2] = ~parity;
                        expected_pending[2] = !(pending || group_single);
                        if (!pending && !group_single) begin
                            expected_data[2] = 16'hA5C3;
                            expected_pending_frame[2] = frame_end;
                        end
                    end
                    default: ;
                endcase
            end

            @(posedge clk); #0.1;
            if ({dut.pending_valid2, dut.pending_valid1, dut.pending_valid0} !== expected_pending ||
                {dut.input_offset_parity2, dut.input_offset_parity1, dut.input_offset_parity0} !== expected_parity ||
                {dut.pending_frame_end2, dut.pending_frame_end1, dut.pending_frame_end0} !== expected_pending_frame ||
                dut.pending_data0 !== expected_data[0] ||
                dut.pending_data1 !== expected_data[1] ||
                dut.pending_data2 !== expected_data[2])
                $fatal(1, "AHB pending capture mismatch p=%b parity=%b frame=%b sel=%b valid=%b stop=%b", pending, parity, frame_end, selector, valid, stop);
        end
    endtask

    initial begin
        four_state[0] = 1'b0;
        four_state[1] = 1'b1;
        four_state[2] = 1'bx;
        four_state[3] = 1'bz;
        word_in = '0;
        repeat (2) @(negedge clk);
        nrst = 1'b1;
        for (integer p = 0; p < 4; p++)
            for (integer parity = 0; parity < 4; parity++)
                for (integer frame = 0; frame < 4; frame++)
                    for (integer sel_hi = 0; sel_hi < 4; sel_hi++)
                        for (integer sel_lo = 0; sel_lo < 4; sel_lo++)
                            for (integer valid = 0; valid < 4; valid++)
                                for (integer stop = 0; stop < 4; stop++)
                                    check_vector(
                                        four_state[p], four_state[parity],
                                        four_state[frame],
                                        {four_state[sel_hi], four_state[sel_lo]},
                                        four_state[valid], four_state[stop]
                                    );
        $display("PASS four-state AHB capture: 16,384 selector/control/state combinations");

        // Reset the shared writer after the exhaustive input-capture fixture,
        // then exercise command ownership through the real bus state machine.
        @(negedge clk); nrst = 1'b0; hreadyout = 1'b1;
        #0.1;
        expected_phase = 3'b000;
        expected_frames = 3'b000;
        expected_interrupts = 3'b000;
        check_completion_state("asynchronous reset");
        repeat (2) @(negedge clk);
        nrst = 1'b1;

        completion_command(2'd0, 1'b1, 1'b1);
        completion_command(2'd1, 1'b0, 1'b1);
        completion_command(2'd2, 1'b1, 1'b1);
        completion_command(2'd0, 1'bz, 1'b1);
        completion_command(2'd1, 1'bx, 1'b1);
        completion_command(2'd2, 1'b1, 1'bz);
        completion_command(2'bx0, 1'b1, 1'b1);
        completion_command(2'bz1, 1'b1, 1'b1);
        completion_command(2'd3, 1'b1, 1'b1);
        completion_command(2'd0, 1'b0, 1'bx);

        for (integer sel_hi = 0; sel_hi < 4; sel_hi++)
            for (integer sel_lo = 0; sel_lo < 4; sel_lo++)
                for (integer frame = 0; frame < 4; frame++)
                    for (integer chunk = 0; chunk < 4; chunk++)
                        completion_command(
                            {four_state[sel_hi], four_state[sel_lo]},
                            four_state[frame], four_state[chunk]
                        );
        $display("PASS four-state AHB completion oracle: all 256 selector/frame/chunk combinations");

        // Reset while a captured frame-toggle command is stalled in DATA;
        // the pre-reset predicate must not leak into the next transaction.
        @(negedge clk);
        dut.command_word = '0;
        dut.command_word.sel = 2'd0;
        dut.command_word.frame_end = 1'b1;
        dut.command_word.chunk_end = 1'b1;
        dut.command_valid = 1'b1;
        @(posedge clk); #0.1;
        hreadyout = 1'b1;
        @(posedge clk); #0.1;
        hreadyout = 1'bz;
        @(posedge clk); #0.1;
        @(negedge clk); nrst = 1'b0; #0.1;
        expected_phase = 3'b000;
        expected_frames = 3'b000;
        expected_interrupts = 3'b000;
        check_completion_state("reset during stalled DATA");
        repeat (2) @(negedge clk);
        nrst = 1'b1;
        completion_command(2'd2, 1'b0, 1'b1);
        $display("PASS four-state AHB completion: selector/frame/chunk X/Z, ready stalls, reset, consecutive lanes");
        done = 1'b1;
    end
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

module FOUR_STATE_DVP(output logic done = 0);
    logic clk = 0, nrst = 0, stabilized = 0;
    always #3.125 clk = ~clk;
    dvp_if camera();
    pixel_t pixel, synchronized;
    DVP_CAPTURE capture(.nRST(nrst), .frame_stabilized(stabilized), .dvp(camera), .pixel(pixel));
    PIXEL_CDC cdc(.nrst(nrst), .clk(clk), .pixel(pixel), .pixel_sync(synchronized));
    task automatic camera_edge(input logic vs, hs, input u8 data);
        camera.PCLK = 0; camera.VSYNC = vs; camera.HSYNC = hs; camera.D = data;
        #35.715; camera.PCLK = 1; #0.1;
        #35.615; camera.PCLK = 0;
    endtask
    task automatic no_request;
        if (pixel.req_valid !== 0 || synchronized.req_valid !== 0)
            $fatal(1, "DVP/CDC phantom startup request");
        if (pixel.data !== 8'hxx || synchronized.data !== 8'hxx)
            $fatal(1, "DVP/CDC unowned startup payload was initialized");
    endtask
    task automatic check_pixel(input u8 data, input fsize x, input logic toggle);
        repeat (4) @(negedge clk);
        if (pixel.data !== data || pixel.x !== x || pixel.yeq0 !== 1 ||
            pixel.frame_end !== 0 || pixel.req_valid !== toggle)
            $fatal(1, "DVP first-row capture/tag mismatch");
        if (synchronized !== pixel) $fatal(1, "CDC payload/toggle mismatch");
    endtask
    initial begin
        camera.PCLK = 0; camera.VSYNC = 0; camera.HSYNC = 0; camera.D = 'x;
        camera_edge(0, 1, 'x);
        no_request(); nrst = 1;
        repeat (3) camera_edge(0, 1, 'x);
        no_request(); stabilized = 1;
        // Synchronizing configuration is insufficient: a VSYNC boundary must
        // arm capture before any pixel request can be issued.
        repeat (4) camera_edge(0, 1, 'x);
        no_request();
        camera_edge(1, 0, 'x);
        camera_edge(0, 1, 8'ha5);
        check_pixel(8'ha5, 0, 1);
        camera_edge(0, 1, 8'h5a);
        check_pixel(8'h5a, 1, 0);
        camera_edge(0, 1, 8'h7e);
        check_pixel(8'h7e, 2, 1);
        // Reset between PCLK edges clears validity in both domains, but must
        // leave the captured payload intact. Capture then requires rearming.
        nrst = 0; #0.1;
        if (pixel.req_valid !== 0 || synchronized.req_valid !== 0 || pixel.data !== 8'h7e)
            $fatal(1, "DVP reset ownership/payload contract");
        nrst = 1;
        repeat (4) camera_edge(0, 1, 'x);
        if (pixel.req_valid !== 0 || synchronized.req_valid !== 0)
            $fatal(1, "DVP reset released a stale request");
        camera_edge(1, 0, 'x);
        camera_edge(0, 1, 8'h81);
        check_pixel(8'h81, 0, 1);
        $display("PASS four-state DVP CDC: X startup, frame arming, both toggle polarities, reset/rearm");
        done = 1;
    end
endmodule

module FOUR_STATE_MAIN(output logic done = 0);
    logic clk = 0, nrst = 0, drive = 0;
    always #3.125 clk = ~clk;
    logic [7:0] value0 = 8'ha5, value1 = 8'h3c, value2 = 8'h96;
    tri [7:0] d0, d1, d2;
    tri [2:0] pc, vs, hs;
    assign d0 = drive ? value0 : 8'bz;
    assign d1 = drive ? value1 : 8'bz;
    assign d2 = drive ? value2 : 8'bz;
    assign pc = drive ? 3'b101 : 3'bz;
    assign vs = drive ? 3'b011 : 3'bz;
    assign hs = drive ? 3'b110 : 3'bz;
    wire [2:0] ints, frames;
    wire hsel, hready, hwrite;
    wire [1:0] htrans;
    wire [2:0] hsize, hburst;
    wire [31:0] haddr, hwdata;
    MAIN dut(
        .dvp0_d0(d0[0]), .dvp0_d1(d0[1]), .dvp0_d2(d0[2]), .dvp0_d3(d0[3]),
        .dvp0_d4(d0[4]), .dvp0_d5(d0[5]), .dvp0_d6(d0[6]), .dvp0_d7(d0[7]),
        .dvp1_d0(d1[0]), .dvp1_d1(d1[1]), .dvp1_d2(d1[2]), .dvp1_d3(d1[3]),
        .dvp1_d4(d1[4]), .dvp1_d5(d1[5]), .dvp1_d6(d1[6]), .dvp1_d7(d1[7]),
        .dvp2_d0(d2[0]), .dvp2_d1(d2[1]), .dvp2_d2(d2[2]), .dvp2_d3(d2[3]),
        .dvp2_d4(d2[4]), .dvp2_d5(d2[5]), .dvp2_d6(d2[6]), .dvp2_d7(d2[7]),
        .dvp0_pclk(pc[0]), .dvp1_pclk(pc[1]), .dvp2_pclk(pc[2]),
        .dvp0_vsync(vs[0]), .dvp1_vsync(vs[1]), .dvp2_vsync(vs[2]),
        .dvp0_hsync(hs[0]), .dvp1_hsync(hs[1]), .dvp2_hsync(hs[2]),
        .cam_stabilized_out_data(1'b0), .cam_stabilized_out_en(1'b0),
        .cambuf_int0_in(ints[0]), .cambuf_int1_in(ints[1]), .cambuf_int2_in(ints[2]),
        .cam_frame_end0_in(frames[0]), .cam_frame_end1_in(frames[1]), .cam_frame_end2_in(frames[2]),
        .sys_clock(clk), .resetn(nrst), .slave_ahb_hsel(hsel), .slave_ahb_hready(hready),
        .slave_ahb_hwrite(hwrite), .slave_ahb_htrans(htrans), .slave_ahb_hsize(hsize),
        .slave_ahb_hburst(hburst), .slave_ahb_haddr(haddr), .slave_ahb_hwdata(hwdata),
        .slave_ahb_hreadyout(1'b1), .slave_ahb_hresp(1'b0), .slave_ahb_hrdata(32'b0));
    task automatic check_pins(input logic driven);
        if (dut.dvp0.D !== (driven ? value0 : 8'bz) ||
            dut.dvp1.D !== (driven ? value1 : 8'bz) ||
            dut.dvp2.D !== (driven ? value2 : 8'bz) ||
            {dut.dvp2.PCLK, dut.dvp1.PCLK, dut.dvp0.PCLK} !== pc ||
            {dut.dvp2.VSYNC, dut.dvp1.VSYNC, dut.dvp0.VSYNC} !== vs ||
            {dut.dvp2.HSYNC, dut.dvp1.HSYNC, dut.dvp0.HSYNC} !== hs)
            $fatal(1, "MAIN DVP Z/bit-order/connectivity mismatch");
    endtask
    initial begin
        #1; check_pins(0);
        drive = 1; #1; check_pins(1);
        value0 = 8'h5a; value1 = 8'hc3; value2 = 8'h69; #1; check_pins(1);
        drive = 0; #1; check_pins(0);
        repeat (3) @(negedge clk);
        if (ints !== 0 || frames !== 0 || hsel !== 0 || htrans !== 0 || hready !== 1)
            $fatal(1, "MAIN idle/reset output connectivity");
        $display("PASS four-state MAIN: 33 floating/driven camera pins, bit order, idle outputs");
        done = 1;
    end
endmodule

module FOUR_STATE_RAM(output logic done = 0);
    logic clk = 0, clk_b = 0, nrst = 0;
    logic ena = 1, enb = 1, reset_a = 0, reset_b = 0;
    logic rea = 1, reb = 1, wea = 0, web = 0, stall_a = 0, stall_b = 0;
    logic [8:0] addr_a = 0, addr_b = 0;
    logic [3:0] mask_a = 0, mask_b = 0;
    logic [35:0] data_a = 0, data_b = 0;
    wire [17:0] quant_a, quant_b, packed_a, packed_b;
    wire [35:0] fifo_a, fifo_b;
    wire reference_bad;
    ram_wrapper dut(.*);
    integer seed = 32'h61c0ffee, unused_random, samples = 0;
    task automatic sample;
        #0.1;
`ifdef RAM_SDK_REFERENCE
        // SDK delayed pulses read the first address immediately. The active
        // continuously-read contract agrees after pipeline startup; payload
        // during the first two clocks is not owned by a consumer valid bit.
        if (samples >= 6 && reference_bad !== 0)
`else
        if (reference_bad !== 0)
`endif
            $fatal(1, "RAM vendor-derived mismatch sample=%0d q=%h/%h p=%h/%h f=%h",
                samples, quant_a, quant_b, packed_a, packed_b, fifo_b);
        samples++;
    endtask
    task automatic clock_edge(input logic a, b);
        #3; clk = a; clk_b = b; sample();
        #3; clk = 0; clk_b = 0; sample();
    endtask
    initial begin
        unused_random = $urandom(seed);
        sample();
        if ({quant_a, quant_b, packed_a, packed_b, fifo_a, fifo_b} !== 144'b0)
            $fatal(1, "RAM startup output pipelines must be zero before the first edge");
`ifndef RAM_SDK_REFERENCE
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
                       18'((34*197) ^ (34<<9) ^ 'h2a155)} ||
            packed_b !== 18'((273*197) ^ (273<<9) ^ 'h2a155))
            $fatal(1, "RAM E+2/reset startup INIT or suppressed write mismatch");
        wea = 0; mask_a = 0; rea = 1; reb = 1;
`endif
        nrst = 1;
        for (integer i = 0; i < 516; i++) begin
            addr_a = 9'(i); addr_b = 9'(511-i); clock_edge(1, 1);
        end
`ifndef RAM_SDK_REFERENCE
        rea = 0; reb = 0;
`endif
        wea = 1;
        for (integer i = 0; i < 512; i++) begin
            addr_a = 9'(i); mask_a = 4'(i);
            data_a = {4'($urandom), $urandom}; clock_edge(1, 0);
        end
        wea = 0; rea = 1; reb = 1;
        for (integer i = 0; i < 516; i++) begin
            addr_a = 9'(i); addr_b = 9'(i); clock_edge(1, 1);
        end
        for (integer i = 0; i < 4096; i++) begin
`ifdef RAM_SDK_REFERENCE
            // Actual RTL keeps both clocks enabled, no address stalls, ROM
            // reads continuous and primitive resets low. FIFO writes vary.
            wea = $urandom_range(0, 3) == 0;
`else
            ena = $urandom_range(0, 3) != 0; enb = $urandom_range(0, 3) != 0;
            rea = 1'($urandom); reb = 1'($urandom);
            wea = $urandom_range(0, 7) == 0; web = !wea && $urandom_range(0, 7) == 0;
            stall_a = $urandom_range(0, 3) == 0; stall_b = $urandom_range(0, 3) == 0;
`endif
            addr_a = 9'($urandom); addr_b = 9'($urandom);
            data_a = {4'($urandom), $urandom}; data_b = {4'($urandom), $urandom};
            mask_a = 4'($urandom); mask_b = 4'($urandom);
`ifdef RAM_SDK_REFERENCE
            sample(); clock_edge(1, 1);
`else
            reset_a = i % 257 == 0; reset_b = i % 263 == 0; nrst = i % 269 != 0;
            sample(); clock_edge(i % 3 != 0, i % 5 != 0);
`endif
        end
`ifdef RAM_SDK_REFERENCE
        $display("PASS original SDK RAM reference: %0d samples, active continuously-read contracts", samples);
`else
        $display("PASS RAM vendor-derived reference: %0d samples across all three configurations", samples);
`endif
        done = 1;
    end
endmodule
