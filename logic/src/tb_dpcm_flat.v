module TB_DPCM_IMAGE;
	localparam signed [31:0] W = 224;
	localparam signed [31:0] H = 224;
	reg sysclk = 0;
	reg nrst = 1;
	always #(3.90625) sysclk = ~sysclk;
	generate
		if (1) begin : dvp
			reg [7:0] D;
			reg PCLK;
			reg VSYNC;
			reg HSYNC;
		end
		if (1) begin : pixel
			localparam signed [31:0] consts_FRAME_SIZE = 224;
			reg [7:0] x;
			reg [7:0] y;
			reg [7:0] data;
			reg frame_end;
			reg req;
		end
		if (1) begin : mem
			reg wr_en;
			reg [15:0] dout;
			reg [15:0] din;
			reg [7:0] addr;
		end
		if (1) begin : residual
			localparam signed [31:0] consts_QUANT_STRENGTH = 2;
			localparam signed [31:0] consts_SQ_SIZE = 8;
			reg signed [7:0] data;
			reg valid;
			reg frame_end;
		end
		if (1) begin : codeword
			reg [31:0] d;
			reg [5:0] length;
			reg valid;
			reg frame_end;
		end
	endgenerate
	wire [15:0] packed_data;
	wire packed_valid;
	wire packed_frame_end;
	reg frame_stabilized = 0;
	reg [7:0] image [0:(W * H) - 1];
	reg [7:0] line_mem [0:255];
	integer pclk_count = 0;
	integer residual_count = 0;
	integer packed_count = 0;
	integer codeword_count = 0;
	integer fd;
	reg pixel_req_seen = 0;
	reg [1023:0] image_file = "testdata/pgm/left_eye.hex";
	reg [1023:0] rtl_file = "testdata/pgm/left_eye.rtl.txt";
	initial begin
		if (!$value$plusargs("IMAGE=%s", image_file))
			;
		if (!$value$plusargs("RTL=%s", rtl_file))
			;
		$readmemh(image_file, image);
	end
	generate
		if (1) begin : cap
			wire nRST;
			wire frame_stabilized;
			(* async_reg = 1, keep = 1 *) reg frame_stabilized_ff1;
			(* async_reg = 1, keep = 1 *) reg frame_stabilized_ff2;
			reg frame_stabilized_ff3;
			localparam signed [31:0] consts_FRAME_SIZE = 224;
			reg [7:0] x;
			reg [7:0] y;
			always @(posedge TB_DPCM_IMAGE.dvp.PCLK or negedge nRST)
				if (!nRST) begin
					x <= 0;
					y <= 0;
					TB_DPCM_IMAGE.pixel.req <= 0;
					TB_DPCM_IMAGE.pixel.x <= 0;
					TB_DPCM_IMAGE.pixel.y <= 0;
					TB_DPCM_IMAGE.pixel.data <= 0;
					TB_DPCM_IMAGE.pixel.frame_end <= 0;
					frame_stabilized_ff1 <= 0;
					frame_stabilized_ff2 <= 0;
					frame_stabilized_ff3 <= 0;
				end
				else begin
					frame_stabilized_ff1 <= frame_stabilized;
					frame_stabilized_ff2 <= frame_stabilized_ff1;
					if (TB_DPCM_IMAGE.dvp.VSYNC) begin
						x <= 0;
						y <= 0;
						frame_stabilized_ff3 <= frame_stabilized_ff2;
					end
					else if (TB_DPCM_IMAGE.dvp.HSYNC && frame_stabilized_ff3) begin
						if (x == 223) begin
							x <= 0;
							y <= y + 1;
						end
						else
							x <= x + 1;
						TB_DPCM_IMAGE.pixel.data <= TB_DPCM_IMAGE.dvp.D;
						TB_DPCM_IMAGE.pixel.x <= x;
						TB_DPCM_IMAGE.pixel.y <= y;
						TB_DPCM_IMAGE.pixel.frame_end <= (x == 223) && (y == 223);
						TB_DPCM_IMAGE.pixel.req <= ~TB_DPCM_IMAGE.pixel.req;
					end
				end
		end
	endgenerate
	assign cap.nRST = nrst;
	assign cap.frame_stabilized = frame_stabilized;
	generate
		if (1) begin : dpcm
			wire nRST;
			wire HSCLK;
			reg [7:0] pixel_data;
			reg [2:0] state;
			reg [7:0] A;
			reg [7:0] B;
			reg [7:0] C;
			wire [7:0] X;
			assign X = pixel_data;
			reg [7:0] X_hat;
			reg signed [8:0] residual;
			localparam signed [31:0] consts_QUANT_STRENGTH = 2;
			localparam signed [31:0] consts_SQ_SIZE = 8;
			reg signed [7:0] residual_q;
			reg [7:0] recon_pixel;
			reg [8:0] med_temp;
			wire signed [7:0] residual_q_tmp;
			reg signed [7:0] residual_recon;
			wire [7:0] max_AB;
			wire [7:0] min_AB;
			reg AgtB;
			reg CgteA;
			reg CgteB;
			reg ClteA;
			reg ClteB;
			reg signed [8:0] CmA;
			reg signed [8:0] CmB;
			reg xeq0;
			reg yeq0;
			(* async_reg = 1, keep = 1 *) reg req_ff1;
			(* async_reg = 1, keep = 1 *) reg req_ff2;
			reg req_prev;
			localparam signed [31:0] consts_FRAME_SIZE = 224;
			reg [7:0] pixel_x_reg;
			reg xeq0_reg;
			reg yeq0_reg;
			reg [7:0] pixel_data_reg;
			reg frame_end_reg;
			reg pending;
			reg pending_ack;
			always @(posedge HSCLK or negedge nRST)
				if (!nRST) begin
					req_ff1 <= 0;
					req_ff2 <= 0;
					req_prev <= 0;
					xeq0_reg <= 0;
					yeq0_reg <= 0;
					pixel_data_reg <= 0;
					frame_end_reg <= 0;
					pending <= 0;
					pixel_x_reg <= 0;
				end
				else begin
					req_ff1 <= TB_DPCM_IMAGE.pixel.req;
					req_ff2 <= req_ff1;
					if (pending_ack)
						pending <= 0;
					if (req_prev != req_ff2) begin
						req_prev <= req_ff2;
						pixel_x_reg <= TB_DPCM_IMAGE.pixel.x;
						xeq0_reg <= TB_DPCM_IMAGE.pixel.x == 0;
						yeq0_reg <= TB_DPCM_IMAGE.pixel.y == 0;
						pixel_data_reg <= TB_DPCM_IMAGE.pixel.data;
						frame_end_reg <= TB_DPCM_IMAGE.pixel.frame_end;
						pending <= 1;
					end
				end
			function automatic signed [7:0] quantize;
				input reg signed [8:0] residual;
				reg signed [9:0] magnitude;
				reg signed [9:0] quantized;
				begin
					magnitude = (residual < 0 ? -residual : residual);
					quantized = magnitude >> consts_QUANT_STRENGTH;
					if (residual < 0)
						quantized = -quantized;
					quantize = quantized[7:0];
				end
			endfunction
			always @(posedge HSCLK or negedge nRST)
				if (!nRST) begin
					TB_DPCM_IMAGE.mem.addr <= 0;
					TB_DPCM_IMAGE.mem.wr_en <= 0;
					state <= 3'd0;
					TB_DPCM_IMAGE.residual.valid <= 0;
					TB_DPCM_IMAGE.residual.data <= 0;
					TB_DPCM_IMAGE.residual.frame_end <= 0;
					pending_ack <= 0;
				end
				else
					(* full_case, parallel_case *)
					case (state)
						3'd0: begin
							TB_DPCM_IMAGE.residual.valid <= 0;
							TB_DPCM_IMAGE.mem.wr_en <= 0;
							if (pending) begin
								pending_ack <= 1;
								TB_DPCM_IMAGE.mem.addr <= pixel_x_reg;
								xeq0 <= xeq0_reg;
								yeq0 <= yeq0_reg;
								pixel_data <= pixel_data_reg;
								TB_DPCM_IMAGE.residual.frame_end <= frame_end_reg;
								state <= 3'd1;
							end
						end
						3'd1: begin
							pending_ack <= 0;
							state <= 3'd2;
						end
						3'd2: begin
							B <= TB_DPCM_IMAGE.mem.dout;
							if (yeq0) begin
								if (xeq0)
									X_hat <= 8'h80;
								else
									X_hat <= A;
								state <= 3'd5;
							end
							else if (xeq0) begin
								X_hat <= TB_DPCM_IMAGE.mem.dout;
								state <= 3'd5;
							end
							else begin
								med_temp <= {1'b0, A} + {1'b0, TB_DPCM_IMAGE.mem.dout};
								state <= 3'd3;
							end
						end
						3'd3: begin
							CmA = $signed({1'b0, C}) - $signed({1'b0, A});
							CmB = $signed({1'b0, C}) - $signed({1'b0, B});
							AgtB <= A > B;
							CgteA <= CmA >= 0;
							CgteB <= CmB >= 0;
							ClteA <= CmA <= 0;
							ClteB <= CmB <= 0;
							med_temp <= med_temp - {1'b0, C};
							state <= 3'd4;
						end
						3'd4: begin
							if (AgtB) begin
								if (CgteA)
									X_hat <= B;
								else if (ClteB)
									X_hat <= A;
								else
									X_hat <= med_temp[7:0];
							end
							else if (CgteB)
								X_hat <= A;
							else if (ClteA)
								X_hat <= B;
							else
								X_hat <= med_temp[7:0];
							state <= 3'd5;
						end
						3'd5: begin
							residual <= $signed({1'b0, X}) - $signed({1'b0, X_hat});
							state <= 3'd6;
						end
						3'd6: begin
							residual_q <= quantize(residual);
							residual_recon = {residual[7:consts_QUANT_STRENGTH], 2'b10};
							recon_pixel <= residual_recon + X_hat;
							state <= 3'd7;
						end
						3'd7: begin
							A <= recon_pixel;
							C <= B;
							TB_DPCM_IMAGE.residual.valid <= 1;
							TB_DPCM_IMAGE.residual.data <= residual_q;
							TB_DPCM_IMAGE.mem.din <= recon_pixel;
							TB_DPCM_IMAGE.mem.wr_en <= 1;
							state <= 3'd0;
						end
					endcase
		end
	endgenerate
	assign dpcm.nRST = nrst;
	assign dpcm.HSCLK = sysclk;
	generate
		if (1) begin : rice
			reg _sv2v_0;
			wire nRST;
			wire CLK;
			localparam signed [31:0] consts_QUANT_STRENGTH = 2;
			localparam signed [31:0] consts_SQ_SIZE = 8;
			wire [7:0] residual_u;
			assign residual_u = (TB_DPCM_IMAGE.residual.data << 1) ^ {consts_SQ_SIZE {TB_DPCM_IMAGE.residual.data[7]}};
			localparam signed [31:0] consts_K = 2;
			wire [(consts_SQ_SIZE - consts_K) - 1:0] q;
			wire [1:0] r;
			assign q = residual_u >> consts_K;
			assign r = residual_u[1:0];
			localparam signed [31:0] Q_THRESH = 24;
			reg [31:0] rice_codeword;
			reg [5:0] rice_len;
			always @(*) begin
				if (_sv2v_0)
					;
				if (q < Q_THRESH) begin
					rice_codeword = 4 | r;
					rice_len = (q + 1) + consts_K;
				end
				else begin
					rice_codeword = $unsigned(residual_u);
					rice_len = 32;
				end
			end
			reg [31:0] buf_reg;
			reg [5:0] buf_len;
			reg buf_valid;
			reg buf_frame_end;
			always @(posedge CLK or negedge nRST)
				if (!nRST) begin
					buf_reg <= 0;
					buf_len <= 0;
					buf_valid <= 0;
					buf_frame_end <= 0;
					TB_DPCM_IMAGE.codeword.d <= 0;
					TB_DPCM_IMAGE.codeword.length <= 0;
					TB_DPCM_IMAGE.codeword.valid <= 0;
					TB_DPCM_IMAGE.codeword.frame_end <= 0;
				end
				else begin
					buf_reg <= rice_codeword;
					buf_len <= rice_len;
					buf_valid <= TB_DPCM_IMAGE.residual.valid;
					buf_frame_end <= TB_DPCM_IMAGE.residual.frame_end;
					TB_DPCM_IMAGE.codeword.d <= buf_reg;
					TB_DPCM_IMAGE.codeword.length <= buf_len;
					TB_DPCM_IMAGE.codeword.valid <= buf_valid;
					TB_DPCM_IMAGE.codeword.frame_end <= buf_frame_end;
				end
			initial _sv2v_0 = 0;
		end
	endgenerate
	assign rice.nRST = nrst;
	assign rice.CLK = sysclk;
	generate
		if (1) begin : bitpacker
			wire nRST;
			wire CLK;
			reg [15:0] packed_data;
			reg packed_frame_end;
			reg packed_valid;
			reg [18:0] buffer;
			reg [15:0] cnt_oh;
			reg [31:0] input_shift;
			reg [3:0] nibbles_left;
			reg [1:0] tail_bits;
			reg input_frame_end;
			reg run_nibble;
			reg run_tail;
			reg run_flush;
			reg [15:0] emit_data;
			reg emit_valid;
			reg emit_frame_end;
			wire [18:0] nibble_buffer;
			wire [18:0] first_nibble_buffer;
			wire [18:0] tail1_buffer;
			wire [18:0] tail2_buffer;
			wire [18:0] tail3_buffer;
			assign nibble_buffer = (buffer << 4) | input_shift[3:0];
			assign first_nibble_buffer = (buffer << 4) | TB_DPCM_IMAGE.codeword.d[3:0];
			assign tail1_buffer = (buffer << 1) | input_shift[0];
			assign tail2_buffer = (buffer << 2) | input_shift[1:0];
			assign tail3_buffer = (buffer << 3) | input_shift[2:0];
			always @(posedge CLK or negedge nRST)
				if (!nRST) begin
					packed_data <= 0;
					packed_valid <= 0;
					packed_frame_end <= 0;
					emit_data <= 0;
					emit_valid <= 0;
					emit_frame_end <= 0;
					buffer <= 0;
					cnt_oh <= 16'b0000000000000001;
					input_shift <= 0;
					nibbles_left <= 0;
					tail_bits <= 0;
					input_frame_end <= 0;
					run_nibble <= 0;
					run_tail <= 0;
					run_flush <= 0;
				end
				else begin
					packed_data <= emit_data;
					packed_valid <= emit_valid;
					packed_frame_end <= emit_frame_end;
					emit_valid <= 0;
					emit_frame_end <= 0;
					if (run_nibble) begin
						if (|cnt_oh[15:12]) begin
							emit_data <= nibble_buffer[15:0];
							emit_valid <= 1;
							buffer <= nibble_buffer[18:16];
						end
						else
							buffer <= nibble_buffer;
						cnt_oh <= {cnt_oh[11:0], cnt_oh[15:12]};
						input_shift <= input_shift >> 4;
						if (nibbles_left == 1) begin
							run_nibble <= 0;
							if (tail_bits != 0)
								run_tail <= 1;
							else if (input_frame_end) begin
								if (cnt_oh[12])
									emit_frame_end <= 1;
								else
									run_flush <= 1;
							end
						end
						else
							nibbles_left <= nibbles_left - 1;
					end
					else if (run_tail) begin
						case (tail_bits)
							2'd1: begin
								if (cnt_oh[15]) begin
									emit_data <= tail1_buffer[15:0];
									emit_valid <= 1;
									buffer <= tail1_buffer[18:16];
								end
								else
									buffer <= tail1_buffer;
								cnt_oh <= {cnt_oh[14:0], cnt_oh[15]};
								if (input_frame_end) begin
									if (cnt_oh[15])
										emit_frame_end <= 1;
									else
										run_flush <= 1;
								end
							end
							2'd2: begin
								if (|cnt_oh[15:14]) begin
									emit_data <= tail2_buffer[15:0];
									emit_valid <= 1;
									buffer <= tail2_buffer[18:16];
								end
								else
									buffer <= tail2_buffer;
								cnt_oh <= {cnt_oh[13:0], cnt_oh[15:14]};
								if (input_frame_end) begin
									if (cnt_oh[14])
										emit_frame_end <= 1;
									else
										run_flush <= 1;
								end
							end
							default: begin
								if (|cnt_oh[15:13]) begin
									emit_data <= tail3_buffer[15:0];
									emit_valid <= 1;
									buffer <= tail3_buffer[18:16];
								end
								else
									buffer <= tail3_buffer;
								cnt_oh <= {cnt_oh[12:0], cnt_oh[15:13]};
								if (input_frame_end) begin
									if (cnt_oh[13])
										emit_frame_end <= 1;
									else
										run_flush <= 1;
								end
							end
						endcase
						run_tail <= 0;
					end
					else if (run_flush) begin
						emit_data <= buffer[15:0];
						emit_valid <= 1;
						emit_frame_end <= 1;
						buffer <= 0;
						cnt_oh <= 16'b0000000000000001;
						run_flush <= 0;
					end
					else if (TB_DPCM_IMAGE.codeword.valid) begin
						tail_bits <= TB_DPCM_IMAGE.codeword.length[1:0];
						input_frame_end <= TB_DPCM_IMAGE.codeword.frame_end;
						input_shift <= TB_DPCM_IMAGE.codeword.d;
						if (TB_DPCM_IMAGE.codeword.length >= 4) begin
							if (|cnt_oh[15:12]) begin
								emit_data <= first_nibble_buffer[15:0];
								emit_valid <= 1;
								buffer <= first_nibble_buffer[18:16];
							end
							else
								buffer <= first_nibble_buffer;
							cnt_oh <= {cnt_oh[11:0], cnt_oh[15:12]};
							input_shift <= TB_DPCM_IMAGE.codeword.d >> 4;
							if (TB_DPCM_IMAGE.codeword.length[5:2] == 1) begin
								if (TB_DPCM_IMAGE.codeword.length[1:0] != 0)
									run_tail <= 1;
								else if (TB_DPCM_IMAGE.codeword.frame_end) begin
									if (cnt_oh[12])
										emit_frame_end <= 1;
									else
										run_flush <= 1;
								end
							end
							else begin
								nibbles_left <= TB_DPCM_IMAGE.codeword.length[5:2] - 1;
								run_nibble <= 1;
							end
						end
						else
							run_tail <= 1;
					end
				end
		end
	endgenerate
	assign bitpacker.nRST = nrst;
	assign bitpacker.CLK = sysclk;
	assign packed_data = bitpacker.packed_data;
	assign packed_frame_end = bitpacker.packed_frame_end;
	assign packed_valid = bitpacker.packed_valid;
	always @(posedge sysclk) begin
		mem.dout <= line_mem[mem.addr];
		if (mem.wr_en)
			line_mem[mem.addr] <= mem.din[7:0];
	end
	always @(posedge sysclk) begin
		if (((nrst && (pixel.req !== 1'bx)) && (pixel.req !== pixel_req_seen)) && (pclk_count < 16)) begin
			$display("PIX req=%b x=%0d y=%0d d=%02x", pixel.req, pixel.x, pixel.y, pixel.data);
			pclk_count = pclk_count + 1;
			pixel_req_seen = pixel.req;
		end
		if (nrst && residual.valid)
			residual_count = residual_count + 1;
		if ((nrst && residual.valid) && (residual_count < 16))
			$display("RES[%0d] q=%02x dpcm(x=%0d y0=%b X=%02x Xhat=%02x res=%0d recon=%02x)", residual_count, residual.data, dpcm.pixel_x_reg, dpcm.yeq0, dpcm.X, dpcm.X_hat, dpcm.residual, dpcm.recon_pixel);
		if (nrst && codeword.valid) begin
			if (codeword_count < 16)
				$display("CODE[%0d] d=%02x len=%0d", codeword_count, codeword.d, codeword.length);
			codeword_count = codeword_count + 1;
		end
	end
	always @(negedge sysclk)
		if (nrst && packed_valid) begin
			$fwrite(fd, "%04x %0d\n", packed_data, packed_frame_end);
			packed_count = packed_count + 1;
		end
	initial begin
		dvp.PCLK = 0;
		forever #(35.7142857) dvp.PCLK = ~dvp.PCLK;
	end
	task automatic send_frame;
		integer x;
		integer y;
		begin
			dvp.D = 0;
			dvp.HSYNC = 0;
			dvp.VSYNC = 1;
			repeat (3) @(posedge dvp.PCLK)
				;
			dvp.VSYNC = 0;
			for (y = 0; y < H; y = y + 1)
				begin
					dvp.HSYNC = 1;
					for (x = 0; x < W; x = x + 1)
						begin
							@(negedge dvp.PCLK)
								;
							dvp.D = image[(y * W) + x];
						end
					@(negedge dvp.PCLK)
						;
					dvp.HSYNC = 0;
					repeat (2) @(posedge dvp.PCLK)
						;
				end
			repeat (3) @(posedge dvp.PCLK)
				;
		end
	endtask
	initial begin
		fd = $fopen(rtl_file, "w");
		#(0.1) nrst = 0;
		#(100) nrst = 1;
		frame_stabilized = 1;
		send_frame;
		repeat (3000) @(posedge sysclk)
			;
		$fclose(fd);
		$display("TB_DPCM_IMAGE residuals=%0d packed=%0d", residual_count, packed_count);
		if (residual_count != (W * H))
			$display("Error [%0t] logic/src/sim/tb_dpcm_image.sv:126:36 - TB_DPCM_IMAGE.<unnamed_block>.<unnamed_block>\n msg: ", $time, "DPCM lost pixels: got %0d expected %0d", residual_count, W * H);
		if (packed_count == 0)
			$display("Error [%0t] logic/src/sim/tb_dpcm_image.sv:127:32 - TB_DPCM_IMAGE.<unnamed_block>.<unnamed_block>\n msg: ", $time, "No packed output");
		if (residual_count != (W * H)) begin
			$display("Fatal [%0t] logic/src/sim/tb_dpcm_image.sv:128:36 - TB_DPCM_IMAGE.<unnamed_block>.<unnamed_block>", $time);
			$finish;
		end
		$finish;
	end
endmodule
