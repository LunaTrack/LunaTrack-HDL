`timescale 1ns/1ps

// End-to-end BUSCLK/SYSCLK regression. DVP is 14 MHz, image processing is
// 80 MHz BUSCLK, and the consumer side is 160 MHz SYSCLK with randomized
// ready stalls.  The test verifies that DPCM does not lose pixels and that
// the CDC preserves every packed word and frame marker.
module TB_DPCM_SPLIT;
    localparam int W = 224;
    localparam int H = 224;

    logic pclk = 0, busclk = 0, sysclk = 0, nrst = 0;
    always #35.7142857 pclk = ~pclk;
    real bus_half_ns = 6.25;
    real sys_half_ns = 3.125;
    always #(bus_half_ns) busclk = ~busclk;
    always #(sys_half_ns) sysclk = ~sysclk;

    dvp_if dvp();
    pixel_if pixel();
    tdp16_port_if mem();
    residual_if residual();
    var16_if codeword();
    logic [15:0] packed_data, cdc_data;
    logic packed_valid, packed_frame_end;
    logic cdc_valid, cdc_frame_end, cdc_ready;
    logic frame_stabilized = 0;
    assign dvp.PCLK = pclk;

    logic [7:0] image [0:W*H-1];
`ifndef AGM_RAM9K_SIM
    logic [7:0] line_mem [0:255];
`endif
    integer residual_count = 0;
    integer bus_packed_count = 0;
    integer cdc_count = 0;
    integer fd;
    integer seed = 32'h1eaf0091;
    reg [1023:0] image_file = "testdata/pgm/left_eye.hex";
    reg [1023:0] rtl_file = "testdata/pgm/left_eye.split.txt";

    initial begin
        real bus_mhz, sys_mhz;
        if ($value$plusargs("BUS_MHZ=%f", bus_mhz))
            bus_half_ns = 500.0 / bus_mhz;
        if ($value$plusargs("SYS_MHZ=%f", sys_mhz))
            sys_half_ns = 500.0 / sys_mhz;
        if (!$value$plusargs("IMAGE=%s", image_file)) begin end
        if (!$value$plusargs("RTL=%s", rtl_file)) begin end
        $readmemh(image_file, image);
    end

    DVP_CAPTURE cap(
        .nRST(nrst), .frame_stabilized(frame_stabilized),
        .dvp(dvp), .pixel(pixel)
    );
    SPATIAL_MED_DPCM_NEAR dpcm(
        .nRST(nrst), .HSCLK(busclk), .pixel(pixel),
        .mem(mem), .residual_out(residual)
    );
    RICE_VAR16 rice(
        .nRST(nrst), .CLK(busclk), .residual(residual),
        .output_data(codeword)
    );
    BITPACKER16_VAR16 bitpacker(
        .nRST(nrst), .var16(codeword), .CLK(busclk),
        .packed_data(packed_data), .packed_frame_end(packed_frame_end),
        .packed_valid(packed_valid)
    );
    BUS_TO_SYS_WORD_CDC cdc(
        .nRST(nrst), .BUSCLK(busclk), .SYSCLK(sysclk),
        .bus_data(packed_data), .bus_frame_end(packed_frame_end),
        .bus_valid(packed_valid),
        .sys_data(cdc_data), .sys_frame_end(cdc_frame_end),
        .sys_valid(cdc_valid), .sys_ready(cdc_ready)
    );

`ifdef AGM_RAM9K_SIM
    // Exercise the actual unregistered M9K line-buffer configuration.
    TDP16x256_SINGLE_N linebuf_model(
        .clk(busclk),
        .port(mem)
    );
`else
    // Lightweight one-cycle synchronous model for non-vendor test runs.
    always_ff @(posedge busclk) begin
        mem.dout <= line_mem[mem.addr];
        if (mem.wr_en)
            line_mem[mem.addr] <= mem.din[7:0];
    end
`endif

    always @(posedge busclk) begin
        if (nrst && residual.valid) begin
            if ($isunknown(residual.data))
`ifdef AGM_RAM9K_SIM
                $fatal(1, "unknown residual at count=%0d", residual_count);
`else
                $fatal(1, "unknown residual at count=%0d state=%0d x=%0d y0=%b addr=%0d memdout=%h line0=%h", residual_count, dpcm.state, dpcm.pixel_x_reg, dpcm.yeq0, mem.addr, mem.dout, line_mem[0]);
`endif
            residual_count = residual_count + 1;
        end
        if (nrst && codeword.valid && ($isunknown(codeword.d) || $isunknown(codeword.length)))
            $fatal(1, "unknown Rice word at count=%0d", bus_packed_count);
        if (nrst && packed_valid) begin
            if ($isunknown(packed_data))
                $fatal(1, "unknown BUS packed word at count=%0d", bus_packed_count);
            bus_packed_count = bus_packed_count + 1;
        end
    end

    always @(negedge sysclk) begin
        if (nrst)
            cdc_ready <= (($urandom(seed) % 5) != 0);
        else
            cdc_ready <= 0;
    end

    always @(posedge sysclk) begin
        if (nrst && cdc_valid && cdc_ready) begin
            if ($isunknown(cdc_data) || $isunknown(cdc_frame_end))
                $fatal(1, "unknown CDC word at count=%0d", cdc_count);
            $fwrite(fd, "%04x %0d\n", cdc_data, cdc_frame_end);
            cdc_count = cdc_count + 1;
        end
    end

    task automatic send_frame;
        integer x, y;
        begin
            dvp.D = 0;
            dvp.HSYNC = 0;
            dvp.VSYNC = 1;
            repeat (3) @(posedge dvp.PCLK);
            dvp.VSYNC = 0;
            for (y = 0; y < H; y = y + 1) begin
                dvp.HSYNC = 1;
                for (x = 0; x < W; x = x + 1) begin
                    @(negedge dvp.PCLK);
                    dvp.D = image[y*W+x];
                end
                @(negedge dvp.PCLK);
                dvp.HSYNC = 0;
                repeat (2) @(posedge dvp.PCLK);
            end
            repeat (3) @(posedge dvp.PCLK);
        end
    endtask

    initial begin
        fd = $fopen(rtl_file, "w");
        dvp.PCLK = 0;
        dvp.D = 0;
        dvp.HSYNC = 0;
        dvp.VSYNC = 1;
        repeat (5) @(posedge busclk);
        nrst = 1;
        frame_stabilized = 1;
        send_frame();
        repeat (5000) @(posedge busclk);
        $fclose(fd);
        $display("TB_DPCM_SPLIT PASS: residuals=%0d bus_packed=%0d cdc=%0d", residual_count, bus_packed_count, cdc_count);
        if (residual_count != W*H)
            $fatal(1, "DPCM lost pixels: got %0d expected %0d", residual_count, W*H);
        if (bus_packed_count != cdc_count)
            $fatal(1, "CDC word loss: bus=%0d cdc=%0d", bus_packed_count, cdc_count);
        $finish;
    end
endmodule
