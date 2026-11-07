interface dvp_if;	
	u8 D;
	logic PCLK;
	boolean VSYNC;
	boolean HSYNC;
endinterface

typedef struct packed {
	u8 data;
	fsize x;
	boolean yeq0;
    boolean frame_end;
    // With frame_end: a HREF line of this frame had more or fewer than
    // FRAME_SIZE PCLK edges, so the frame is shifted or incomplete.
    boolean frame_bad;

    logic req_valid;
} pixel_t;

module DVP_CAPTURE(
	input logic nrst,
	
    input boolean capture_gate,

	dvp_if dvp,
	
	output pixel_t pixel,
	output boolean active
);  
    // nrst is sysclk domain. nrst=1 may place near pclk rising edge, causing some metastability problems.
    (* async_reg = 1, keep = 1 *) boolean nrst_ff1;
    (* async_reg = 1, keep = 1 *) boolean nrst_ff2;
    wire dvp_nrst = nrst_ff2;

    always_ff @(posedge dvp.PCLK or negedge nrst)
        if (!nrst) begin
            nrst_ff1 <= 0;
            nrst_ff2 <= 0;
        end else begin
            nrst_ff1 <= nrst;
            nrst_ff2 <= nrst_ff1;
        end

    // capture_gate might be asynchronous. ff1, ff2 syncs with PCLK domain, ff3 syncs with VSYNC, thus frame aligned.
    (* async_reg = 1, keep = 1 *) boolean capture_gate_ff1;
    (* async_reg = 1, keep = 1 *) boolean capture_gate_ff2;
    boolean capture_gate_ff3;

    fsize x;
    fsize y;
    boolean href_prev;
    boolean row_full;
    // Set by a line with a wrong PCLK edge count; cleared in VSYNC blanking.
    boolean frame_bad;

    assign active = capture_gate_ff3;

    always_ff @(posedge dvp.PCLK or negedge dvp_nrst)
        if (!dvp_nrst) begin
            x <= 0;
            y <= 0;
            pixel.req_valid <= 0;
            row_full <= 0;
            href_prev <= 0;
            frame_bad <= 0;
            capture_gate_ff1 <= 0;
            capture_gate_ff2 <= 0;
            capture_gate_ff3 <= 0;
        end else begin
            capture_gate_ff1 <= capture_gate;
            capture_gate_ff2 <= capture_gate_ff1;

            if (!capture_gate_ff2) begin
                x <= 0;
                y <= 0;
                pixel.req_valid <= 0;
                row_full <= 0;
                href_prev <= 0;
                frame_bad <= 0;
                capture_gate_ff3 <= 0;
            end else begin
                // VSYNC blanking clears HREF history so the frame's first row is not miscounted.
                href_prev <= dvp.HSYNC && !dvp.VSYNC;

                if (dvp.VSYNC) begin
                    x <= 0;
                    y <= 0;
                    row_full <= 0;
                    frame_bad <= 0;
                    capture_gate_ff3 <= capture_gate_ff2;
                end else if (!dvp.HSYNC) begin
                    // x clears while HREF is low; y advances on the HREF falling edge.
                    // A line that ends before FRAME_SIZE pixels is short.
                    x <= 0;
                    row_full <= 0;
                    if (href_prev && capture_gate_ff3) begin
                        y <= y + 1;
                        if (!row_full) frame_bad <= 1;
                    end
                end else if (capture_gate_ff3 && !row_full) begin
                    // Accept the first FRAME_SIZE pixels of a row.
                    pixel.req_valid <= ~pixel.req_valid;
                    if (x == consts::FRAME_SIZE - 1) row_full <= 1;
                    else x <= x + 1;
                end else if (capture_gate_ff3) begin
                    // A pixel after a full row: the line is too long; it is dropped.
                    frame_bad <= 1;
                end
            end
        end

    // No need for complex conditions. anyways gated by req_valid.
    // Also, at this clock ratio (sysclk 10x+ faster than pclk), sysclk will consume the payload before next pclk arrives
    // so this can never overwrite data while/before sysclk consumes. But remember. this only applies in current pclk frequency assumptions
    always_ff @(posedge dvp.PCLK) begin
        pixel.data <= dvp.D;
        pixel.x <= x;
        pixel.yeq0 <= y == 0;
        pixel.frame_end <= (x == consts::FRAME_SIZE - 1) && (y == consts::FRAME_SIZE - 1);
        // Errors of earlier lines only: the last line ends after frame_end.
        pixel.frame_bad <= frame_bad;
    end
endmodule
