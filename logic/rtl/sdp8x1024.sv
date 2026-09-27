// address is 10 bit
interface sdp8_port_if;
    logic rw_en;
    u8 d;
    u10 addr; // 0 ~ 1023
endinterface

module SDP8x1024(
    logic clk_r,
    sdp8_port_if port_r,
    logic clk_w,
    sdp8_port_if port_w
);
    (* ram_style = "block" *)
    u8 mem[1024]; // 8 bit x 1024 -> 8192 bits.

    always_ff @(posedge clk_w) begin
        if (port_w.rw_en) mem[port_w.addr] <= port_w.d;
    end

    always_ff @(posedge clk_r) begin
        if (port_r.rw_en) port_r.d <= mem[port_r.addr];
    end
endmodule