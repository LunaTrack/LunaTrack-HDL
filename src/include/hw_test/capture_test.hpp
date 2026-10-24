#pragma once

#include <cstdint>

namespace ft::hw_test {

// Outcome of one capture and the decode of its copy.
struct CaptureResult {
    std::uint32_t chunks = 0U;
    bool          timed_out = false;
    bool          overflow = false;
    bool          capture_status_seen = false;

    // LIFECYCLE acknowledges capture only when all three DVP inputs run, so
    // capture_status must go HIGH exactly when all three cameras are configured.
    bool capture_status_expected = false;

    // Chunk toggles of streams without a camera (a fault), and of the other
    // streams that have one (expected while they run).
    std::uint32_t other_toggles = 0U;
    std::uint32_t camera_toggles = 0U;

    // Frames that ended with the delimiter. Only the last frame of a copy may be
    // truncated, because the copy ends at a chunk boundary.
    std::uint32_t complete_frames = 0U;
    std::uint32_t wrong_size_frames = 0U;
    bool          corrupt = false;

    // Hash of frame 0, and how many complete frames differ from the reference
    // (frame 0 of this capture, or of the first capture in a soak).
    std::uint32_t first_hash = 0U;
    std::uint32_t hash_changes = 0U;

    // True when nothing points to a capture, codec or bus fault.
    bool clean() const {
        return this->chunks > 0U && !this->timed_out && !this->overflow && this->other_toggles == 0U && this->complete_frames > 0U
               && this->wrong_size_frames == 0U && !this->corrupt && this->capture_status_seen == this->capture_status_expected;
    }
};

// Stages 3 and 4: FPGA capture of one camera stream. A capture raises
// capture_ctrl, copies each 1,400-byte chunk of the stream from its SRAM ring into
// MCU RAM as the chunk toggle reports it, and stops when the copy buffer is full
// or the chunks stop. The pipeline resets while capture_ctrl is LOW, so the copy
// starts at the first pixel of a frame and every frame boundary is a codec
// delimiter. The copy is then decoded in software and each frame is checked.
class CaptureTest {
public:
    explicit CaptureTest(std::uint8_t stream) : stream(stream) {}

    // Streams with a configured camera, bit n for DVPn. Every capture runs all of
    // them; only the selected stream is copied and decoded.
    void set_cameras(std::uint8_t mask) {
        this->camera_mask = mask;
    }

    // Selects the stream later captures copy. Returns false for a stream without a camera.
    bool select_stream(std::uint8_t stream);

    // Runs one capture. When verbose, prints the chunk timing, status lines and
    // the decoded statistics of every frame.
    CaptureResult run(bool verbose);

    // Stage 4: runs count captures back to back, one summary line each, and
    // compares every frame hash with frame 0 of the first capture.
    void soak(std::uint32_t count);

    // Decodes frame index of the last capture and prints its rows between
    // "IMG BEGIN" and "IMG END" lines for tools/hw-test/capture_frame.py.
    void dump_frame(std::uint32_t index);

private:
    // Raises capture_ctrl, fills the copy buffer and drops capture_ctrl.
    void capture(CaptureResult& result);

    // Decodes the copy into result, printing each frame when verbose. Frames whose
    // hash differs from *reference_hash, or from this copy's frame 0 when it is
    // null, are counted in result.hash_changes.
    void decode(CaptureResult& result, bool verbose, const std::uint32_t* reference_hash);

    // Time at a byte offset of the copy, interpolated between chunk arrivals.
    std::uint32_t time_at_byte(std::uint32_t byte) const;

    std::uint8_t  stream;
    std::uint8_t  camera_mask = 0U;
    std::uint32_t chunk_count = 0U;
    std::uint32_t start_us = 0U;
};

} // namespace ft::hw_test
