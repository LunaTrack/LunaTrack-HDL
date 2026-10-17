module PACKER16_32(
    input logic nrst,
    input logic clk,
    input packed16_t in16,
    output packed32_t out32
);
    // One 16-bit holding register per stream
    logic[15:0] half[0:2];

    // 1 = first half received, waiting for second half
    logic[2:0] pending;

    // Shared registered output
    u32 word_q;
    u2 sel_q;
    boolean valid_q;

    always_ff @(posedge clk or negedge nrst) begin
        if (!nrst) begin
            pending <= 3'b0;
            valid_q <= 1'b0;
        end else begin
            valid_q <= 1'b0;
            if (in16.valid)
                unique case (in16.sel)
                    2'd0: begin
                        pending[0] <= ~pending[0];
                        valid_q <= pending[0];
                    end
                    2'd1: begin
                        pending[1] <= ~pending[1];
                        valid_q <= pending[1];
                    end
                    2'd2: begin
                        pending[2] <= ~pending[2];
                        valid_q <= pending[2];
                    end
                endcase
        end
    end

    // Payload FFs are unreset; valid_q owns the output.
    always_ff @(posedge clk) begin
        word_q[31:16] <= in16.d;
        sel_q <= in16.sel;
        unique case (in16.sel)
            2'd0: begin
                word_q[15:0] <= half[0];
                if (in16.valid) half[0] <= in16.d;
            end
            2'd1: begin
                word_q[15:0] <= half[1];
                if (in16.valid) half[1] <= in16.d;
            end
            2'd2: begin
                word_q[15:0] <= half[2];
                if (in16.valid) half[2] <= in16.d;
            end
        endcase
    end

    assign out32 = '{
        d: word_q,
        valid: valid_q,
        sel: sel_q
    };

`ifndef ALTA_SYN
    always_ff @(posedge clk) if (nrst && in16.valid) begin
        if ((in16.sel < 3) !== 1'b1)
            $fatal(1, "PACKER16_32: invalid input camera");
    end
`endif
endmodule
