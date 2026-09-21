interface dvp_if;	
	u8 D;
	logic PCLK;
	boolean VSYNC;
	boolean HSYNC;
endinterface

interface pixel_if;
	u8 data;
	boolean x0;
	boolean y0;
    boolean frame_end;

    logic req;
endinterface

module DVP_CAPTURE(
	input logic nRST,
	
    input boolean frame_stabilized,

	dvp_if dvp,
	
	pixel_if pixel
);  
    // Before camera configuration is done, it should not process camera data.
    // So mcu will assert frame_stabilized to HIGH when configuration is done and some time is passed
    // Then after few frames (1 to 3 i guess? see code) discarded, this logic will work
    (* async_reg = 1, keep = 1 *) boolean frame_stabilized_ff1;
    (* async_reg = 1, keep = 1 *) boolean frame_stabilized_ff2;
    boolean frame_stabilized_ff3;

    fsize x;
    fsize y;

    always_ff @(posedge dvp.PCLK or negedge nRST)
		if (!nRST) begin
            x <= 0;
            y <= 0;
            pixel.req <= 0;
            pixel.data <= 0;
            pixel.x0 <= 0;
            pixel.y0 <= 0;
            pixel.frame_end <= 0;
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

                pixel.data <= dvp.D;
                pixel.x0 <= (x == 0);
                pixel.y0 <= (y == 0);
                pixel.frame_end <= (x == consts::FRAME_SIZE - 1) && (y == consts::FRAME_SIZE - 1);

                pixel.req <= ~pixel.req;
			end
		end
endmodule
