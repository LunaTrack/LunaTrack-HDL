`timescale 1ns/1ps
module TB_DPCM_QUANT;
    logic clk = 0, nrst = 0, valid_in = 0;
    always #3.125 clk = !clk;
    u8 x = 0, predictor = 0, reconstructed;
    u2 sel_in = 0, sel_out;
    squant quantized;
    boolean valid_out;
    DPCM_QUANT dut(.nrst(nrst), .clk(clk), .valid_in(valid_in), .sel_in(sel_in),
        .x(x), .x_hat(predictor), .valid_out(valid_out), .res_q(quantized),
        .x_recon(reconstructed), .sel_out(sel_out));

    localparam integer LATENCY = consts::DPCM_QUANT_LATENCY;
    boolean expected_valid[LATENCY];
    integer expected_q[LATENCY], expected_recon[LATENCY], expected_pixel[LATENCY], checked = 0;
    u2 expected_sel[LATENCY];
    integer r, magnitude, q, recon;
    always @(posedge clk or negedge nrst) begin
        if (!nrst) begin
            for (integer i = 0; i < LATENCY; i = i + 1) expected_valid[i] = 0;
        end else begin
            for (integer i = LATENCY-1; i > 0; i = i - 1) begin
                expected_valid[i] = expected_valid[i-1];
                expected_q[i] = expected_q[i-1];
                expected_recon[i] = expected_recon[i-1];
                expected_pixel[i] = expected_pixel[i-1];
                expected_sel[i] = expected_sel[i-1];
            end
            // Decoder-side reconstruction is independent of encoder correction.
            r = int'(x) - int'(predictor);
            magnitude = ((r < 0 ? -r : r) + consts::NEAR) / consts::NEAR_DENOM;
            q = r < 0 ? -magnitude : magnitude;
            recon = int'(predictor) + q * consts::NEAR_DENOM;
            recon = recon < 0 ? 0 : recon > 255 ? 255 : recon;
            expected_valid[0] = valid_in;
            expected_q[0] = q;
            expected_recon[0] = recon;
            expected_pixel[0] = int'(x);
            expected_sel[0] = sel_in;
        end
        #0.1;
        if (valid_out !== expected_valid[LATENCY-1]) $fatal(1, "Quantizer valid/reset latency");
        if (valid_out) begin
            if (int'($signed(quantized)) != expected_q[LATENCY-1] ||
                int'(reconstructed) != expected_recon[LATENCY-1] || sel_out !== expected_sel[LATENCY-1])
                $fatal(1, "Quantizer q/recon/tag actual=%0d/%0d/%0d expected=%0d/%0d/%0d",
                    $signed(quantized), reconstructed, sel_out,
                    expected_q[LATENCY-1], expected_recon[LATENCY-1], expected_sel[LATENCY-1]);
            r = int'(reconstructed) - expected_pixel[LATENCY-1];
            if ((r < 0 ? -r : r) > consts::NEAR) $fatal(1, "NEAR error bound");
            checked = checked + 1;
        end
    end

    initial begin
        repeat (4) @(negedge clk);
        nrst = 1;
        // Reset discards two pending pixels, including border-clamped values.
        valid_in = 1; x = 0; predictor = 4; sel_in = 2;
        @(negedge clk); x = 255; predictor = 251; sel_in = 1;
        @(negedge clk); nrst = 0; valid_in = 0;
        repeat (4) @(negedge clk);
        nrst = 1;
        for (integer pixel = 0; pixel < 256; pixel = pixel + 1)
            for (integer pred = 0; pred < 256; pred = pred + 1) begin
                @(negedge clk);
                if ((pixel + pred) % 31 == 0) begin
                    valid_in = 0;
                    @(negedge clk);
                end
                valid_in = 1; x = u8'(pixel); predictor = u8'(pred);
                sel_in = u2'((pixel + pred) % 3);
            end
        @(negedge clk); valid_in = 0;
        repeat (LATENCY+2) @(negedge clk);
        if (checked != 65536) $fatal(1, "Quantizer coverage %0d", checked);
        $display("TB_DPCM_QUANT PASS: 65536 X/predictor pairs, NEAR=%0d, %0d stages, tags, bubbles, reset and clipping", consts::NEAR, LATENCY);
        $finish;
    end
endmodule
