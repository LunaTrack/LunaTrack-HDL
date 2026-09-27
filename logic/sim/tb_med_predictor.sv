`timescale 1ns/1ps

module TB_MED_PREDICTOR;
    localparam integer LATENCY = 4;
    logic clk = 0;
    always #3.125 clk = !clk;
    logic nrst = 0;
    u8 a, b, c;
    boolean xeq0, yeq0, valid_in;
    u2 sel_in;
    u8 x_hat;
    boolean valid_out;
    u2 sel_out;

    MED_PREDICTOR dut(
        .nrst(nrst), .clk(clk), .sel_in(sel_in), .valid_in(valid_in),
        .a(a), .b(b), .c(c), .xeq0(xeq0), .yeq0(yeq0),
        .x_hat(x_hat), .valid_out(valid_out), .sel_out(sel_out)
    );

    // Independent reference: canonical MED clamp, plus frame/row boundaries.
    function automatic u8 reference_predictor(
        input u8 va, vb, vc, input boolean x0, y0
    );
        u8 lo, hi;
        if (y0) return x0 ? 8'h80 : va;
        if (x0) return vb;
        lo = va < vb ? va : vb;
        hi = va > vb ? va : vb;
        if (vc >= hi) return lo;
        if (vc <= lo) return hi;
        return int'(va) + int'(vb) - int'(vc);
    endfunction

    boolean expected_valid[0:LATENCY-1];
    u2 expected_sel[0:LATENCY-1];
    u8 expected_data[0:LATENCY-1];
    integer checked = 0;
    integer sent = 0;

    always @(posedge clk) begin
        if (!nrst) begin
            for (int i = 0; i < LATENCY; i++) expected_valid[i] = 0;
        end else begin
            for (int i = LATENCY-1; i > 0; i--) begin
                expected_valid[i] = expected_valid[i-1];
                expected_sel[i] = expected_sel[i-1];
                expected_data[i] = expected_data[i-1];
            end
            expected_valid[0] = valid_in;
            expected_sel[0] = sel_in;
            expected_data[0] = reference_predictor(a, b, c, xeq0, yeq0);
        end
        #0.1;
        if (valid_out !== expected_valid[LATENCY-1])
            $fatal(1, "Valid latency mismatch: got %b expected %b", valid_out, expected_valid[LATENCY-1]);
        if (expected_valid[LATENCY-1]) begin
            if (x_hat !== expected_data[LATENCY-1] || sel_out !== expected_sel[LATENCY-1])
                $fatal(1, "Predictor/tag mismatch: got %h/%d expected %h/%d after input %d",
                       x_hat, sel_out, expected_data[LATENCY-1], expected_sel[LATENCY-1], sent);
            checked = checked + 1;
        end
    end

    task automatic send_pixel(
        input u8 va, vb, vc, input boolean x0, y0, vin
    );
        @(negedge clk);
        a = va;
        b = vb;
        c = vc;
        xeq0 = x0;
        yeq0 = y0;
        valid_in = vin;
        sel_in = u2'(sent % 3);
        sent = sent + 1;
    endtask

    integer seed = 32'h2468ace;
    integer unused_random;
    integer lo, hi;
    initial begin
        a = 'x; b = 'x; c = 'x;
        xeq0 = 0; yeq0 = 0; valid_in = 0; sel_in = 0;
        repeat (3) @(negedge clk);
        nrst = 1;

        // Unknown line RAM/context at frame start must not contaminate output.
        send_pixel('x, 'x, 'x, 1, 1, 1);
        for (int value = 0; value < 256; value++) begin
            send_pixel(u8'(value), 'x, 'x, 0, 1, 1);
            send_pixel('x, u8'(value), 'x, 1, 0, 1);
            send_pixel('x, 'x, 'x, 1, 1, 1);
        end

        // Reset while transactions are in flight; valid guards unreset data.
        send_pixel(11, 99, 45, 0, 0, 1);
        @(negedge clk);
        nrst = 0;
        valid_in = 0;
        #0.1;
        if (valid_out !== 0) $fatal(1, "Asynchronous reset did not clear valid");
        repeat (2) @(negedge clk);
        nrst = 1;
        send_pixel('x, 'x, 'x, 1, 1, 1);

        // Every A/B pair, at equality boundaries, extrema and the gradient.
        for (int va = 0; va < 256; va++) begin
            for (int vb = 0; vb < 256; vb++) begin
                lo = va < vb ? va : vb;
                hi = va > vb ? va : vb;
                send_pixel(u8'(va), u8'(vb), 0, 0, 0, 1);
                send_pixel(u8'(va), u8'(vb), 255, 0, 0, 1);
                send_pixel(u8'(va), u8'(vb), u8'(va), 0, 0, 1);
                send_pixel(u8'(va), u8'(vb), u8'(vb), 0, 0, 1);
                send_pixel(u8'(va), u8'(vb), u8'((va + vb) / 2), 0, 0, 1);
                send_pixel(u8'(va), u8'(vb), u8'(lo == 0 ? 0 : lo - 1), 0, 0, 1);
                send_pixel(u8'(va), u8'(vb), u8'(hi == 255 ? 255 : hi + 1), 0, 0, 1);
            end
        end

        unused_random = $urandom(seed);
        // Mixed borders, camera IDs and bubbles, including unknown idle data.
        repeat (50000) begin
            if ($urandom_range(0, 3) == 0)
                send_pixel('x, 'x, 'x, 0, 0, 0);
            else
                send_pixel(u8'($urandom), u8'($urandom), u8'($urandom),
                           boolean'($urandom_range(0, 1)), boolean'($urandom_range(0, 1)), 1);
        end
        repeat (LATENCY+1) send_pixel('x, 'x, 'x, 0, 0, 0);
        @(negedge clk);
        if (checked < 458752) $fatal(1, "Test did not complete all directed vectors");
        $display("PASS TB_MED_PREDICTOR: %0d predictions; %0d-clock latency, tags, bubbles, borders and reset", checked, LATENCY);
        $finish;
    end
endmodule
