// address is 8 bit
interface sdp32_port_if;
    logic wr_en;
    u32 dout;
    u32 din;
    u8 addr; // 0 ~ 255
endinterface

// wr_en of read port is ignored
module SDP32x256(
    logic clk_r,
    sdp32_port_if port_r,
    logic clk_w,
    sdp32_port_if port_w
);
    (* ram_style = "block" *)
    reg u32 mem[256]; // 32 bit x 256 -> 8192 bits.

    always_ff @(posedge clk_w) begin
        if (port_w.wr_en) mem[port_w.addr] <= port_w.din;
    end

    always_ff @(posedge clk_r) begin
        port_r.dout <= mem[port_r.addr];
    end
endmodule