#pragma once

#include <cstdint>

namespace ft::hw_test {

// Stage 3: FPGA capture of one camera stream. A capture raises capture_ctrl,
// copies each 1,400-byte chunk of the stream from its SRAM ring into MCU RAM as
// the chunk toggle reports it, and stops when the copy buffer is full or the
// chunks stop. The pipeline resets while capture_ctrl is LOW, so the copy starts
// at the first pixel of a frame and every frame boundary is a codec delimiter.
// The copy is then decoded in software and each frame is reported.
class CaptureTest {
public:
    explicit CaptureTest(std::uint8_t stream) : stream(stream) {}

    // Runs one capture and prints the chunk timing, status lines and the decoded
    // statistics of every frame in it.
    void run();

    // Decodes frame index of the last capture and prints its rows between
    // "IMG BEGIN" and "IMG END" lines for tools/hw-test/capture_frame.py.
    void dump_frame(std::uint32_t index);

private:
    // Time at a byte offset of the copy, interpolated between chunk arrivals.
    std::uint32_t time_at_byte(std::uint32_t byte) const;

    std::uint8_t  stream;
    std::uint32_t chunk_count = 0U;
    std::uint32_t start_us = 0U;
};

} // namespace ft::hw_test
