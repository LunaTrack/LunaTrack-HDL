module TB_BITPACKER;
	reg clk = 0;
	reg nrst = 0;
	generate
		if (1) begin : in_word
			reg [31:0] d;
			reg [5:0] length;
			reg valid;
			reg frame_end;
		end
	endgenerate
	wire [15:0] packed_data;
	wire packed_valid;
	wire packed_frame_end;
	reg [15:0] expected_data [0:4095];
	integer expected_frame_end [0:4095];
	integer expected_wr = 0;
	integer expected_rd = 0;
	reg [63:0] ref_buffer;
	integer ref_count;
	generate
		if (1) begin : dut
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
			assign first_nibble_buffer = (buffer << 4) | TB_BITPACKER.in_word.d[3:0];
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
					else if (TB_BITPACKER.in_word.valid) begin
						tail_bits <= TB_BITPACKER.in_word.length[1:0];
						input_frame_end <= TB_BITPACKER.in_word.frame_end;
						input_shift <= TB_BITPACKER.in_word.d;
						if (TB_BITPACKER.in_word.length >= 4) begin
							if (|cnt_oh[15:12]) begin
								emit_data <= first_nibble_buffer[15:0];
								emit_valid <= 1;
								buffer <= first_nibble_buffer[18:16];
							end
							else
								buffer <= first_nibble_buffer;
							cnt_oh <= {cnt_oh[11:0], cnt_oh[15:12]};
							input_shift <= TB_BITPACKER.in_word.d >> 4;
							if (TB_BITPACKER.in_word.length[5:2] == 1) begin
								if (TB_BITPACKER.in_word.length[1:0] != 0)
									run_tail <= 1;
								else if (TB_BITPACKER.in_word.frame_end) begin
									if (cnt_oh[12])
										emit_frame_end <= 1;
									else
										run_flush <= 1;
								end
							end
							else begin
								nibbles_left <= TB_BITPACKER.in_word.length[5:2] - 1;
								run_nibble <= 1;
							end
						end
						else
							run_tail <= 1;
					end
				end
		end
	endgenerate
	assign dut.nRST = nrst;
	assign dut.CLK = clk;
	assign packed_data = dut.packed_data;
	assign packed_frame_end = dut.packed_frame_end;
	assign packed_valid = dut.packed_valid;
	always #(5) clk = ~clk;
	task automatic expect_word;
		input reg [15:0] data;
		input integer is_frame_end;
		begin
			expected_data[expected_wr] = data;
			expected_frame_end[expected_wr] = is_frame_end;
			expected_wr = expected_wr + 1;
		end
	endtask
	task automatic reference_accept;
		input reg [31:0] data;
		input integer length;
		input integer is_frame_end;
		integer bit_index;
		integer chunk_bits;
		reg [63:0] chunk_mask;
		begin
			bit_index = 0;
			while (bit_index < length) begin
				chunk_bits = ((length - bit_index) >= 4 ? 4 : length - bit_index);
				chunk_mask = (64'd1 << chunk_bits) - 1;
				ref_buffer = (ref_buffer << chunk_bits) | ((data >> bit_index) & chunk_mask);
				ref_count = ref_count + chunk_bits;
				if (ref_count >= 16) begin
					expect_word(ref_buffer[15:0], (is_frame_end && ((bit_index + chunk_bits) == length)) && (ref_count == 16));
					ref_buffer = ref_buffer >> 16;
					ref_count = ref_count - 16;
				end
				bit_index = bit_index + chunk_bits;
			end
			if (is_frame_end && (ref_count != 0)) begin
				expect_word(ref_buffer[15:0], 1);
				ref_buffer = 0;
				ref_count = 0;
			end
		end
	endtask
	task automatic send_word;
		input reg [31:0] data;
		input integer length;
		input integer is_frame_end;
		begin
			@(negedge clk)
				;
			in_word.d = data;
			in_word.length = length;
			in_word.frame_end = is_frame_end;
			in_word.valid = 1;
			reference_accept(data, length, is_frame_end);
			@(negedge clk)
				;
			in_word.valid = 0;
			in_word.frame_end = 0;
			repeat (7) @(negedge clk)
				;
		end
	endtask
	always @(negedge clk)
		if (nrst && packed_valid) begin
			if (expected_rd == expected_wr) begin
				$display("Error [%0t] logic/src/sim/tb_bitpacker.sv:105:17 - TB_BITPACKER.<unnamed_block>.<unnamed_block>.<unnamed_block>\n msg: ", $time, "unexpected packed word %h", packed_data);
				$finish;
			end
			if (packed_data !== expected_data[expected_rd]) begin
				$display("Error [%0t] logic/src/sim/tb_bitpacker.sv:109:17 - TB_BITPACKER.<unnamed_block>.<unnamed_block>.<unnamed_block>\n msg: ", $time, "word %0d mismatch: got %h, expected %h", expected_rd, packed_data, expected_data[expected_rd]);
				$finish;
			end
			if (packed_frame_end !== expected_frame_end[expected_rd]) begin
				$display("Error [%0t] logic/src/sim/tb_bitpacker.sv:118:17 - TB_BITPACKER.<unnamed_block>.<unnamed_block>.<unnamed_block>\n msg: ", $time, "word %0d frame-end mismatch: got %b, expected %b", expected_rd, packed_frame_end, expected_frame_end[expected_rd]);
				$finish;
			end
			expected_rd = expected_rd + 1;
		end
	integer length;
	integer pass;
	initial begin
		in_word.d = 0;
		in_word.length = 0;
		in_word.valid = 0;
		in_word.frame_end = 0;
		ref_buffer = 0;
		ref_count = 0;
		repeat (3) @(negedge clk)
			;
		nrst = 1;
		for (pass = 0; pass < 3; pass = pass + 1)
			for (length = 1; length <= 32; length = length + 1)
				send_word((32'h9e3779b9 * (length + (pass * 37))) ^ (32'hd1b54a32 >> pass), length, length == 32);
		repeat (12) @(negedge clk)
			;
		if (expected_rd != expected_wr) begin
			$display("Error [%0t] logic/src/sim/tb_bitpacker.sv:158:13 - TB_BITPACKER.<unnamed_block>.<unnamed_block>\n msg: ", $time, "only consumed %0d of %0d expected packed words", expected_rd, expected_wr);
			$finish;
		end
		$display("TB_BITPACKER PASS: %0d packed words checked", expected_rd);
		$finish;
	end
endmodule
