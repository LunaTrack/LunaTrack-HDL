#pragma once

#include <cstddef>
#include <cstdint>

namespace ft::hw_test {

// Codec constants from logic/rtl/common.sv. The decoder must match the bitstream.
constexpr std::uint32_t CODEC_FRAME_SIZE = 224U;
constexpr std::uint32_t CODEC_FRAME_PIXELS = CODEC_FRAME_SIZE * CODEC_FRAME_SIZE;

// Outcome of decoding one frame.
//   COMPLETE   the frame ended with the in-band delimiter
//   TRUNCATED  the data ran out before the delimiter
//   CORRUPT    a codeword is impossible for the encoder (bad escape or delimiter)
enum class FrameEnd : std::uint8_t { COMPLETE, TRUNCATED, CORRUPT };

const char* to_string(FrameEnd end);

struct FrameStats {
    FrameEnd      end = FrameEnd::TRUNCATED;
    std::uint32_t start_bit = 0U;
    std::uint32_t end_bit = 0U;
    std::uint32_t pixels = 0U;
    std::uint32_t escapes = 0U;
    std::uint8_t  min = 0xFFU;
    std::uint8_t  max = 0U;
    std::uint32_t sum = 0U;

    // Largest difference between a pixel and the row 0 pixel in its column. A
    // pattern of identical rows keeps it within twice the codec error of 3.
    std::uint8_t max_row0_deviation = 0U;

    // FNV-1a over the reconstructed pixels. A static input, such as the sensor
    // test pattern, must give the same hash in every frame and every capture.
    std::uint32_t hash = FNV_OFFSET_BASIS;

    static constexpr std::uint32_t FNV_OFFSET_BASIS = 2166136261U;
    static constexpr std::uint32_t FNV_PRIME = 16777619U;
};

// Software decoder for one camera stream of the shared codec
// (docs/SHARED_IMAGE_CODEC.md): Rice codes with K = 0 and 16-bit escapes, MED
// prediction on reconstructed neighbors, non-uniform dequantization, and the
// 0x0000 0x0001 frame delimiter. The data is a run of AHB words as the FPGA wrote
// them, so each halfword is bytes [lo, hi], read from bit 15 down to bit 0.
class FrameDecoder {
public:
    FrameDecoder(const std::uint8_t* data, std::size_t bytes) : data(data), bit_count((std::uint32_t) bytes * 8U) {}

    // Decodes from the current position through the next delimiter. When
    // print_rows is set, each finished row is printed as "IMG yyy <hex pixels>".
    // Rows past CODEC_FRAME_SIZE are counted but their border flags are guesses.
    FrameStats decode_frame(bool print_rows);

    bool at_end() const {
        return this->position >= this->bit_count;
    }

private:
    // Returns count bits (at most 32) from the current position, MSB first. Bits
    // past the end of the data read as 0.
    std::uint32_t peek(unsigned count) const;

    std::uint32_t bit_at(std::uint32_t bit) const;

    const std::uint8_t* data;
    std::uint32_t       bit_count;
    std::uint32_t       position = 0U;

    // Reconstructed previous and current rows, and a copy of row 0.
    std::uint8_t above[CODEC_FRAME_SIZE] = {};
    std::uint8_t current[CODEC_FRAME_SIZE] = {};
    std::uint8_t row0[CODEC_FRAME_SIZE] = {};
};

} // namespace ft::hw_test
