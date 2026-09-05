// Legacy bitpacker implementation.  The live design uses BITPACKER16_VAR16.
// This file is retained only for historical comparison.
//
// !!!!!!!!!!!!! 
// !           ! The producer should NEVER output data continously.
// !  WARNING  ! If producer wrote one var16 at clock 0, it must wait one clock. 
// !           ! If producer writes one var16 at clock 0 and then clock 1, this module will completely ignore and miss that data.
// !!!!!!!!!!!!! 
//
// *WARNING*:
// also this module will ignore next clock's data if frame_end=1
// when combined with above thing, if data is over 16 bit and frame_end=1, 2 clock free time will be needed. (not always though. but it can happen. look at the code)
module BITPACKER16_VAR16_OLD(
    input logic nRST,

    var16_if var16,

    input logic CLK,

    output u16 packed_data,
    output boolean packed_valid
);
    u32 buffer;
    size32 cnt;

    u16 remaining_input;
    size16 remaining_cnt;
    boolean last_frame_end;

    boolean flush_buffer;

    u32 buffer_next;
    size32 cnt_next;

    always_ff @(posedge CLK or negedge nRST) 
        if (!nRST) begin
            buffer <= 32'b0;
            cnt <= 0;
            packed_valid <= 0;
            flush_buffer <= 0;
            last_frame_end <= 0;
            remaining_cnt <= 0;
            remaining_input <= 0;
        end else begin
            packed_valid <= 0;

            if (remaining_cnt != 0) begin
                buffer_next = buffer | ({ 16'b0, remaining_input } << cnt);
                cnt_next = cnt + remaining_cnt;

                // here, we use last_frame_end. because frame_end is not valid here. input_valid is not guaranteed to be true at this clock too.
                if (cnt_next >= 16) begin
                    packed_data <= buffer_next[15:0];
                    packed_valid <= 1;

                    buffer <= buffer_next >> 16;
                    cnt <= cnt_next - 16;

                    // Data is remaining. buffer needs to be flushed.
                    if (last_frame_end && cnt_next != 16) flush_buffer <= 1;
                end else begin
                    // when it is not frame_end (frame_end=0), packed_valid should be 0 because it is still accumulating
                    // but when the pixel is frame_end (frame_end=1), packet_vaild must be 1 whether the buffer is filled or not. it needs to flush buffer.
                    // mcu will process padded zeros 
                    if (last_frame_end) begin
                        packed_valid <= 1;
                        packed_data <= buffer_next[15:0];

                        buffer <= 32'b0;
                        cnt <= 0;
                    end else begin
                        packed_valid <= 0;

                        buffer <= buffer_next;
                        cnt <= cnt_next;
                    end
                end

                remaining_cnt <= 0;
            end else if (flush_buffer) begin
                packed_data <= buffer[15:0];
                packed_valid <= 1;
                buffer <= 64'b0;
                cnt <= 0;
                flush_buffer <= 0;
            end else if (var16.valid) begin
                // The live format is limited to 16 bits, so this legacy
                // continuation path is unreachable in normal operation.

                // Going to flush buffer next clock if this clock is end of the frame
                // When flush is registered, next data will be IGNORED whether it is VALID or not valid.
                // fine to ignore because already frame is ended. and PCLK is so slow than HSCLK so using one more clock will be fine, also frame boundaries have massive delay. like 16ms.

                if (var16.length > 16) begin
                    buffer_next = buffer | ({ 16'b0, var16.d[15:0] } << cnt);
                    
                    remaining_input <= 0;
                    remaining_cnt <= var16.length - 16;

                    // in this case, cnt_next >= 16 is always true because cnt_next = cnt + 16.
                    // so just cut all the unused logic and use this only 
                    packed_data <= buffer_next[15:0];
                    packed_valid <= 1;

                    buffer <= buffer_next >> 16;
                    // p.s. cnt doesnt change. bc cnt_next = cnt + 16, cnt <= cnt_next - 16 (=cnt);

                    last_frame_end <= var16.frame_end;
                end else begin
                    buffer_next = buffer | ({ 16'b0, var16.d[15:0] } << cnt);
                    cnt_next = cnt + var16.length;

                    if (cnt_next >= 16) begin
                        packed_data <= buffer_next[15:0];
                        packed_valid <= 1;

                        buffer <= buffer_next >> 16;
                        cnt <= cnt_next - 16;

                        // Data is remaining. buffer needs to be flushed.
                        if (var16.frame_end && cnt_next != 16) flush_buffer <= 1;
                    end else begin
                        // when it is not frame_end (frame_end=0), packed_valid should be 0 because it is still accumulating
                        // but when the pixel is frame_end (frame_end=1), packet_vaild must be 1 whether the buffer is filled or not. it needs to flush buffer.
                        // mcu will process padded zeros 
                        if (var16.frame_end) begin
                            packed_valid <= 1;
                            packed_data <= buffer_next[15:0];

                            buffer <= 32'b0;
                            cnt <= 0;
                        end else begin
                            packed_valid <= 0;

                            buffer <= buffer_next;
                            cnt <= cnt_next;
                        end
                    end
                end
            end
        end
endmodule
