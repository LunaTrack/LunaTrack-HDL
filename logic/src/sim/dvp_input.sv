module DVP_INPUT(
    dvp_if dvp
);

u8 image [0:consts::FRAME_SIZE*consts::FRAME_SIZE-1];

initial begin
    $readmemh("../../image.hex", image);
end

task send_frame();
    dvp.VSYNC = 1;
    repeat (2)
        @(posedge dvp.PCLK);
    dvp.VSYNC = 0;

    for (int y = 0; y < consts::FRAME_SIZE; y++) begin
        dvp.HSYNC = 1;

        for (int x = 0; x < consts::FRAME_SIZE; x++) begin
            @(negedge dvp.PCLK);
            dvp.D = image[y * consts::FRAME_SIZE + x];
        end

        @(negedge dvp.PCLK);
        dvp.HSYNC = 0;

        // Horizontal blanking
        repeat (2)
            @(posedge dvp.PCLK);
    end

    // Vertical blanking
    repeat (3)
        @(posedge dvp.PCLK);
endtask

logic pclk;

initial begin
    pclk = 0;
    forever #41 pclk = ~pclk; // 82ns period -> ~12.2MHz
end

initial begin
    #15;
    send_frame();
end

assign dvp.PCLK = pclk;

endmodule