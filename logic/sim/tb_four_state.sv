`timescale 1ns/1ps

// Small tests for semantics a two-state simulator cannot prove. Exhaustive and
// golden workloads run in C++; historical SV benches are preserved in Git.
module TB_FOUR_STATE;
    wire med_done, dvp_done, main_done, ram_done, pending_done, chunk_done;
    FOUR_STATE_MED med(med_done);
    FOUR_STATE_DVP dvp(dvp_done);
    FOUR_STATE_MAIN main_pins(main_done);
    FOUR_STATE_RAM ram(ram_done);
    FOUR_STATE_AHB_PENDING pending_control(pending_done);
    FOUR_STATE_AHB_CHUNK chunk_control(chunk_done);
    initial begin
        wait (med_done && dvp_done && main_done && ram_done && pending_done && chunk_done);
        $display("PASS TB_FOUR_STATE: MED X/borders/invalid/reset, DVP CDC startup, MAIN Z, RAM reference, AHB pending/chunk control");
        $finish;
    end
    initial begin
        #100000;
        $fatal(1, "four-state suite timeout");
    end
endmodule

// Compare the registered terminal selection with the former direct ternary.
// Deposits isolate X/Z semantics; public native workloads prove reservations.
module FOUR_STATE_AHB_CHUNK(output logic done = 0);
    localparam logic [9:0] INITIAL_REMAINING = 10'd2;
    localparam logic [14:0] BASE0 = 15'd0;
    localparam logic [14:0] BASE1 = (2052 / 2) * 15;
    localparam logic [14:0] BASE2 = (2052 / 2) * 15 * 2;
    localparam logic [14:0] LAST0 = (2052 / 2) * 15 - 1;
    localparam logic [14:0] LAST1 = (2052 / 2) * 15 * 2 - 1;
    localparam logic [14:0] LAST2 = (2052 / 2) * 15 * 3 - 1;
    logic clk = 0, nrst = 1;
    packed16_t word_in = '0;
    ahb_master_if bus(), reset_bus();
    // These values truncate to two and one in the stored 10-bit counter.
    AHB_MEM32_PIPELINE #(.CHUNK_BYTES(2052)) dut(
        .SYSCLK(clk), .nRST(nrst), .stop_request(1'b0), .word_in(word_in),
        .ahb(bus), .interrupts_out(), .frame_end_out(), .drain_done());
    AHB_MEM32_PIPELINE #(.CHUNK_BYTES(2050)) reset_one(
        .SYSCLK(clk), .nRST(nrst), .stop_request(1'b0), .word_in(word_in),
        .ahb(reset_bus), .interrupts_out(), .frame_end_out(), .drain_done());

    function automatic logic [9:0] remaining_value(input integer index);
        case (index)
            0: remaining_value = 10'd0;
            1: remaining_value = 10'd1;
            2: remaining_value = 10'd2;
            3: remaining_value = 10'd3;
            4: remaining_value = 10'd4;
            5: remaining_value = 10'd700;
            6: remaining_value = 10'bxxxxxxxxx1;
            7: remaining_value = 10'bxxxxxxxx10;
            8: remaining_value = 10'bzzzzzzzzz1;
            default: remaining_value = 10'bxxxxxxxx00;
        endcase
    endfunction

    function automatic logic [14:0] offset_value(
        input integer index, input logic [14:0] base, input logic [14:0] last
    );
        case (index)
            0: offset_value = base;
            1: offset_value = last;
            2: offset_value = last - 15'd1;
            3: offset_value = last - 15'd2;
            4: offset_value = 15'h7fff;
            5: offset_value = 15'h7ffe;
            6: offset_value = 15'bxxxxxxxxxxxxxx1;
            7: offset_value = 15'bxxxxxxxxxxxxx10;
            8: offset_value = 15'bzzzzzzzzzzzzzz1;
            default: offset_value = 15'd0;
        endcase
    endfunction

    function automatic logic [9:0] original_remaining(
        input logic single, input logic [9:0] remaining
    );
        logic terminal;
        begin
            terminal = single ? remaining == 10'd1 : remaining == 10'd2;
            original_remaining = terminal ? INITIAL_REMAINING :
                (single ? remaining - 10'd1 : remaining - 10'd2);
        end
    endfunction

    function automatic logic [14:0] original_offset(
        input logic single, input logic [14:0] offset,
        input logic [14:0] base, input logic [14:0] last
    );
        original_offset = single ?
            (offset == last ? base : offset + 15'd1) :
            (offset == (last - 15'd1) ? base : offset + 15'd2);
    endfunction

    initial begin
        bus.hreadyout = 0; bus.hresp = 0; bus.hrdata = 0;
        reset_bus.hreadyout = 0; reset_bus.hresp = 0; reset_bus.hrdata = 0;
        #0.1; nrst = 0; #0.1;
        if (dut.chunk_remaining0 !== 10'd2 ||
            {dut.chunk_one0, dut.chunk_one1, dut.chunk_one2} !== 3'b000 ||
            {dut.chunk_two0, dut.chunk_two1, dut.chunk_two2} !== 3'b111 ||
            reset_one.chunk_remaining0 !== 10'd1 ||
            {reset_one.chunk_one0, reset_one.chunk_one1, reset_one.chunk_one2} !== 3'b111 ||
            {reset_one.chunk_two0, reset_one.chunk_two1, reset_one.chunk_two2} !== 3'b000)
            $fatal(1, "AHB chunk predicates differ from truncated reset count");
        if (dut.offset0_raw_single !== (BASE0 + 15'd1) ||
            dut.offset0_raw_pair !== (BASE0 + 15'd2) ||
            dut.offset1_raw_single !== (BASE1 + 15'd1) ||
            dut.offset1_raw_pair !== (BASE1 + 15'd2) ||
            dut.offset2_raw_single !== (BASE2 + 15'd1) ||
            dut.offset2_raw_pair !== (BASE2 + 15'd2) ||
            {dut.remaining0_single, dut.remaining1_single, dut.remaining2_single} !== {3{10'd1}} ||
            {dut.remaining0_pair, dut.remaining1_pair, dut.remaining2_pair} !== {3{10'd0}} ||
            {reset_one.remaining0_single, reset_one.remaining1_single,
             reset_one.remaining2_single} !== {3{10'd0}} ||
            {reset_one.remaining0_pair, reset_one.remaining1_pair,
             reset_one.remaining2_pair} !== {3{10'h3ff}})
            $fatal(1, "AHB reservation arithmetic reset mismatch");
        nrst = 1;
        for (integer value = 0; value < 10; value++) begin
            dut.chunk_remaining0 = remaining_value(value);
            dut.chunk_remaining1 = remaining_value((value + 1) % 10);
            dut.chunk_remaining2 = remaining_value((value + 2) % 10);
            dut.address_offset0 = offset_value(value, BASE0, LAST0);
            dut.address_offset1 = offset_value((value + 1) % 10, BASE1, LAST1);
            dut.address_offset2 = offset_value((value + 2) % 10, BASE2, LAST2);
            #0.1; clk = 1; #0.1; clk = 0; #0.1;
            for (integer selector = 0; selector < 4; selector++) begin
                case (selector)
                    0: dut.dispatch_word.single = 1'b0;
                    1: dut.dispatch_word.single = 1'b1;
                    2: dut.dispatch_word.single = 1'bx;
                    3: dut.dispatch_word.single = 1'bz;
                endcase
                #0.1;
                if (dut.chunk_end0 !== (dut.dispatch_word.single ?
                    dut.chunk_remaining0 == 10'd1 : dut.chunk_remaining0 == 10'd2) ||
                    dut.chunk_end1 !== (dut.dispatch_word.single ?
                    dut.chunk_remaining1 == 10'd1 : dut.chunk_remaining1 == 10'd2) ||
                    dut.chunk_end2 !== (dut.dispatch_word.single ?
                    dut.chunk_remaining2 == 10'd1 : dut.chunk_remaining2 == 10'd2))
                    $fatal(1, "AHB chunk ternary mismatch value=%0d selector=%0d", value, selector);
                if ((dut.chunk_end0 ? INITIAL_REMAINING :
                    (dut.dispatch_word.single ? dut.remaining0_single : dut.remaining0_pair)) !==
                    original_remaining(dut.dispatch_word.single, dut.chunk_remaining0) ||
                    (dut.chunk_end1 ? INITIAL_REMAINING :
                    (dut.dispatch_word.single ? dut.remaining1_single : dut.remaining1_pair)) !==
                    original_remaining(dut.dispatch_word.single, dut.chunk_remaining1) ||
                    (dut.chunk_end2 ? INITIAL_REMAINING :
                    (dut.dispatch_word.single ? dut.remaining2_single : dut.remaining2_pair)) !==
                    original_remaining(dut.dispatch_word.single, dut.chunk_remaining2))
                    $fatal(1, "AHB nested remaining ternary mismatch value=%0d selector=%0d", value, selector);
                if ((dut.dispatch_word.single ? dut.offset0_single : dut.offset0_pair) !==
                    original_offset(dut.dispatch_word.single, dut.address_offset0, BASE0, LAST0) ||
                    (dut.dispatch_word.single ? dut.offset1_single : dut.offset1_pair) !==
                    original_offset(dut.dispatch_word.single, dut.address_offset1, BASE1, LAST1) ||
                    (dut.dispatch_word.single ? dut.offset2_single : dut.offset2_pair) !==
                    original_offset(dut.dispatch_word.single, dut.address_offset2, BASE2, LAST2))
                    $fatal(1, "AHB address ternary mismatch value=%0d selector=%0d", value, selector);
            end
        end
        $display("PASS AHB chunk predicates: truncated reset 1/2, 120 lane X/Z ternary comparisons");
        $display("PASS AHB reservation arithmetic: reset, 120 nested decrement and 120 address X/Z comparisons");
        done = 1;
    end
endmodule

// Compare actual pending-register updates with the original procedural control
// model, including states that the ordinary two-state workloads cannot cover.
module FOUR_STATE_AHB_PENDING(output logic done = 0);
    logic clk = 0, nrst = 0, stop = 0;
    packed16_t word_in = '0;
    ahb_master_if bus();
    wire [2:0] chunks, frames;
    wire drained;
    AHB_MEM32_PIPELINE dut(.SYSCLK(clk), .nRST(nrst), .stop_request(stop),
        .word_in(word_in), .ahb(bus), .interrupts_out(chunks),
        .frame_end_out(frames), .drain_done(drained));
    logic pending, parity, old_single;
    logic [2:0] expected_valid, expected_parity, expected_frame;
    logic [15:0] expected_data [0:2];
    integer selected;

    function automatic logic four_value(input integer digit);
        case (digit)
            0: four_value = 1'b0;
            1: four_value = 1'b1;
            2: four_value = 1'bx;
            default: four_value = 1'bz;
        endcase
    endfunction

    initial begin
        bus.hreadyout = 0; bus.hresp = 0; bus.hrdata = 0;
        for (integer vector = 0; vector < 65536; vector++) begin
            nrst = four_value((vector >> 14) & 3);
            stop = four_value((vector >> 12) & 3);
            word_in.valid = four_value((vector >> 10) & 3);
            word_in.sel[1] = four_value((vector >> 8) & 3);
            word_in.sel[0] = four_value((vector >> 6) & 3);
            pending = four_value((vector >> 4) & 3);
            parity = four_value((vector >> 2) & 3);
            word_in.frame_end = four_value(vector & 3);
            word_in.d = 16'hx731;
            #0.1;
            // Seed each lane's old state independently of preceding vectors.
            dut.pending_valid0 = pending;
            dut.pending_valid1 = pending;
            dut.pending_valid2 = pending;
            dut.input_offset_parity0 = parity;
            dut.input_offset_parity1 = parity;
            dut.input_offset_parity2 = parity;
            dut.pending_data0 = 16'h5a00;
            dut.pending_data1 = 16'h5a01;
            dut.pending_data2 = 16'h5a02;
            dut.pending_frame_end0 = 1'b1;
            dut.pending_frame_end1 = 1'b1;
            dut.pending_frame_end2 = 1'b1;
            expected_valid = {3{pending}};
            expected_parity = {3{parity}};
            expected_frame = 3'b111;
            for (integer lane = 0; lane < 3; lane++)
                expected_data[lane] = 16'h5a00 + lane;
            selected = -1;
            case (word_in.sel)
                2'd0: selected = 0;
                2'd1: selected = 1;
                2'd2: selected = 2;
                default: ;
            endcase
            // Original selected-stream combinational if/else semantics.
            old_single = 1'b0;
            if (word_in.valid && word_in.sel < 2'd3) begin
                if (pending) begin
                    old_single = 1'b0;
                end else if (parity || word_in.frame_end) begin
                    old_single = 1'b1;
                end
            end
            if (!nrst) begin
                expected_valid = 0;
                expected_parity = 0;
            end else if (!stop && word_in.valid && word_in.sel < 2'd3) begin
                if (selected >= 0) begin
                    expected_parity[selected] = ~parity;
                    expected_valid[selected] = !(pending || old_single);
                    if (!pending && !old_single) begin
                        expected_data[selected] = word_in.d;
                        expected_frame[selected] = word_in.frame_end;
                    end
                end
            end
            #0.1; clk = 1; #0.1;
            if ({dut.pending_valid2, dut.pending_valid1, dut.pending_valid0} !== expected_valid ||
                {dut.input_offset_parity2, dut.input_offset_parity1, dut.input_offset_parity0} !== expected_parity ||
                {dut.pending_frame_end2, dut.pending_frame_end1, dut.pending_frame_end0} !== expected_frame ||
                dut.pending_data0 !== expected_data[0] ||
                dut.pending_data1 !== expected_data[1] ||
                dut.pending_data2 !== expected_data[2])
                $fatal(1, "AHB pending control four-state mismatch vector=%0d", vector);
            clk = 0; #0.1;
        end
        $display("PASS four-state AHB pending: 65536 reset/STOP/valid/tag/pending/parity/frame vectors");
        done = 1;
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
