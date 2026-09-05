module TB_AHB_THROUGHPUT;
	localparam integer NWORDS = 10000;
	integer period_cfg;
	reg clk = 0;
	reg nrst = 0;
	always #(5) clk = ~clk;
	reg [47:0] datas;
	reg [0:2] valids;
	reg [0:2] frame_ends;
	genvar _arr_36436;
	generate
		for (_arr_36436 = 0; _arr_36436 <= 2; _arr_36436 = _arr_36436 + 1) begin : mems
			reg wr_en;
			reg [17:0] dout;
			reg [17:0] din;
			reg [7:0] addr;
		end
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
	wire [0:2] interrupts;
	wire [0:2] frame_toggles;
	localparam _bbase_B4E88_mems = 0;
	function automatic [14:0] sv2v_cast_15;
		input reg [14:0] inp;
		sv2v_cast_15 = inp;
	endfunction
	function automatic [9:0] sv2v_cast_10;
		input reg [9:0] inp;
		sv2v_cast_10 = inp;
	endfunction
	generate
		if (1) begin : dut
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
			genvar _gv_i_1;
			for (_gv_i_1 = 0; _gv_i_1 < 3; _gv_i_1 = _gv_i_1 + 1) begin : genblk1
				localparam i = _gv_i_1;
				localparam _bbase_E0A29_mem = _gv_i_1 + _mbase_mems;
				if (1) begin : prefetcher
					reg _sv2v_0;
					localparam signed [31:0] MEM_LATENCY = 2;
					localparam signed [31:0] BUF_DEPTH = 2;
					wire nRST;
					wire CLK;
					wire [15:0] data;
					wire data_valid;
					wire data_frame_end;
					localparam _mbase_mem = _bbase_E0A29_mem;
					wire consume;
					reg [15:0] fetch_data;
					reg fetch_valid;
					reg fetch_frame_end;
					(* keep *) reg [7:0] fifo_size;
					reg [7:0] wr_ptr;
					reg [7:0] rd_ptr;
					reg wr;
					reg rd;
					reg [1:0] rd_pipe;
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
						TB_AHB_THROUGHPUT.mems[_mbase_mem].wr_en = 0;
						TB_AHB_THROUGHPUT.mems[_mbase_mem].addr = rd_ptr;
						TB_AHB_THROUGHPUT.mems[_mbase_mem].din = {1'b0, data_frame_end, data};
						wr = data_valid;
						rd = (!wr && (fifo_size != 0)) && ((buf_cnt + inflight_cnt) < BUF_DEPTH);
						if (wr) begin
							TB_AHB_THROUGHPUT.mems[_mbase_mem].wr_en = 1;
							TB_AHB_THROUGHPUT.mems[_mbase_mem].addr = wr_ptr;
						end
						else if (rd) begin
							TB_AHB_THROUGHPUT.mems[_mbase_mem].wr_en = 0;
							TB_AHB_THROUGHPUT.mems[_mbase_mem].addr = rd_ptr;
						end
						arrival = rd_pipe[1];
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
						end
						else begin
							if (wr) begin
								wr_ptr <= wr_ptr + 1;
								fifo_size <= fifo_size + 1;
							end
							if (rd) begin
								rd_ptr <= rd_ptr + 1;
								fifo_size <= fifo_size - 1;
							end
							rd_pipe <= {rd_pipe[0:0], rd};
							inflight_cnt <= (inflight_cnt + (rd ? 1 : 0)) - (arrival ? 1 : 0);
							if (buf_push) begin
								buf_data[buf_wr_ptr] <= TB_AHB_THROUGHPUT.mems[_mbase_mem].dout[15:0];
								if (buf_wr_ptr == 0)
									buf_frame_end0 <= TB_AHB_THROUGHPUT.mems[_mbase_mem].dout[16];
								else
									buf_frame_end1 <= TB_AHB_THROUGHPUT.mems[_mbase_mem].dout[16];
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
			end
			reg hsel;
			reg [1:0] htrans;
			reg [14:0] haddr_offset16;
			reg [44:0] offset16;
			reg [29:0] ctr16;
			reg [0:2] sent_ch;
			localparam [15:0] CHANNEL_STRIDE_HW = (BUFFER_SIZE * BUFFER_COUNT) / 2;
			localparam [15:0] BUFFER_SIZE_HW = BUFFER_SIZE / 2;
			localparam [44:0] CH_BASE = {15'd0, sv2v_cast_15(CHANNEL_STRIDE_HW * 1), sv2v_cast_15(CHANNEL_STRIDE_HW * 2)};
			reg [15:0] hwdata16;
			reg data_frame_end;
			reg [1:0] tx_channel;
			reg [1:0] rr_ptr;
			reg [1:0] grant_ch;
			reg grant_valid;
			reg [1:0] bus_state;
			always @(*) begin
				if (_sv2v_0)
					;
				TB_AHB_THROUGHPUT.ahb.hready = TB_AHB_THROUGHPUT.ahb.hreadyout;
				TB_AHB_THROUGHPUT.ahb.hsel = hsel;
				TB_AHB_THROUGHPUT.ahb.htrans = htrans;
				TB_AHB_THROUGHPUT.ahb.haddr = 32'h20010000 | {16'b0000000000000000, haddr_offset16, 1'b0};
				TB_AHB_THROUGHPUT.ahb.hwdata = {hwdata16, hwdata16};
				TB_AHB_THROUGHPUT.ahb.hsize = 1;
				TB_AHB_THROUGHPUT.ahb.hburst = 0;
				TB_AHB_THROUGHPUT.ahb.hwrite = 1;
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
				if (bus_state == 2'd0) begin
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
					hwdata16 <= 0;
					hsel <= 0;
					htrans <= 2'b00;
					haddr_offset16 <= 0;
					offset16 <= CH_BASE;
					sent_ch <= {3 {1'd0}};
					data_frame_end <= 0;
					tx_channel <= 0;
					rr_ptr <= 0;
					bus_state <= 2'd0;
					frame_end_out <= {3 {1'd0}};
				end
				else begin
					sent_ch <= {3 {1'd0}};
					case (bus_state)
						2'd0: begin
							hsel <= 0;
							htrans <= 2'b00;
							if (grant_valid) begin
								hwdata16 <= fetch_datas[grant_ch];
								data_frame_end <= fetch_frame_ends[grant_ch];
								tx_channel <= grant_ch;
								haddr_offset16 <= offset16[(2 - grant_ch) * 15+:15];
								if (grant_ch == 0)
									incr_offset_opt_n0;
								else if (grant_ch == 1)
									incr_offset_opt_n1;
								else
									incr_offset_opt_n2;
								rr_ptr <= (grant_ch == 2 ? 0 : grant_ch + 1);
								hsel <= 1;
								htrans <= 2'b10;
								bus_state <= 2'd1;
							end
						end
						2'd1:
							if (TB_AHB_THROUGHPUT.ahb.hreadyout) begin
								htrans <= 2'b00;
								bus_state <= 2'd2;
							end
						2'd2:
							if (TB_AHB_THROUGHPUT.ahb.hreadyout) begin
								hsel <= 0;
								sent_ch[tx_channel] <= 1;
								if (data_frame_end)
									frame_end_out[tx_channel] <= ~frame_end_out[tx_channel];
								bus_state <= 2'd0;
							end
						default: bus_state <= 2'd0;
					endcase
				end
			always @(posedge SYSCLK or negedge nRST)
				if (!nRST) begin
					ctr16 <= {3 {sv2v_cast_10(BUFFER_SIZE_HW - 1)}};
					interrupts_out <= {3 {1'd0}};
				end
				else begin
					if (sent_ch[0]) begin
						if (ctr16[20+:10] == 0) begin
							ctr16[20+:10] <= BUFFER_SIZE_HW - 1;
							interrupts_out[0] <= ~interrupts_out[0];
						end
						else
							ctr16[20+:10] <= ctr16[20+:10] - 1;
					end
					if (sent_ch[1]) begin
						if (ctr16[10+:10] == 0) begin
							ctr16[10+:10] <= BUFFER_SIZE_HW - 1;
							interrupts_out[1] <= ~interrupts_out[1];
						end
						else
							ctr16[10+:10] <= ctr16[10+:10] - 1;
					end
					if (sent_ch[2]) begin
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
	assign dut.nRST = nrst;
	assign dut.SYSCLK = clk;
	assign dut.datas = datas;
	assign dut.data_valids = valids;
	assign dut.frame_ends = frame_ends;
	assign interrupts = dut.interrupts_out;
	assign frame_toggles = dut.frame_end_out;
	reg [17:0] ram [0:2][0:255];
	reg [7:0] r0a;
	reg [7:0] r0b;
	reg [7:0] r0c;
	reg [7:0] r1a;
	reg [7:0] r1b;
	reg [7:0] r1c;
	reg [7:0] r2a;
	reg [7:0] r2b;
	reg [7:0] r2c;
	always @(posedge clk) begin
		if (mems[0].wr_en)
			ram[0][mems[0].addr] <= mems[0].din;
		else begin
			r0c <= r0b;
			r0b <= r0a;
			r0a <= mems[0].addr;
			mems[0].dout <= ram[0][r0c];
		end
		if (mems[1].wr_en)
			ram[1][mems[1].addr] <= mems[1].din;
		else begin
			r1c <= r1b;
			r1b <= r1a;
			r1a <= mems[1].addr;
			mems[1].dout <= ram[1][r1c];
		end
		if (mems[2].wr_en)
			ram[2][mems[2].addr] <= mems[2].din;
		else begin
			r2c <= r2b;
			r2b <= r2a;
			r2a <= mems[2].addr;
			mems[2].dout <= ram[2][r2c];
		end
	end
	integer seed = 32'h19c0ffee;
	reg readyout_reg = 1'b1;
	always @(posedge clk) readyout_reg <= ($urandom(seed) % 5) != 0;
	assign ahb.hreadyout = readyout_reg;
	assign ahb.hresp = 0;
	assign ahb.hrdata = 0;
	reg signed [95:0] issued;
	reg signed [95:0] accepted;
	integer cycle_count;
	integer guard;
	reg signed [95:0] max_fifo;
	reg signed [95:0] max_buf;
	reg [15:0] expected [0:2][0:NWORDS - 1];
	always @(posedge clk) begin
		#(1)
			;
		if (((nrst && ahb.hreadyout) && ahb.hsel) && ahb.htrans[1]) begin : sv2v_autoblock_1
			integer ch;
			ch = ahb.hwdata[15:12] - 1;
			if ((ch < 0) || (ch > 2)) begin
				$display("Fatal [%0t] sim\tb_ahb_throughput.sv:58:17 - TB_AHB_THROUGHPUT.<unnamed_block>.<unnamed_block>.<unnamed_block>\n msg: ", $time, "invalid channel tag in AHB data %h", ahb.hwdata[15:0]);
				$finish(1);
			end
			if (ahb.hwdata[15:0] !== expected[ch][accepted[(2 - ch) * 32+:32]]) begin
				$display("Fatal [%0t] sim\tb_ahb_throughput.sv:60:17 - TB_AHB_THROUGHPUT.<unnamed_block>.<unnamed_block>.<unnamed_block>\n msg: ", $time, "throughput data mismatch ch%0d index%0d got %h exp %h", ch, accepted[(2 - ch) * 32+:32], ahb.hwdata[15:0], expected[ch][accepted[(2 - ch) * 32+:32]]);
				$finish(1);
			end
			accepted[(2 - ch) * 32+:32] = accepted[(2 - ch) * 32+:32] + 1;
		end
		if (nrst) begin
			if (dut.genblk1[0].prefetcher.fifo_size > max_fifo[64+:32])
				max_fifo[64+:32] = dut.genblk1[0].prefetcher.fifo_size;
			if (dut.genblk1[1].prefetcher.fifo_size > max_fifo[32+:32])
				max_fifo[32+:32] = dut.genblk1[1].prefetcher.fifo_size;
			if (dut.genblk1[2].prefetcher.fifo_size > max_fifo[0+:32])
				max_fifo[0+:32] = dut.genblk1[2].prefetcher.fifo_size;
			if (dut.genblk1[0].prefetcher.buf_cnt > max_buf[64+:32])
				max_buf[64+:32] = dut.genblk1[0].prefetcher.buf_cnt;
			if (dut.genblk1[1].prefetcher.buf_cnt > max_buf[32+:32])
				max_buf[32+:32] = dut.genblk1[1].prefetcher.buf_cnt;
			if (dut.genblk1[2].prefetcher.buf_cnt > max_buf[0+:32])
				max_buf[0+:32] = dut.genblk1[2].prefetcher.buf_cnt;
		end
	end
	initial begin
		if (!$value$plusargs("PERIOD=%d", period_cfg))
			period_cfg = 16;
		datas = {3 {16'd0}};
		valids = {3 {1'd0}};
		frame_ends = {3 {1'd0}};
		issued = {3 {32'sd0}};
		accepted = {3 {32'sd0}};
		max_fifo = {3 {32'sd0}};
		max_buf = {3 {32'sd0}};
		repeat (5) @(posedge clk)
			;
		nrst = 1;
		for (cycle_count = 0; cycle_count < ((NWORDS * period_cfg) + period_cfg); cycle_count = cycle_count + 1)
			begin
				@(negedge clk)
					;
				valids = {3 {1'd0}};
				frame_ends = {3 {1'd0}};
				begin : sv2v_autoblock_2
					integer ch;
					for (ch = 0; ch < 3; ch = ch + 1)
						if (((cycle_count >= ch) && (((cycle_count - ch) % period_cfg) == 0)) && (issued[(2 - ch) * 32+:32] < NWORDS)) begin
							datas[(2 - ch) * 16+:16] = (16'h1000 * (ch + 1)) | (issued[(2 - ch) * 32+:32] & 16'h0fff);
							expected[ch][issued[(2 - ch) * 32+:32]] = datas[(2 - ch) * 16+:16];
							valids[ch] = 1;
							frame_ends[ch] = (issued[(2 - ch) * 32+:32] % 1000) == 999;
							issued[(2 - ch) * 32+:32] = issued[(2 - ch) * 32+:32] + 1;
						end
				end
			end
		@(negedge clk)
			;
		valids = {3 {1'd0}};
		frame_ends = {3 {1'd0}};
		guard = 0;
		while (((accepted[64+:32] != NWORDS) || (accepted[32+:32] != NWORDS)) || (accepted[0+:32] != NWORDS)) begin
			@(posedge clk)
				;
			guard = guard + 1;
			if (guard > 200000) begin
				$display("Fatal [%0t] sim\tb_ahb_throughput.sv:108:17 - TB_AHB_THROUGHPUT.<unnamed_block>.<unnamed_block>.<unnamed_block>\n msg: ", $time, "throughput drain timeout: accepted %0d/%0d/%0d", accepted[64+:32], accepted[32+:32], accepted[0+:32]);
				$finish(1);
			end
		end
		repeat (20) @(posedge clk)
			;
		if (((issued[64+:32] != NWORDS) || (issued[32+:32] != NWORDS)) || (issued[0+:32] != NWORDS)) begin
			$display("Fatal [%0t] sim\tb_ahb_throughput.sv:113:13 - TB_AHB_THROUGHPUT.<unnamed_block>.<unnamed_block>\n msg: ", $time, "source did not issue all words: %0d/%0d/%0d", issued[64+:32], issued[32+:32], issued[0+:32]);
			$finish(1);
		end
		$display("TB_AHB_THROUGHPUT PASS: %0d/%0d/%0d words; max fifo=%0d/%0d/%0d; max prefetch=%0d/%0d/%0d", accepted[64+:32], accepted[32+:32], accepted[0+:32], max_fifo[64+:32], max_fifo[32+:32], max_fifo[0+:32], max_buf[64+:32], max_buf[32+:32], max_buf[0+:32]);
		$finish;
	end
endmodule
