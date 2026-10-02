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

    logic req_valid;
} pixel_t;

module DVP_CAPTURE(
	input logic nRST,
	
    input boolean frame_stabilized,

	dvp_if dvp,
	
	output pixel_t pixel
);  
    // Before camera configuration is done, it should not process camera data.
    // So mcu will assert frame_stabilized to HIGH when configuration is done and some time is passed
    // Then after few frames (1 to 3 i guess? see code) discarded, this logic will work
    (* async_reg = 1, keep = 1 *) boolean frame_stabilized_ff1;
    (* async_reg = 1, keep = 1 *) boolean frame_stabilized_ff2;
    boolean frame_stabilized_ff3;
    // nRST is asserted asynchronously by the SYSCLK lifecycle controller.
    // Release is delayed two PCLK edges so a stopped camera never observes a
    // half-released capture domain when its clock resumes.
    (* async_reg = 1, keep = 1 *) logic capture_reset_ff1;
    (* async_reg = 1, keep = 1 *) logic capture_reset_ff2;

    fsize x;
    fsize y;

	always_ff @(posedge dvp.PCLK or negedge nRST)
		if (!nRST) begin
			capture_reset_ff1 <= 1'b0;
			capture_reset_ff2 <= 1'b0;
		end else begin
			capture_reset_ff1 <= 1'b1;
			capture_reset_ff2 <= capture_reset_ff1;
		end

    always_ff @(posedge dvp.PCLK or negedge nRST)
		if (!nRST) begin
			x <= 0;
			y <= 0;
            pixel.req_valid <= 0;
            frame_stabilized_ff1 <= 0;
            frame_stabilized_ff2 <= 0;
            frame_stabilized_ff3 <= 0;
		end else if (!capture_reset_ff2) begin
			x <= 0;
			y <= 0;
            pixel.req_valid <= 0;
            frame_stabilized_ff1 <= 0;
            frame_stabilized_ff2 <= 0;
            frame_stabilized_ff3 <= 0;
		end else begin
            frame_stabilized_ff1 <= frame_stabilized;
            frame_stabilized_ff2 <= frame_stabilized_ff1;

			if (dvp.VSYNC) begin
				x <= 0;
				y <= 0;
                frame_stabilized_ff3 <= frame_stabilized_ff2;
			end else if (dvp.HSYNC && frame_stabilized_ff3) begin
                if (x == consts::FRAME_SIZE - 1) begin
					x <= 0;
					y <= y + 1;
				end else begin
					x <= x + 1;
				end


                pixel.req_valid <= ~pixel.req_valid;
			end
		end
    // Payload has no asynchronous reset. The toggle alone owns validity.
    always_ff @(posedge dvp.PCLK)
        if (capture_reset_ff2 && !dvp.VSYNC && dvp.HSYNC && frame_stabilized_ff3) begin
            pixel.data <= dvp.D;
            pixel.x <= x;
            pixel.yeq0 <= y == 0;
            pixel.frame_end <= (x == consts::FRAME_SIZE - 1) && (y == consts::FRAME_SIZE - 1);
        end
endmodule
