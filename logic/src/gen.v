module MAIN (
	dvp0_d0,
	dvp0_d1,
	dvp0_d2,
	dvp0_d3,
	dvp0_d4,
	dvp0_d5,
	dvp0_d6,
	dvp0_d7,
	dvp0_hsync,
	dvp0_pclk,
	dvp0_vsync,
	dvp0_xclk,
	dvp1_d0,
	dvp1_d1,
	dvp1_d2,
	dvp1_d3,
	dvp1_d4,
	dvp1_d5,
	dvp1_d6,
	dvp1_d7,
	dvp1_hsync,
	dvp1_pclk,
	dvp1_vsync,
	dvp1_xclk,
	dvp2_d0,
	dvp2_d1,
	dvp2_d2,
	dvp2_d3,
	dvp2_d4,
	dvp2_d5,
	dvp2_d6,
	dvp2_d7,
	dvp2_hsync,
	dvp2_pclk,
	dvp2_vsync,
	dvp2_xclk,
	parlio_clk,
	parlio_d0,
	parlio_d1,
	parlio_d2,
	parlio_d3,
	parlio_d4,
	parlio_d5,
	parlio_d6,
	parlio_d7,
	parlio_valid,
	cam_stabilized_out_data,
	cam_stabilized_out_en,
	cambuf_int0_in,
	cambuf_int1_in,
	cambuf_int2_in,
	cam_frame_end0_in,
	cam_frame_end1_in,
	cam_frame_end2_in,
	sys_clock,
	bus_clock,
	resetn,
	slave_ahb_hsel,
	slave_ahb_hready,
	slave_ahb_hreadyout,
	slave_ahb_htrans,
	slave_ahb_hsize,
	slave_ahb_hburst,
	slave_ahb_hwrite,
	slave_ahb_haddr,
	slave_ahb_hwdata,
	slave_ahb_hresp,
	slave_ahb_hrdata
);
	inout dvp0_d0;
	inout dvp0_d1;
	inout dvp0_d2;
	inout dvp0_d3;
	inout dvp0_d4;
	inout dvp0_d5;
	inout dvp0_d6;
	inout dvp0_d7;
	inout dvp0_hsync;
	inout dvp0_pclk;
	inout dvp0_vsync;
	inout dvp0_xclk;
	inout dvp1_d0;
	inout dvp1_d1;
	inout dvp1_d2;
	inout dvp1_d3;
	inout dvp1_d4;
	inout dvp1_d5;
	inout dvp1_d6;
	inout dvp1_d7;
	inout dvp1_hsync;
	inout dvp1_pclk;
	inout dvp1_vsync;
	inout dvp1_xclk;
	inout dvp2_d0;
	inout dvp2_d1;
	inout dvp2_d2;
	inout dvp2_d3;
	inout dvp2_d4;
	inout dvp2_d5;
	inout dvp2_d6;
	inout dvp2_d7;
	inout dvp2_hsync;
	inout dvp2_pclk;
	inout dvp2_vsync;
	inout dvp2_xclk;
	inout parlio_clk;
	inout parlio_d0;
	inout parlio_d1;
	inout parlio_d2;
	inout parlio_d3;
	inout parlio_d4;
	inout parlio_d5;
	inout parlio_d6;
	inout parlio_d7;
	inout parlio_valid;
	input cam_stabilized_out_data;
	input cam_stabilized_out_en;
	output tri0 cambuf_int0_in;
	output tri0 cambuf_int1_in;
	output tri0 cambuf_int2_in;
	output tri0 cam_frame_end0_in;
	output tri0 cam_frame_end1_in;
	output tri0 cam_frame_end2_in;
	input sys_clock;
	input bus_clock;
	input resetn;
	output tri0 slave_ahb_hsel;
	output tri1 slave_ahb_hready;
	input slave_ahb_hreadyout;
	output tri0 [1:0] slave_ahb_htrans;
	output tri0 [2:0] slave_ahb_hsize;
	output tri0 [2:0] slave_ahb_hburst;
	output tri0 slave_ahb_hwrite;
	output tri0 [31:0] slave_ahb_haddr;
	output tri0 [31:0] slave_ahb_hwdata;
	input slave_ahb_hresp;
	input [31:0] slave_ahb_hrdata;
	generate
		if (1) begin : ahb
			reg hsel;
			reg hready;
			wire hreadyout;
			reg [1:0] htrans;
			reg [2:0] hsize;
			reg [2:0] hburst;
			reg hwrite;
			reg [31:0] haddr;
			reg [31:0] hwdata;
			wire hresp;
			wire [31:0] hrdata;
		end
	endgenerate
	assign ahb.hreadyout = slave_ahb_hreadyout;
	assign ahb.hresp = slave_ahb_hresp;
	assign ahb.hrdata = slave_ahb_hrdata;
	assign slave_ahb_hsel = ahb.hsel;
	assign slave_ahb_hready = ahb.hready;
	assign slave_ahb_htrans = ahb.htrans;
	assign slave_ahb_hsize = ahb.hsize;
	assign slave_ahb_hburst = ahb.hburst;
	assign slave_ahb_hwrite = ahb.hwrite;
	assign slave_ahb_haddr = ahb.haddr;
	assign slave_ahb_hwdata = ahb.hwdata;
	generate
		if (1) begin : dvp0
			wire [7:0] D;
			wire PCLK;
			wire VSYNC;
			wire HSYNC;
		end
	endgenerate
	assign dvp0.D = {dvp0_d7, dvp0_d6, dvp0_d5, dvp0_d4, dvp0_d3, dvp0_d2, dvp0_d1, dvp0_d0};
	assign dvp0.PCLK = dvp0_pclk;
	assign dvp0.VSYNC = dvp0_vsync;
	assign dvp0.HSYNC = dvp0_hsync;
	generate
		if (1) begin : dvp1
			wire [7:0] D;
			wire PCLK;
			wire VSYNC;
			wire HSYNC;
		end
	endgenerate
	assign dvp1.D = {dvp1_d7, dvp1_d6, dvp1_d5, dvp1_d4, dvp1_d3, dvp1_d2, dvp1_d1, dvp1_d0};
	assign dvp1.PCLK = dvp1_pclk;
	assign dvp1.VSYNC = dvp1_vsync;
	assign dvp1.HSYNC = dvp1_hsync;
	generate
		if (1) begin : dvp2
			wire [7:0] D;
			wire PCLK;
			wire VSYNC;
			wire HSYNC;
		end
	endgenerate
	assign dvp2.D = {dvp2_d7, dvp2_d6, dvp2_d5, dvp2_d4, dvp2_d3, dvp2_d2, dvp2_d1, dvp2_d0};
	assign dvp2.PCLK = dvp2_pclk;
	assign dvp2.VSYNC = dvp2_vsync;
	assign dvp2.HSYNC = dvp2_hsync;
	genvar _arr_FD80E;
	generate
		for (_arr_FD80E = 0; _arr_FD80E <= 2; _arr_FD80E = _arr_FD80E + 1) begin : dmafifos
			reg wr_en;
			reg rd_en;
			wire [17:0] dout;
			reg [17:0] din;
			reg [7:0] addr;
		end
	endgenerate
	wire [47:0] bitpack_outs;
	wire [0:2] bitpack_valids;
	wire [0:2] bitpack_frame_ends;
	wire cam_stabilized;
	assign cam_stabilized = cam_stabilized_out_data & cam_stabilized_out_en;
	localparam _bbase_933EC_dmafifo = 0;
	generate
		if (1) begin : cam0
			wire nRST;
			wire SYSCLK;
			wire cam_stabilized;
			wire [15:0] bitpack_out;
			wire bitpack_frame_end;
			wire bitpack_valid;
			localparam _mbase_dmafifo = _bbase_933EC_dmafifo;
			if (1) begin : pixel
				localparam signed [31:0] consts_FRAME_SIZE = 224;
				reg [7:0] x;
				reg [7:0] y;
				reg [7:0] data;
				reg frame_end;
				reg req;
			end
			if (1) begin : dvp_cap
				wire nRST;
				wire frame_stabilized;
				(* async_reg = 1, keep = 1 *) reg frame_stabilized_ff1;
				(* async_reg = 1, keep = 1 *) reg frame_stabilized_ff2;
				reg frame_stabilized_ff3;
				localparam signed [31:0] consts_FRAME_SIZE = 224;
				reg [7:0] x;
				reg [7:0] y;
				always @(posedge MAIN.dvp0.PCLK or negedge nRST)
					if (!nRST) begin
						x <= 0;
						y <= 0;
						MAIN.cam0.pixel.req <= 0;
						MAIN.cam0.pixel.x <= 0;
						MAIN.cam0.pixel.y <= 0;
						MAIN.cam0.pixel.data <= 0;
						MAIN.cam0.pixel.frame_end <= 0;
						frame_stabilized_ff1 <= 0;
						frame_stabilized_ff2 <= 0;
						frame_stabilized_ff3 <= 0;
					end
					else begin
						frame_stabilized_ff1 <= frame_stabilized;
						frame_stabilized_ff2 <= frame_stabilized_ff1;
						if (MAIN.dvp0.VSYNC) begin
							x <= 0;
							y <= 0;
							frame_stabilized_ff3 <= frame_stabilized_ff2;
						end
						else if (MAIN.dvp0.HSYNC && frame_stabilized_ff3) begin
							if (x == 223) begin
								x <= 0;
								y <= y + 1;
							end
							else
								x <= x + 1;
							MAIN.cam0.pixel.data <= MAIN.dvp0.D;
							MAIN.cam0.pixel.x <= x;
							MAIN.cam0.pixel.y <= y;
							MAIN.cam0.pixel.frame_end <= (x == 223) && (y == 223);
							MAIN.cam0.pixel.req <= ~MAIN.cam0.pixel.req;
						end
					end
			end
			assign dvp_cap.nRST = nRST;
			assign dvp_cap.frame_stabilized = cam_stabilized;
			if (1) begin : linebuf
				reg wr_en;
				wire [15:0] dout;
				reg [15:0] din;
				reg [7:0] addr;
			end
			localparam _bbase_05324_port_b = 0;
			if (1) begin : M9K
				wire clk_a;
				wire clk_b;
				localparam _mbase_port_b = _bbase_05324_port_b;
				wire [8:0] addr_a;
				wire [8:0] addr_b;
				wire [17:0] data_out_a;
				assign addr_a = {1'b0, MAIN.cam0.linebuf.addr};
				assign addr_b = {1'b1, MAIN.dmafifos[_mbase_port_b].addr};
				alta_ram9k #(
					.DATA_WIDTH_A(18),
					.ADDR_WIDTH_A(9),
					.BYTE_WIDTH_A(2),
					.DATA_WIDTH_B(18),
					.ADDR_WIDTH_B(9),
					.BYTE_WIDTH_B(2),
					.INIT_VAL(0),
					.CLKMODE("independent"),
					.OPERATION_MODE("bidir_dual_port"),
					.PACKEDMODE("no"),
					.PORTA_CLKIN_EN("yes"),
					.PORTA_CLKOUT_EN("yes"),
					.PORTB_CLKIN_EN("yes"),
					.PORTB_CLKOUT_EN("yes"),
					.PORTA_RSTIN_EN("yes"),
					.PORTA_RSTOUT_EN("yes"),
					.PORTB_RSTIN_EN("yes"),
					.PORTB_RSTOUT_EN("yes"),
					.PORTA_WRITEMODE("normal"),
					.PORTB_WRITEMODE("normal"),
					.PORTA_OUTREG("no"),
					.PORTB_OUTREG("yes"),
					.INIT_PORT("a")
				) inst(
					.DataInA({2'b00, MAIN.cam0.linebuf.din}),
					.DataInB(MAIN.dmafifos[_mbase_port_b].din),
					.DataOutA(data_out_a),
					.DataOutB(MAIN.dmafifos[_mbase_port_b].dout),
					.AddressA(addr_a),
					.AddressB(addr_b),
					.ByteEnA(2'b11),
					.ByteEnB(2'b11),
					.Clk0(clk_a),
					.ClkEn0(1'b1),
					.AsyncReset0(1'b0),
					.Clk1(clk_b),
					.ClkEn1(1'b1),
					.AsyncReset1(1'b0),
					.AddressStallA(1'b0),
					.WeA(MAIN.cam0.linebuf.wr_en),
					.ReA(1'b1),
					.AddressStallB(1'b0),
					.WeB(MAIN.dmafifos[_mbase_port_b].wr_en),
					.ReB(MAIN.dmafifos[_mbase_port_b].rd_en)
				);
				assign MAIN.cam0.linebuf.dout = data_out_a[15:0];
			end
			assign M9K.clk_a = SYSCLK;
			assign M9K.clk_b = SYSCLK;
			if (1) begin : res
				localparam signed [31:0] consts_QUANT_STRENGTH = 2;
				localparam signed [31:0] consts_SQ_SIZE = 8;
				reg signed [7:0] data;
				reg valid;
				reg frame_end;
			end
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
				wire signed [7:0] residual_recon;
				reg signed [8:0] residual_now;
				reg signed [7:0] residual_q_now;
				reg signed [9:0] residual_recon_now;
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
						req_ff1 <= MAIN.cam0.pixel.req;
						req_ff2 <= req_ff1;
						if (pending_ack)
							pending <= 0;
						if (req_prev != req_ff2) begin
							req_prev <= req_ff2;
							pixel_x_reg <= MAIN.cam0.pixel.x;
							xeq0_reg <= MAIN.cam0.pixel.x == 0;
							yeq0_reg <= MAIN.cam0.pixel.y == 0;
							pixel_data_reg <= MAIN.cam0.pixel.data;
							frame_end_reg <= MAIN.cam0.pixel.frame_end;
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
						MAIN.cam0.linebuf.addr <= 0;
						MAIN.cam0.linebuf.wr_en <= 0;
						state <= 3'd0;
						MAIN.cam0.res.valid <= 0;
						MAIN.cam0.res.data <= 0;
						MAIN.cam0.res.frame_end <= 0;
						pending_ack <= 0;
					end
					else
						(* full_case, parallel_case *)
						case (state)
							3'd0: begin
								MAIN.cam0.res.valid <= 0;
								MAIN.cam0.linebuf.wr_en <= 0;
								if (pending) begin
									pending_ack <= 1;
									MAIN.cam0.linebuf.addr <= pixel_x_reg;
									xeq0 <= xeq0_reg;
									yeq0 <= yeq0_reg;
									pixel_data <= pixel_data_reg;
									MAIN.cam0.res.frame_end <= frame_end_reg;
									state <= 3'd1;
								end
							end
							3'd1: begin
								pending_ack <= 0;
								state <= 3'd2;
							end
							3'd2: begin
								B <= MAIN.cam0.linebuf.dout;
								if (yeq0) begin
									if (xeq0)
										X_hat <= 8'h80;
									else
										X_hat <= A;
									state <= 3'd5;
								end
								else if (xeq0) begin
									X_hat <= MAIN.cam0.linebuf.dout;
									state <= 3'd5;
								end
								else begin
									med_temp <= {1'b0, A} + {1'b0, MAIN.cam0.linebuf.dout};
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
								residual_now = $signed({1'b0, X}) - $signed({1'b0, X_hat});
								residual <= residual_now;
								residual_q_now = quantize(residual_now);
								residual_q <= residual_q_now;
								residual_recon_now = {residual_now[7:consts_QUANT_STRENGTH], 2'b10};
								recon_pixel <= residual_recon_now + X_hat;
								state <= 3'd6;
							end
							3'd6: begin
								A <= recon_pixel;
								C <= B;
								MAIN.cam0.res.valid <= 1;
								MAIN.cam0.res.data <= residual_q;
								MAIN.cam0.linebuf.din <= recon_pixel;
								MAIN.cam0.linebuf.wr_en <= 1;
								state <= 3'd0;
							end
						endcase
			end
			assign dpcm.nRST = nRST;
			assign dpcm.HSCLK = SYSCLK;
			if (1) begin : rice_codeword
				reg [15:0] d;
				reg [4:0] length;
				reg valid;
				reg frame_end;
			end
			if (1) begin : rice16
				reg _sv2v_0;
				wire nRST;
				wire CLK;
				localparam signed [31:0] consts_QUANT_STRENGTH = 2;
				localparam signed [31:0] consts_SQ_SIZE = 8;
				wire [7:0] residual_u;
				assign residual_u = (MAIN.cam0.res.data << 1) ^ {consts_SQ_SIZE {MAIN.cam0.res.data[7]}};
				localparam signed [31:0] consts_K = 2;
				wire [(consts_SQ_SIZE - consts_K) - 1:0] q;
				wire [1:0] r;
				assign q = residual_u >> consts_K;
				assign r = residual_u[1:0];
				localparam signed [31:0] MAX_CODE_BITS = 16;
				localparam signed [31:0] Q_THRESH = MAX_CODE_BITS - consts_SQ_SIZE;
				reg [15:0] rice_codeword;
				reg [4:0] rice_len;
				always @(*) begin
					if (_sv2v_0)
						;
					if (q < Q_THRESH) begin
						rice_codeword = 4 | r;
						rice_len = (q + 1) + consts_K;
					end
					else begin
						rice_codeword = $unsigned(residual_u);
						rice_len = MAX_CODE_BITS;
					end
				end
				reg [15:0] buf_reg;
				reg [4:0] buf_len;
				reg buf_valid;
				reg buf_frame_end;
				always @(posedge CLK or negedge nRST)
					if (!nRST) begin
						buf_reg <= 0;
						buf_len <= 0;
						buf_valid <= 0;
						buf_frame_end <= 0;
						MAIN.cam0.rice_codeword.d <= 0;
						MAIN.cam0.rice_codeword.length <= 0;
						MAIN.cam0.rice_codeword.valid <= 0;
						MAIN.cam0.rice_codeword.frame_end <= 0;
					end
					else begin
						buf_reg <= rice_codeword;
						buf_len <= rice_len;
						buf_valid <= MAIN.cam0.res.valid;
						buf_frame_end <= MAIN.cam0.res.frame_end;
						MAIN.cam0.rice_codeword.d <= buf_reg;
						MAIN.cam0.rice_codeword.length <= buf_len;
						MAIN.cam0.rice_codeword.valid <= buf_valid;
						MAIN.cam0.rice_codeword.frame_end <= buf_frame_end;
					end
				initial _sv2v_0 = 0;
			end
			assign rice16.nRST = nRST;
			assign rice16.CLK = SYSCLK;
			if (1) begin : bitpacker16
				wire nRST;
				wire CLK;
				wire [15:0] packed_data;
				wire packed_frame_end;
				wire packed_valid;
				reg [18:0] buffer;
				reg [15:0] cnt_oh;
				reg [15:0] input_shift;
				reg [2:0] nibbles_left;
				reg [1:0] tail_bits;
				reg input_frame_end;
				reg run_nibble;
				reg run_tail;
				reg run_flush;
				reg [15:0] emit_data;
				reg emit_valid;
				reg emit_frame_end;
				assign packed_data = emit_data;
				assign packed_valid = emit_valid;
				assign packed_frame_end = emit_frame_end;
				wire [18:0] nibble_buffer;
				wire [18:0] first_nibble_buffer;
				wire [18:0] tail1_buffer;
				wire [18:0] tail2_buffer;
				wire [18:0] tail3_buffer;
				assign nibble_buffer = (buffer << 4) | input_shift[3:0];
				assign first_nibble_buffer = (buffer << 4) | MAIN.cam0.rice_codeword.d[3:0];
				assign tail1_buffer = (buffer << 1) | input_shift[0];
				assign tail2_buffer = (buffer << 2) | input_shift[1:0];
				assign tail3_buffer = (buffer << 3) | input_shift[2:0];
				always @(posedge CLK or negedge nRST)
					if (!nRST) begin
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
						else if (MAIN.cam0.rice_codeword.valid) begin
							tail_bits <= MAIN.cam0.rice_codeword.length[1:0];
							input_frame_end <= MAIN.cam0.rice_codeword.frame_end;
							input_shift <= MAIN.cam0.rice_codeword.d;
							if (MAIN.cam0.rice_codeword.length >= 4) begin
								if (|cnt_oh[15:12]) begin
									emit_data <= first_nibble_buffer[15:0];
									emit_valid <= 1;
									buffer <= first_nibble_buffer[18:16];
								end
								else
									buffer <= first_nibble_buffer;
								cnt_oh <= {cnt_oh[11:0], cnt_oh[15:12]};
								input_shift <= MAIN.cam0.rice_codeword.d >> 4;
								if (MAIN.cam0.rice_codeword.length[4:2] == 1) begin
									if (MAIN.cam0.rice_codeword.length[1:0] != 0)
										run_tail <= 1;
									else if (MAIN.cam0.rice_codeword.frame_end) begin
										if (cnt_oh[12])
											emit_frame_end <= 1;
										else
											run_flush <= 1;
									end
								end
								else begin
									nibbles_left <= MAIN.cam0.rice_codeword.length[4:2] - 1;
									run_nibble <= 1;
								end
							end
							else
								run_tail <= 1;
						end
					end
			end
			assign bitpacker16.nRST = nRST;
			assign bitpacker16.CLK = SYSCLK;
			assign bitpack_out = bitpacker16.packed_data;
			assign bitpack_frame_end = bitpacker16.packed_frame_end;
			assign bitpack_valid = bitpacker16.packed_valid;
		end
	endgenerate
	assign cam0.nRST = resetn;
	assign cam0.SYSCLK = sys_clock;
	assign cam0.cam_stabilized = cam_stabilized;
	assign bitpack_outs[32+:16] = cam0.bitpack_out;
	assign bitpack_frame_ends[0] = cam0.bitpack_frame_end;
	assign bitpack_valids[0] = cam0.bitpack_valid;
	localparam _bbase_3540D_dmafifo = 1;
	generate
		if (1) begin : cam1
			wire nRST;
			wire SYSCLK;
			wire cam_stabilized;
			wire [15:0] bitpack_out;
			wire bitpack_frame_end;
			wire bitpack_valid;
			localparam _mbase_dmafifo = _bbase_3540D_dmafifo;
			if (1) begin : pixel
				localparam signed [31:0] consts_FRAME_SIZE = 224;
				reg [7:0] x;
				reg [7:0] y;
				reg [7:0] data;
				reg frame_end;
				reg req;
			end
			if (1) begin : dvp_cap
				wire nRST;
				wire frame_stabilized;
				(* async_reg = 1, keep = 1 *) reg frame_stabilized_ff1;
				(* async_reg = 1, keep = 1 *) reg frame_stabilized_ff2;
				reg frame_stabilized_ff3;
				localparam signed [31:0] consts_FRAME_SIZE = 224;
				reg [7:0] x;
				reg [7:0] y;
				always @(posedge MAIN.dvp1.PCLK or negedge nRST)
					if (!nRST) begin
						x <= 0;
						y <= 0;
						MAIN.cam1.pixel.req <= 0;
						MAIN.cam1.pixel.x <= 0;
						MAIN.cam1.pixel.y <= 0;
						MAIN.cam1.pixel.data <= 0;
						MAIN.cam1.pixel.frame_end <= 0;
						frame_stabilized_ff1 <= 0;
						frame_stabilized_ff2 <= 0;
						frame_stabilized_ff3 <= 0;
					end
					else begin
						frame_stabilized_ff1 <= frame_stabilized;
						frame_stabilized_ff2 <= frame_stabilized_ff1;
						if (MAIN.dvp1.VSYNC) begin
							x <= 0;
							y <= 0;
							frame_stabilized_ff3 <= frame_stabilized_ff2;
						end
						else if (MAIN.dvp1.HSYNC && frame_stabilized_ff3) begin
							if (x == 223) begin
								x <= 0;
								y <= y + 1;
							end
							else
								x <= x + 1;
							MAIN.cam1.pixel.data <= MAIN.dvp1.D;
							MAIN.cam1.pixel.x <= x;
							MAIN.cam1.pixel.y <= y;
							MAIN.cam1.pixel.frame_end <= (x == 223) && (y == 223);
							MAIN.cam1.pixel.req <= ~MAIN.cam1.pixel.req;
						end
					end
			end
			assign dvp_cap.nRST = nRST;
			assign dvp_cap.frame_stabilized = cam_stabilized;
			if (1) begin : linebuf
				reg wr_en;
				wire [15:0] dout;
				reg [15:0] din;
				reg [7:0] addr;
			end
			localparam _bbase_676B5_port_b = 1;
			if (1) begin : M9K
				wire clk_a;
				wire clk_b;
				localparam _mbase_port_b = _bbase_676B5_port_b;
				wire [8:0] addr_a;
				wire [8:0] addr_b;
				wire [17:0] data_out_a;
				assign addr_a = {1'b0, MAIN.cam1.linebuf.addr};
				assign addr_b = {1'b1, MAIN.dmafifos[_mbase_port_b].addr};
				alta_ram9k #(
					.DATA_WIDTH_A(18),
					.ADDR_WIDTH_A(9),
					.BYTE_WIDTH_A(2),
					.DATA_WIDTH_B(18),
					.ADDR_WIDTH_B(9),
					.BYTE_WIDTH_B(2),
					.INIT_VAL(0),
					.CLKMODE("independent"),
					.OPERATION_MODE("bidir_dual_port"),
					.PACKEDMODE("no"),
					.PORTA_CLKIN_EN("yes"),
					.PORTA_CLKOUT_EN("yes"),
					.PORTB_CLKIN_EN("yes"),
					.PORTB_CLKOUT_EN("yes"),
					.PORTA_RSTIN_EN("yes"),
					.PORTA_RSTOUT_EN("yes"),
					.PORTB_RSTIN_EN("yes"),
					.PORTB_RSTOUT_EN("yes"),
					.PORTA_WRITEMODE("normal"),
					.PORTB_WRITEMODE("normal"),
					.PORTA_OUTREG("no"),
					.PORTB_OUTREG("yes"),
					.INIT_PORT("a")
				) inst(
					.DataInA({2'b00, MAIN.cam1.linebuf.din}),
					.DataInB(MAIN.dmafifos[_mbase_port_b].din),
					.DataOutA(data_out_a),
					.DataOutB(MAIN.dmafifos[_mbase_port_b].dout),
					.AddressA(addr_a),
					.AddressB(addr_b),
					.ByteEnA(2'b11),
					.ByteEnB(2'b11),
					.Clk0(clk_a),
					.ClkEn0(1'b1),
					.AsyncReset0(1'b0),
					.Clk1(clk_b),
					.ClkEn1(1'b1),
					.AsyncReset1(1'b0),
					.AddressStallA(1'b0),
					.WeA(MAIN.cam1.linebuf.wr_en),
					.ReA(1'b1),
					.AddressStallB(1'b0),
					.WeB(MAIN.dmafifos[_mbase_port_b].wr_en),
					.ReB(MAIN.dmafifos[_mbase_port_b].rd_en)
				);
				assign MAIN.cam1.linebuf.dout = data_out_a[15:0];
			end
			assign M9K.clk_a = SYSCLK;
			assign M9K.clk_b = SYSCLK;
			if (1) begin : res
				localparam signed [31:0] consts_QUANT_STRENGTH = 2;
				localparam signed [31:0] consts_SQ_SIZE = 8;
				reg signed [7:0] data;
				reg valid;
				reg frame_end;
			end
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
				wire signed [7:0] residual_recon;
				reg signed [8:0] residual_now;
				reg signed [7:0] residual_q_now;
				reg signed [9:0] residual_recon_now;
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
						req_ff1 <= MAIN.cam1.pixel.req;
						req_ff2 <= req_ff1;
						if (pending_ack)
							pending <= 0;
						if (req_prev != req_ff2) begin
							req_prev <= req_ff2;
							pixel_x_reg <= MAIN.cam1.pixel.x;
							xeq0_reg <= MAIN.cam1.pixel.x == 0;
							yeq0_reg <= MAIN.cam1.pixel.y == 0;
							pixel_data_reg <= MAIN.cam1.pixel.data;
							frame_end_reg <= MAIN.cam1.pixel.frame_end;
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
						MAIN.cam1.linebuf.addr <= 0;
						MAIN.cam1.linebuf.wr_en <= 0;
						state <= 3'd0;
						MAIN.cam1.res.valid <= 0;
						MAIN.cam1.res.data <= 0;
						MAIN.cam1.res.frame_end <= 0;
						pending_ack <= 0;
					end
					else
						(* full_case, parallel_case *)
						case (state)
							3'd0: begin
								MAIN.cam1.res.valid <= 0;
								MAIN.cam1.linebuf.wr_en <= 0;
								if (pending) begin
									pending_ack <= 1;
									MAIN.cam1.linebuf.addr <= pixel_x_reg;
									xeq0 <= xeq0_reg;
									yeq0 <= yeq0_reg;
									pixel_data <= pixel_data_reg;
									MAIN.cam1.res.frame_end <= frame_end_reg;
									state <= 3'd1;
								end
							end
							3'd1: begin
								pending_ack <= 0;
								state <= 3'd2;
							end
							3'd2: begin
								B <= MAIN.cam1.linebuf.dout;
								if (yeq0) begin
									if (xeq0)
										X_hat <= 8'h80;
									else
										X_hat <= A;
									state <= 3'd5;
								end
								else if (xeq0) begin
									X_hat <= MAIN.cam1.linebuf.dout;
									state <= 3'd5;
								end
								else begin
									med_temp <= {1'b0, A} + {1'b0, MAIN.cam1.linebuf.dout};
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
								residual_now = $signed({1'b0, X}) - $signed({1'b0, X_hat});
								residual <= residual_now;
								residual_q_now = quantize(residual_now);
								residual_q <= residual_q_now;
								residual_recon_now = {residual_now[7:consts_QUANT_STRENGTH], 2'b10};
								recon_pixel <= residual_recon_now + X_hat;
								state <= 3'd6;
							end
							3'd6: begin
								A <= recon_pixel;
								C <= B;
								MAIN.cam1.res.valid <= 1;
								MAIN.cam1.res.data <= residual_q;
								MAIN.cam1.linebuf.din <= recon_pixel;
								MAIN.cam1.linebuf.wr_en <= 1;
								state <= 3'd0;
							end
						endcase
			end
			assign dpcm.nRST = nRST;
			assign dpcm.HSCLK = SYSCLK;
			if (1) begin : rice_codeword
				reg [15:0] d;
				reg [4:0] length;
				reg valid;
				reg frame_end;
			end
			if (1) begin : rice16
				reg _sv2v_0;
				wire nRST;
				wire CLK;
				localparam signed [31:0] consts_QUANT_STRENGTH = 2;
				localparam signed [31:0] consts_SQ_SIZE = 8;
				wire [7:0] residual_u;
				assign residual_u = (MAIN.cam1.res.data << 1) ^ {consts_SQ_SIZE {MAIN.cam1.res.data[7]}};
				localparam signed [31:0] consts_K = 2;
				wire [(consts_SQ_SIZE - consts_K) - 1:0] q;
				wire [1:0] r;
				assign q = residual_u >> consts_K;
				assign r = residual_u[1:0];
				localparam signed [31:0] MAX_CODE_BITS = 16;
				localparam signed [31:0] Q_THRESH = MAX_CODE_BITS - consts_SQ_SIZE;
				reg [15:0] rice_codeword;
				reg [4:0] rice_len;
				always @(*) begin
					if (_sv2v_0)
						;
					if (q < Q_THRESH) begin
						rice_codeword = 4 | r;
						rice_len = (q + 1) + consts_K;
					end
					else begin
						rice_codeword = $unsigned(residual_u);
						rice_len = MAX_CODE_BITS;
					end
				end
				reg [15:0] buf_reg;
				reg [4:0] buf_len;
				reg buf_valid;
				reg buf_frame_end;
				always @(posedge CLK or negedge nRST)
					if (!nRST) begin
						buf_reg <= 0;
						buf_len <= 0;
						buf_valid <= 0;
						buf_frame_end <= 0;
						MAIN.cam1.rice_codeword.d <= 0;
						MAIN.cam1.rice_codeword.length <= 0;
						MAIN.cam1.rice_codeword.valid <= 0;
						MAIN.cam1.rice_codeword.frame_end <= 0;
					end
					else begin
						buf_reg <= rice_codeword;
						buf_len <= rice_len;
						buf_valid <= MAIN.cam1.res.valid;
						buf_frame_end <= MAIN.cam1.res.frame_end;
						MAIN.cam1.rice_codeword.d <= buf_reg;
						MAIN.cam1.rice_codeword.length <= buf_len;
						MAIN.cam1.rice_codeword.valid <= buf_valid;
						MAIN.cam1.rice_codeword.frame_end <= buf_frame_end;
					end
				initial _sv2v_0 = 0;
			end
			assign rice16.nRST = nRST;
			assign rice16.CLK = SYSCLK;
			if (1) begin : bitpacker16
				wire nRST;
				wire CLK;
				wire [15:0] packed_data;
				wire packed_frame_end;
				wire packed_valid;
				reg [18:0] buffer;
				reg [15:0] cnt_oh;
				reg [15:0] input_shift;
				reg [2:0] nibbles_left;
				reg [1:0] tail_bits;
				reg input_frame_end;
				reg run_nibble;
				reg run_tail;
				reg run_flush;
				reg [15:0] emit_data;
				reg emit_valid;
				reg emit_frame_end;
				assign packed_data = emit_data;
				assign packed_valid = emit_valid;
				assign packed_frame_end = emit_frame_end;
				wire [18:0] nibble_buffer;
				wire [18:0] first_nibble_buffer;
				wire [18:0] tail1_buffer;
				wire [18:0] tail2_buffer;
				wire [18:0] tail3_buffer;
				assign nibble_buffer = (buffer << 4) | input_shift[3:0];
				assign first_nibble_buffer = (buffer << 4) | MAIN.cam1.rice_codeword.d[3:0];
				assign tail1_buffer = (buffer << 1) | input_shift[0];
				assign tail2_buffer = (buffer << 2) | input_shift[1:0];
				assign tail3_buffer = (buffer << 3) | input_shift[2:0];
				always @(posedge CLK or negedge nRST)
					if (!nRST) begin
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
						else if (MAIN.cam1.rice_codeword.valid) begin
							tail_bits <= MAIN.cam1.rice_codeword.length[1:0];
							input_frame_end <= MAIN.cam1.rice_codeword.frame_end;
							input_shift <= MAIN.cam1.rice_codeword.d;
							if (MAIN.cam1.rice_codeword.length >= 4) begin
								if (|cnt_oh[15:12]) begin
									emit_data <= first_nibble_buffer[15:0];
									emit_valid <= 1;
									buffer <= first_nibble_buffer[18:16];
								end
								else
									buffer <= first_nibble_buffer;
								cnt_oh <= {cnt_oh[11:0], cnt_oh[15:12]};
								input_shift <= MAIN.cam1.rice_codeword.d >> 4;
								if (MAIN.cam1.rice_codeword.length[4:2] == 1) begin
									if (MAIN.cam1.rice_codeword.length[1:0] != 0)
										run_tail <= 1;
									else if (MAIN.cam1.rice_codeword.frame_end) begin
										if (cnt_oh[12])
											emit_frame_end <= 1;
										else
											run_flush <= 1;
									end
								end
								else begin
									nibbles_left <= MAIN.cam1.rice_codeword.length[4:2] - 1;
									run_nibble <= 1;
								end
							end
							else
								run_tail <= 1;
						end
					end
			end
			assign bitpacker16.nRST = nRST;
			assign bitpacker16.CLK = SYSCLK;
			assign bitpack_out = bitpacker16.packed_data;
			assign bitpack_frame_end = bitpacker16.packed_frame_end;
			assign bitpack_valid = bitpacker16.packed_valid;
		end
	endgenerate
	assign cam1.nRST = resetn;
	assign cam1.SYSCLK = sys_clock;
	assign cam1.cam_stabilized = cam_stabilized;
	assign bitpack_outs[16+:16] = cam1.bitpack_out;
	assign bitpack_frame_ends[1] = cam1.bitpack_frame_end;
	assign bitpack_valids[1] = cam1.bitpack_valid;
	localparam _bbase_8062E_dmafifo = 2;
	generate
		if (1) begin : cam2
			wire nRST;
			wire SYSCLK;
			wire cam_stabilized;
			wire [15:0] bitpack_out;
			wire bitpack_frame_end;
			wire bitpack_valid;
			localparam _mbase_dmafifo = _bbase_8062E_dmafifo;
			if (1) begin : pixel
				localparam signed [31:0] consts_FRAME_SIZE = 224;
				reg [7:0] x;
				reg [7:0] y;
				reg [7:0] data;
				reg frame_end;
				reg req;
			end
			if (1) begin : dvp_cap
				wire nRST;
				wire frame_stabilized;
				(* async_reg = 1, keep = 1 *) reg frame_stabilized_ff1;
				(* async_reg = 1, keep = 1 *) reg frame_stabilized_ff2;
				reg frame_stabilized_ff3;
				localparam signed [31:0] consts_FRAME_SIZE = 224;
				reg [7:0] x;
				reg [7:0] y;
				always @(posedge MAIN.dvp2.PCLK or negedge nRST)
					if (!nRST) begin
						x <= 0;
						y <= 0;
						MAIN.cam2.pixel.req <= 0;
						MAIN.cam2.pixel.x <= 0;
						MAIN.cam2.pixel.y <= 0;
						MAIN.cam2.pixel.data <= 0;
						MAIN.cam2.pixel.frame_end <= 0;
						frame_stabilized_ff1 <= 0;
						frame_stabilized_ff2 <= 0;
						frame_stabilized_ff3 <= 0;
					end
					else begin
						frame_stabilized_ff1 <= frame_stabilized;
						frame_stabilized_ff2 <= frame_stabilized_ff1;
						if (MAIN.dvp2.VSYNC) begin
							x <= 0;
							y <= 0;
							frame_stabilized_ff3 <= frame_stabilized_ff2;
						end
						else if (MAIN.dvp2.HSYNC && frame_stabilized_ff3) begin
							if (x == 223) begin
								x <= 0;
								y <= y + 1;
							end
							else
								x <= x + 1;
							MAIN.cam2.pixel.data <= MAIN.dvp2.D;
							MAIN.cam2.pixel.x <= x;
							MAIN.cam2.pixel.y <= y;
							MAIN.cam2.pixel.frame_end <= (x == 223) && (y == 223);
							MAIN.cam2.pixel.req <= ~MAIN.cam2.pixel.req;
						end
					end
			end
			assign dvp_cap.nRST = nRST;
			assign dvp_cap.frame_stabilized = cam_stabilized;
			if (1) begin : linebuf
				reg wr_en;
				wire [15:0] dout;
				reg [15:0] din;
				reg [7:0] addr;
			end
			localparam _bbase_39246_port_b = 2;
			if (1) begin : M9K
				wire clk_a;
				wire clk_b;
				localparam _mbase_port_b = _bbase_39246_port_b;
				wire [8:0] addr_a;
				wire [8:0] addr_b;
				wire [17:0] data_out_a;
				assign addr_a = {1'b0, MAIN.cam2.linebuf.addr};
				assign addr_b = {1'b1, MAIN.dmafifos[_mbase_port_b].addr};
				alta_ram9k #(
					.DATA_WIDTH_A(18),
					.ADDR_WIDTH_A(9),
					.BYTE_WIDTH_A(2),
					.DATA_WIDTH_B(18),
					.ADDR_WIDTH_B(9),
					.BYTE_WIDTH_B(2),
					.INIT_VAL(0),
					.CLKMODE("independent"),
					.OPERATION_MODE("bidir_dual_port"),
					.PACKEDMODE("no"),
					.PORTA_CLKIN_EN("yes"),
					.PORTA_CLKOUT_EN("yes"),
					.PORTB_CLKIN_EN("yes"),
					.PORTB_CLKOUT_EN("yes"),
					.PORTA_RSTIN_EN("yes"),
					.PORTA_RSTOUT_EN("yes"),
					.PORTB_RSTIN_EN("yes"),
					.PORTB_RSTOUT_EN("yes"),
					.PORTA_WRITEMODE("normal"),
					.PORTB_WRITEMODE("normal"),
					.PORTA_OUTREG("no"),
					.PORTB_OUTREG("yes"),
					.INIT_PORT("a")
				) inst(
					.DataInA({2'b00, MAIN.cam2.linebuf.din}),
					.DataInB(MAIN.dmafifos[_mbase_port_b].din),
					.DataOutA(data_out_a),
					.DataOutB(MAIN.dmafifos[_mbase_port_b].dout),
					.AddressA(addr_a),
					.AddressB(addr_b),
					.ByteEnA(2'b11),
					.ByteEnB(2'b11),
					.Clk0(clk_a),
					.ClkEn0(1'b1),
					.AsyncReset0(1'b0),
					.Clk1(clk_b),
					.ClkEn1(1'b1),
					.AsyncReset1(1'b0),
					.AddressStallA(1'b0),
					.WeA(MAIN.cam2.linebuf.wr_en),
					.ReA(1'b1),
					.AddressStallB(1'b0),
					.WeB(MAIN.dmafifos[_mbase_port_b].wr_en),
					.ReB(MAIN.dmafifos[_mbase_port_b].rd_en)
				);
				assign MAIN.cam2.linebuf.dout = data_out_a[15:0];
			end
			assign M9K.clk_a = SYSCLK;
			assign M9K.clk_b = SYSCLK;
			if (1) begin : res
				localparam signed [31:0] consts_QUANT_STRENGTH = 2;
				localparam signed [31:0] consts_SQ_SIZE = 8;
				reg signed [7:0] data;
				reg valid;
				reg frame_end;
			end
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
				wire signed [7:0] residual_recon;
				reg signed [8:0] residual_now;
				reg signed [7:0] residual_q_now;
				reg signed [9:0] residual_recon_now;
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
						req_ff1 <= MAIN.cam2.pixel.req;
						req_ff2 <= req_ff1;
						if (pending_ack)
							pending <= 0;
						if (req_prev != req_ff2) begin
							req_prev <= req_ff2;
							pixel_x_reg <= MAIN.cam2.pixel.x;
							xeq0_reg <= MAIN.cam2.pixel.x == 0;
							yeq0_reg <= MAIN.cam2.pixel.y == 0;
							pixel_data_reg <= MAIN.cam2.pixel.data;
							frame_end_reg <= MAIN.cam2.pixel.frame_end;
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
						MAIN.cam2.linebuf.addr <= 0;
						MAIN.cam2.linebuf.wr_en <= 0;
						state <= 3'd0;
						MAIN.cam2.res.valid <= 0;
						MAIN.cam2.res.data <= 0;
						MAIN.cam2.res.frame_end <= 0;
						pending_ack <= 0;
					end
					else
						(* full_case, parallel_case *)
						case (state)
							3'd0: begin
								MAIN.cam2.res.valid <= 0;
								MAIN.cam2.linebuf.wr_en <= 0;
								if (pending) begin
									pending_ack <= 1;
									MAIN.cam2.linebuf.addr <= pixel_x_reg;
									xeq0 <= xeq0_reg;
									yeq0 <= yeq0_reg;
									pixel_data <= pixel_data_reg;
									MAIN.cam2.res.frame_end <= frame_end_reg;
									state <= 3'd1;
								end
							end
							3'd1: begin
								pending_ack <= 0;
								state <= 3'd2;
							end
							3'd2: begin
								B <= MAIN.cam2.linebuf.dout;
								if (yeq0) begin
									if (xeq0)
										X_hat <= 8'h80;
									else
										X_hat <= A;
									state <= 3'd5;
								end
								else if (xeq0) begin
									X_hat <= MAIN.cam2.linebuf.dout;
									state <= 3'd5;
								end
								else begin
									med_temp <= {1'b0, A} + {1'b0, MAIN.cam2.linebuf.dout};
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
								residual_now = $signed({1'b0, X}) - $signed({1'b0, X_hat});
								residual <= residual_now;
								residual_q_now = quantize(residual_now);
								residual_q <= residual_q_now;
								residual_recon_now = {residual_now[7:consts_QUANT_STRENGTH], 2'b10};
								recon_pixel <= residual_recon_now + X_hat;
								state <= 3'd6;
							end
							3'd6: begin
								A <= recon_pixel;
								C <= B;
								MAIN.cam2.res.valid <= 1;
								MAIN.cam2.res.data <= residual_q;
								MAIN.cam2.linebuf.din <= recon_pixel;
								MAIN.cam2.linebuf.wr_en <= 1;
								state <= 3'd0;
							end
						endcase
			end
			assign dpcm.nRST = nRST;
			assign dpcm.HSCLK = SYSCLK;
			if (1) begin : rice_codeword
				reg [15:0] d;
				reg [4:0] length;
				reg valid;
				reg frame_end;
			end
			if (1) begin : rice16
				reg _sv2v_0;
				wire nRST;
				wire CLK;
				localparam signed [31:0] consts_QUANT_STRENGTH = 2;
				localparam signed [31:0] consts_SQ_SIZE = 8;
				wire [7:0] residual_u;
				assign residual_u = (MAIN.cam2.res.data << 1) ^ {consts_SQ_SIZE {MAIN.cam2.res.data[7]}};
				localparam signed [31:0] consts_K = 2;
				wire [(consts_SQ_SIZE - consts_K) - 1:0] q;
				wire [1:0] r;
				assign q = residual_u >> consts_K;
				assign r = residual_u[1:0];
				localparam signed [31:0] MAX_CODE_BITS = 16;
				localparam signed [31:0] Q_THRESH = MAX_CODE_BITS - consts_SQ_SIZE;
				reg [15:0] rice_codeword;
				reg [4:0] rice_len;
				always @(*) begin
					if (_sv2v_0)
						;
					if (q < Q_THRESH) begin
						rice_codeword = 4 | r;
						rice_len = (q + 1) + consts_K;
					end
					else begin
						rice_codeword = $unsigned(residual_u);
						rice_len = MAX_CODE_BITS;
					end
				end
				reg [15:0] buf_reg;
				reg [4:0] buf_len;
				reg buf_valid;
				reg buf_frame_end;
				always @(posedge CLK or negedge nRST)
					if (!nRST) begin
						buf_reg <= 0;
						buf_len <= 0;
						buf_valid <= 0;
						buf_frame_end <= 0;
						MAIN.cam2.rice_codeword.d <= 0;
						MAIN.cam2.rice_codeword.length <= 0;
						MAIN.cam2.rice_codeword.valid <= 0;
						MAIN.cam2.rice_codeword.frame_end <= 0;
					end
					else begin
						buf_reg <= rice_codeword;
						buf_len <= rice_len;
						buf_valid <= MAIN.cam2.res.valid;
						buf_frame_end <= MAIN.cam2.res.frame_end;
						MAIN.cam2.rice_codeword.d <= buf_reg;
						MAIN.cam2.rice_codeword.length <= buf_len;
						MAIN.cam2.rice_codeword.valid <= buf_valid;
						MAIN.cam2.rice_codeword.frame_end <= buf_frame_end;
					end
				initial _sv2v_0 = 0;
			end
			assign rice16.nRST = nRST;
			assign rice16.CLK = SYSCLK;
			if (1) begin : bitpacker16
				wire nRST;
				wire CLK;
				wire [15:0] packed_data;
				wire packed_frame_end;
				wire packed_valid;
				reg [18:0] buffer;
				reg [15:0] cnt_oh;
				reg [15:0] input_shift;
				reg [2:0] nibbles_left;
				reg [1:0] tail_bits;
				reg input_frame_end;
				reg run_nibble;
				reg run_tail;
				reg run_flush;
				reg [15:0] emit_data;
				reg emit_valid;
				reg emit_frame_end;
				assign packed_data = emit_data;
				assign packed_valid = emit_valid;
				assign packed_frame_end = emit_frame_end;
				wire [18:0] nibble_buffer;
				wire [18:0] first_nibble_buffer;
				wire [18:0] tail1_buffer;
				wire [18:0] tail2_buffer;
				wire [18:0] tail3_buffer;
				assign nibble_buffer = (buffer << 4) | input_shift[3:0];
				assign first_nibble_buffer = (buffer << 4) | MAIN.cam2.rice_codeword.d[3:0];
				assign tail1_buffer = (buffer << 1) | input_shift[0];
				assign tail2_buffer = (buffer << 2) | input_shift[1:0];
				assign tail3_buffer = (buffer << 3) | input_shift[2:0];
				always @(posedge CLK or negedge nRST)
					if (!nRST) begin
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
						else if (MAIN.cam2.rice_codeword.valid) begin
							tail_bits <= MAIN.cam2.rice_codeword.length[1:0];
							input_frame_end <= MAIN.cam2.rice_codeword.frame_end;
							input_shift <= MAIN.cam2.rice_codeword.d;
							if (MAIN.cam2.rice_codeword.length >= 4) begin
								if (|cnt_oh[15:12]) begin
									emit_data <= first_nibble_buffer[15:0];
									emit_valid <= 1;
									buffer <= first_nibble_buffer[18:16];
								end
								else
									buffer <= first_nibble_buffer;
								cnt_oh <= {cnt_oh[11:0], cnt_oh[15:12]};
								input_shift <= MAIN.cam2.rice_codeword.d >> 4;
								if (MAIN.cam2.rice_codeword.length[4:2] == 1) begin
									if (MAIN.cam2.rice_codeword.length[1:0] != 0)
										run_tail <= 1;
									else if (MAIN.cam2.rice_codeword.frame_end) begin
										if (cnt_oh[12])
											emit_frame_end <= 1;
										else
											run_flush <= 1;
									end
								end
								else begin
									nibbles_left <= MAIN.cam2.rice_codeword.length[4:2] - 1;
									run_nibble <= 1;
								end
							end
							else
								run_tail <= 1;
						end
					end
			end
			assign bitpacker16.nRST = nRST;
			assign bitpacker16.CLK = SYSCLK;
			assign bitpack_out = bitpacker16.packed_data;
			assign bitpack_frame_end = bitpacker16.packed_frame_end;
			assign bitpack_valid = bitpacker16.packed_valid;
		end
	endgenerate
	assign cam2.nRST = resetn;
	assign cam2.SYSCLK = sys_clock;
	assign cam2.cam_stabilized = cam_stabilized;
	assign bitpack_outs[0+:16] = cam2.bitpack_out;
	assign bitpack_frame_ends[2] = cam2.bitpack_frame_end;
	assign bitpack_valids[2] = cam2.bitpack_valid;
	wire [0:2] cambuf_ints;
	assign cambuf_int0_in = cambuf_ints[0];
	assign cambuf_int1_in = cambuf_ints[1];
	assign cambuf_int2_in = cambuf_ints[2];
	wire [0:2] cam_frame_end_ints;
	assign cam_frame_end0_in = cam_frame_end_ints[0];
	assign cam_frame_end1_in = cam_frame_end_ints[1];
	assign cam_frame_end2_in = cam_frame_end_ints[2];
	localparam _bbase_236C4_mems = 0;
	function automatic [14:0] sv2v_cast_15;
		input reg [14:0] inp;
		sv2v_cast_15 = inp;
	endfunction
	function automatic [9:0] sv2v_cast_10;
		input reg [9:0] inp;
		sv2v_cast_10 = inp;
	endfunction
	generate
		if (1) begin : ahb_ctrl
			reg _sv2v_0;
			wire nRST;
			wire SYSCLK;
			wire [47:0] datas;
			wire [0:2] data_valids;
			wire [0:2] frame_ends;
			localparam _mbase_mems = 0;
			reg [0:2] interrupts_out;
			reg [0:2] frame_end_out;
			localparam [15:0] BUFFER_SIZE = 1400;
			localparam [15:0] BUFFER_COUNT = 15;
			reg [0:2] fetch_consumes;
			wire fetch_valids [0:2];
			wire [15:0] fetch_datas [0:2];
			wire fetch_frame_ends [0:2];
			wire [8:0] skid_counts [0:2];
			wire skid_overflow [0:2];
			genvar _gv_i_1;
			for (_gv_i_1 = 0; _gv_i_1 < 3; _gv_i_1 = _gv_i_1 + 1) begin : genblk1
				localparam i = _gv_i_1;
				localparam _bbase_33E75_mem = _gv_i_1 + _mbase_mems;
				localparam _param_33E75_MEM_LATENCY = 3;
				localparam _param_33E75_BUF_DEPTH = 2;
				if (1) begin : prefetcher
					reg _sv2v_0;
					localparam signed [31:0] MEM_LATENCY = _param_33E75_MEM_LATENCY;
					localparam signed [31:0] BUF_DEPTH = _param_33E75_BUF_DEPTH;
					wire nRST;
					wire CLK;
					wire [15:0] data;
					wire data_valid;
					wire data_frame_end;
					localparam _mbase_mem = _bbase_33E75_mem;
					wire consume;
					reg [15:0] fetch_data;
					reg fetch_valid;
					reg fetch_frame_end;
					reg overflow;
					(* keep *) reg [8:0] fifo_size;
					reg [7:0] wr_ptr;
					reg [7:0] rd_ptr;
					reg wr;
					reg rd;
					reg [2:0] rd_pipe;
					reg [1:0] inflight_cnt;
					reg [15:0] buf_data [0:1];
					reg [1:0] buf_cnt;
					reg [0:0] buf_wr_ptr;
					reg [0:0] buf_rd_ptr;
					reg buf_push;
					reg buf_pop;
					reg arrival;
					reg buf_frame_end0;
					reg buf_frame_end1;
					always @(*) begin
						if (_sv2v_0)
							;
						MAIN.dmafifos[_mbase_mem].wr_en = 0;
						MAIN.dmafifos[_mbase_mem].rd_en = 0;
						MAIN.dmafifos[_mbase_mem].addr = rd_ptr;
						MAIN.dmafifos[_mbase_mem].din = {1'b0, data_frame_end, data};
						wr = data_valid && (fifo_size != 9'd256);
						rd = (!wr && (fifo_size != 0)) && ((buf_cnt + inflight_cnt) < BUF_DEPTH);
						if (wr) begin
							MAIN.dmafifos[_mbase_mem].wr_en = 1;
							MAIN.dmafifos[_mbase_mem].addr = wr_ptr;
						end
						else if (rd) begin
							MAIN.dmafifos[_mbase_mem].wr_en = 0;
							MAIN.dmafifos[_mbase_mem].rd_en = 1;
							MAIN.dmafifos[_mbase_mem].addr = rd_ptr;
						end
						arrival = rd_pipe[2];
						buf_push = arrival;
						buf_pop = consume && fetch_valid;
						fetch_data = buf_data[buf_rd_ptr];
						fetch_valid = buf_cnt != 0;
						fetch_frame_end = fetch_valid && (buf_rd_ptr ? buf_frame_end1 : buf_frame_end0);
					end
					always @(posedge CLK or negedge nRST)
						if (!nRST) begin
							wr_ptr <= 0;
							rd_ptr <= 0;
							fifo_size <= 0;
							rd_pipe <= 1'sb0;
							inflight_cnt <= 0;
							buf_cnt <= 0;
							buf_wr_ptr <= 0;
							buf_rd_ptr <= 0;
							buf_frame_end0 <= 0;
							buf_frame_end1 <= 0;
							overflow <= 0;
						end
						else begin
							if (data_valid && !wr)
								overflow <= 1;
							if (wr) begin
								wr_ptr <= wr_ptr + 1;
								fifo_size <= fifo_size + 1;
							end
							if (rd) begin
								rd_ptr <= rd_ptr + 1;
								fifo_size <= fifo_size - 1;
							end
							rd_pipe <= {rd_pipe[1:0], rd};
							inflight_cnt <= (inflight_cnt + (rd ? 1 : 0)) - (arrival ? 1 : 0);
							if (buf_push) begin
								buf_data[buf_wr_ptr] <= MAIN.dmafifos[_mbase_mem].dout[15:0];
								if (buf_wr_ptr == 0)
									buf_frame_end0 <= MAIN.dmafifos[_mbase_mem].dout[16];
								else
									buf_frame_end1 <= MAIN.dmafifos[_mbase_mem].dout[16];
								buf_wr_ptr <= (buf_wr_ptr == 1 ? 0 : buf_wr_ptr + 1);
							end
							if (buf_pop)
								buf_rd_ptr <= (buf_rd_ptr == 1 ? 0 : buf_rd_ptr + 1);
							buf_cnt <= (buf_cnt + (buf_push ? 1 : 0)) - (buf_pop ? 1 : 0);
						end
					initial _sv2v_0 = 0;
				end
				assign prefetcher.nRST = nRST;
				assign prefetcher.CLK = SYSCLK;
				assign prefetcher.data = datas[(2 - i) * 16+:16];
				assign prefetcher.data_valid = data_valids[i];
				assign prefetcher.data_frame_end = frame_ends[i];
				assign prefetcher.consume = fetch_consumes[i];
				assign fetch_datas[i] = prefetcher.fetch_data;
				assign fetch_valids[i] = prefetcher.fetch_valid;
				assign fetch_frame_ends[i] = prefetcher.fetch_frame_end;
				assign skid_overflow[i] = prefetcher.overflow;
				assign skid_counts[i] = prefetcher.fifo_size;
			end
			wire hsel;
			wire [1:0] htrans;
			wire [14:0] haddr_offset16;
			reg [44:0] offset16;
			reg [29:0] ctr16;
			localparam [15:0] CHANNEL_STRIDE_HW = (BUFFER_SIZE * BUFFER_COUNT) / 2;
			localparam [15:0] BUFFER_SIZE_HW = BUFFER_SIZE / 2;
			localparam [44:0] CH_BASE = {15'd0, sv2v_cast_15(CHANNEL_STRIDE_HW * 1), sv2v_cast_15(CHANNEL_STRIDE_HW * 2)};
			reg [15:0] addr_data16;
			reg [15:0] data_data16;
			reg addr_frame_end;
			reg data_frame_end;
			reg [1:0] addr_channel;
			reg [1:0] data_channel;
			reg [14:0] addr_offset16;
			reg addr_valid;
			reg data_valid;
			reg [1:0] rr_ptr;
			reg [1:0] grant_ch;
			reg grant_valid;
			always @(*) begin
				if (_sv2v_0)
					;
				MAIN.ahb.hready = MAIN.ahb.hreadyout;
				MAIN.ahb.hsel = addr_valid || data_valid;
				MAIN.ahb.htrans = (addr_valid ? 2'b10 : 2'b00);
				MAIN.ahb.haddr = 32'h20010000 | {16'b0000000000000000, addr_offset16, 1'b0};
				MAIN.ahb.hwdata = {data_data16, data_data16};
				MAIN.ahb.hsize = 1;
				MAIN.ahb.hburst = 0;
				MAIN.ahb.hwrite = 1;
				fetch_consumes = {3 {1'd0}};
				grant_ch = rr_ptr;
				grant_valid = 0;
				case (rr_ptr)
					2'd0:
						if (fetch_valids[0]) begin
							grant_ch = 0;
							grant_valid = 1;
						end
						else if (fetch_valids[1]) begin
							grant_ch = 1;
							grant_valid = 1;
						end
						else if (fetch_valids[2]) begin
							grant_ch = 2;
							grant_valid = 1;
						end
					2'd1:
						if (fetch_valids[1]) begin
							grant_ch = 1;
							grant_valid = 1;
						end
						else if (fetch_valids[2]) begin
							grant_ch = 2;
							grant_valid = 1;
						end
						else if (fetch_valids[0]) begin
							grant_ch = 0;
							grant_valid = 1;
						end
					default:
						if (fetch_valids[2]) begin
							grant_ch = 2;
							grant_valid = 1;
						end
						else if (fetch_valids[0]) begin
							grant_ch = 0;
							grant_valid = 1;
						end
						else if (fetch_valids[1]) begin
							grant_ch = 1;
							grant_valid = 1;
						end
				endcase
				if ((!addr_valid && (!data_valid || MAIN.ahb.hreadyout)) || (addr_valid && MAIN.ahb.hreadyout)) begin
					if (grant_valid)
						fetch_consumes[grant_ch] = 1;
				end
			end
			task automatic incr_offset_opt_n0;
				if (offset16[30+:15] == ((CH_BASE[30+:15] + CHANNEL_STRIDE_HW) - 1))
					offset16[30+:15] <= CH_BASE[30+:15];
				else
					offset16[30+:15] <= offset16[30+:15] + 1;
			endtask
			task automatic incr_offset_opt_n1;
				if (offset16[15+:15] == ((CH_BASE[15+:15] + CHANNEL_STRIDE_HW) - 1))
					offset16[15+:15] <= CH_BASE[15+:15];
				else
					offset16[15+:15] <= offset16[15+:15] + 1;
			endtask
			task automatic incr_offset_opt_n2;
				if (offset16[0+:15] == ((CH_BASE[0+:15] + CHANNEL_STRIDE_HW) - 1))
					offset16[0+:15] <= CH_BASE[0+:15];
				else
					offset16[0+:15] <= offset16[0+:15] + 1;
			endtask
			always @(posedge SYSCLK or negedge nRST)
				if (!nRST) begin
					addr_data16 <= 0;
					data_data16 <= 0;
					addr_frame_end <= 0;
					data_frame_end <= 0;
					addr_channel <= 0;
					data_channel <= 0;
					addr_offset16 <= 0;
					addr_valid <= 0;
					data_valid <= 0;
					offset16 <= CH_BASE;
					rr_ptr <= 0;
					frame_end_out <= {3 {1'd0}};
				end
				else begin
					if (data_valid && MAIN.ahb.hreadyout) begin
						if (data_frame_end)
							frame_end_out[data_channel] <= ~frame_end_out[data_channel];
					end
					if (MAIN.ahb.hreadyout && addr_valid) begin
						data_valid <= 1;
						data_data16 <= addr_data16;
						data_frame_end <= addr_frame_end;
						data_channel <= addr_channel;
					end
					else if (data_valid && MAIN.ahb.hreadyout)
						data_valid <= 0;
					if ((!addr_valid && (!data_valid || MAIN.ahb.hreadyout)) || (addr_valid && MAIN.ahb.hreadyout)) begin
						if (grant_valid) begin
							addr_valid <= 1;
							addr_data16 <= fetch_datas[grant_ch];
							addr_frame_end <= fetch_frame_ends[grant_ch];
							addr_channel <= grant_ch;
							addr_offset16 <= offset16[(2 - grant_ch) * 15+:15];
							if (grant_ch == 0)
								incr_offset_opt_n0;
							else if (grant_ch == 1)
								incr_offset_opt_n1;
							else
								incr_offset_opt_n2;
							rr_ptr <= (grant_ch == 2 ? 0 : grant_ch + 1);
						end
						else
							addr_valid <= 0;
					end
				end
			always @(posedge SYSCLK or negedge nRST)
				if (!nRST) begin
					ctr16 <= {3 {sv2v_cast_10(BUFFER_SIZE_HW - 1)}};
					interrupts_out <= {3 {1'd0}};
				end
				else begin
					if ((data_valid && MAIN.ahb.hreadyout) && (data_channel == 0)) begin
						if (ctr16[20+:10] == 0) begin
							ctr16[20+:10] <= BUFFER_SIZE_HW - 1;
							interrupts_out[0] <= ~interrupts_out[0];
						end
						else
							ctr16[20+:10] <= ctr16[20+:10] - 1;
					end
					if ((data_valid && MAIN.ahb.hreadyout) && (data_channel == 1)) begin
						if (ctr16[10+:10] == 0) begin
							ctr16[10+:10] <= BUFFER_SIZE_HW - 1;
							interrupts_out[1] <= ~interrupts_out[1];
						end
						else
							ctr16[10+:10] <= ctr16[10+:10] - 1;
					end
					if ((data_valid && MAIN.ahb.hreadyout) && (data_channel == 2)) begin
						if (ctr16[0+:10] == 0) begin
							ctr16[0+:10] <= BUFFER_SIZE_HW - 1;
							interrupts_out[2] <= ~interrupts_out[2];
						end
						else
							ctr16[0+:10] <= ctr16[0+:10] - 1;
					end
				end
			initial _sv2v_0 = 0;
		end
	endgenerate
	assign ahb_ctrl.nRST = resetn;
	assign ahb_ctrl.SYSCLK = sys_clock;
	assign ahb_ctrl.datas = bitpack_outs;
	assign ahb_ctrl.data_valids = bitpack_valids;
	assign ahb_ctrl.frame_ends = bitpack_frame_ends;
	assign cambuf_ints = ahb_ctrl.interrupts_out;
	assign cam_frame_end_ints = ahb_ctrl.frame_end_out;
endmodule
module SKID_WORD_FIFO2 (
	nRST,
	CLK,
	data,
	data_valid,
	frame_end,
	consume,
	fetch_data,
	fetch_valid,
	fetch_frame_end,
	count,
	overflow
);
	reg _sv2v_0;
	input wire nRST;
	input wire CLK;
	input wire [15:0] data;
	input wire data_valid;
	input wire frame_end;
	input wire consume;
	output reg [15:0] fetch_data;
	output reg fetch_valid;
	output reg fetch_frame_end;
	output reg [1:0] count;
	output reg overflow;
	reg [16:0] word0;
	reg [16:0] word1;
	reg push;
	reg pop;
	reg accept_push;
	always @(*) begin
		if (_sv2v_0)
			;
		push = data_valid;
		fetch_valid = count != 0;
		fetch_data = word0[15:0];
		fetch_frame_end = fetch_valid && word0[16];
		pop = consume && fetch_valid;
		accept_push = push && ((count < 2) || pop);
	end
	always @(posedge CLK or negedge nRST)
		if (!nRST) begin
			count <= 0;
			overflow <= 0;
			word0 <= 0;
			word1 <= 0;
		end
		else begin
			if (push && !accept_push)
				overflow <= 1;
			if (pop) begin
				if (count == 1) begin
					word0 <= (accept_push ? {frame_end, data} : 0);
					word1 <= 0;
				end
				else begin
					word0 <= word1;
					word1 <= (accept_push ? {frame_end, data} : 0);
				end
			end
			else if (accept_push) begin
				if (count == 0)
					word0 <= {frame_end, data};
				else
					word1 <= {frame_end, data};
			end
			if (accept_push && !pop)
				count <= count + 1;
			else if (pop && !accept_push)
				count <= count - 1;
		end
	initial _sv2v_0 = 0;
endmodule
