module LFSR_TEST_PRODUCER #(
    parameter integer STREAM_COUNT = 3,
    parameter integer CHUNK_WORDS = 700,
    parameter integer CHUNK_COUNT = 16
)(
    input  logic SYSCLK,
    input  logic nRST,
    input  logic cam_stabilized,
    output packed16_t word_out
);
    logic stabilized_ff1;
    logic stabilized_ff2;
    logic running;
    logic [1:0] cadence;
    logic [1:0] stream_turn;
    logic [9:0] chunk_word;
    logic [3:0] chunk_index;
    logic [15:0] lfsr [0:STREAM_COUNT-1];

    function automatic logic [15:0] lfsr_next(input logic [15:0] value);
        logic feedback;
        begin
            feedback = value[15] ^ value[13] ^ value[12] ^ value[10];
            lfsr_next = {value[14:0], feedback};
        end
    endfunction

    logic [15:0] selected_lfsr;
    always_comb begin
        case (stream_turn)
            2'd0: selected_lfsr = lfsr[0];
            2'd1: selected_lfsr = lfsr[1];
            default: selected_lfsr = lfsr[2];
        endcase
    end

    function automatic logic [15:0] make_word(
        input integer stream,
        input integer chunk,
        input integer offset,
        input logic [15:0] lfsr_value
    );
        begin
            case (offset)
                0: make_word = 16'hD000 | stream[15:0];
                1: make_word = 16'hC000 | chunk[15:0];
                2: make_word = 16'hA000 | (stream[15:0] << 4) | chunk[15:0];
                default: make_word = lfsr_value;
            endcase
        end
    endfunction

    always_comb begin
        word_out = '0;
        word_out.valid = running && cadence == 2'd0;
        word_out.sel = stream_turn;
        word_out.d = make_word(
            stream_turn,
            chunk_index,
            chunk_word,
            selected_lfsr
        );
        word_out.frame_end = word_out.valid &&
                             chunk_index == CHUNK_COUNT - 1 &&
                             chunk_word == CHUNK_WORDS - 1;
    end

    always_ff @(posedge SYSCLK or negedge nRST) begin
        if (!nRST) begin
            stabilized_ff1 <= 1'b0;
            stabilized_ff2 <= 1'b0;
            running <= 1'b0;
            cadence <= 2'd0;
            stream_turn <= 2'd0;
            chunk_word <= 10'd0;
            chunk_index <= 4'd0;
            lfsr[0] <= 16'h1D0F;
            lfsr[1] <= 16'h2A5B;
            lfsr[2] <= 16'h5A31;
        end else begin
            stabilized_ff1 <= cam_stabilized;
            stabilized_ff2 <= stabilized_ff1;

            if (!running && stabilized_ff2) begin
                running <= 1'b1;
                cadence <= 2'd0;
                stream_turn <= 2'd0;
            end else if (running) begin
                if (cadence == 2'd0) begin
                    cadence <= 2'd1;
                end else if (cadence == 2'd1) begin
                    cadence <= 2'd2;
                end else if (cadence == 2'd2) begin
                    cadence <= 2'd3;
                end else begin
                    cadence <= 2'd0;
                    case (stream_turn)
                        2'd0: lfsr[0] <= lfsr_next(lfsr[0]);
                        2'd1: lfsr[1] <= lfsr_next(lfsr[1]);
                        default: lfsr[2] <= lfsr_next(lfsr[2]);
                    endcase
                    if (stream_turn == STREAM_COUNT - 1) begin
                        if (chunk_word == CHUNK_WORDS - 1) begin
                            chunk_word <= 10'd0;
                            if (chunk_index == CHUNK_COUNT - 1) begin
                                chunk_index <= 4'd0;
                                running <= 1'b0;
                            end else begin
                                chunk_index <= chunk_index + 4'd1;
                            end
                        end else begin
                            chunk_word <= chunk_word + 10'd1;
                        end
                        stream_turn <= 2'd0;
                    end else begin
                        stream_turn <= stream_turn + 2'd1;
                    end
                end
            end
        end
    end
endmodule
