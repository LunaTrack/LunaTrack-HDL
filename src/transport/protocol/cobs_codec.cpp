#include "transport/protocol/cobs_codec.hpp"

namespace ft::transport::protocol {

// Encoding works one block at a time. A block is a code byte followed by the
// non-zero data bytes it stands for. The code byte is the block length including
// itself, so it tells the decoder where the next code byte is and where the
// zero that was removed belongs.
//
// Loop invariants:
//   code_index  output position of the current block's code byte. That byte is
//               written when the block ends.
//   code        length of the current block, including its code byte: one plus
//               the non-zero bytes copied into it so far.
//   write       next free output position.
bool CobsCodec::encode(const std::uint8_t* input,
                       std::size_t         input_bytes,
                       std::uint8_t*       output,
                       std::size_t         output_capacity,
                       std::size_t&        output_bytes) {
    output_bytes = 0U;
    if (output_capacity == 0U) return false;

    // Reserve output[0] for the first code byte.
    std::size_t  code_index = 0U;
    std::size_t  write = 1U;
    std::uint8_t code = 1U;

    for (std::size_t read = 0U; read < input_bytes; ++read) {
        if (input[read] == 0U) {
            // A zero in the input closes the current block. Its code byte records
            // the block length, and the next block's code byte is reserved at
            // the current write position.
            if (code_index >= output_capacity || write >= output_capacity) {
                return false;
            }
            output[code_index] = code;
            code_index = write++;
            code = 1U;
        } else {
            // A non-zero byte is copied into the current block.
            if (write >= output_capacity) return false;
            output[write++] = input[read];

            // A full block holds 254 non-zero bytes, so its code is 0xFF. It is
            // closed here even though no zero was removed. The decoder therefore
            // does not restore a zero after a 0xFF block, and the next block
            // starts directly after it.
            if (++code == 0xFFU) {
                if (code_index >= output_capacity || write >= output_capacity) {
                    return false;
                }
                output[code_index] = code;
                code_index = write++;
                code = 1U;
            }
        }
    }

    // Close the final block. No zero is emitted for it; the frame delimiter is
    // appended by the caller.
    if (code_index >= output_capacity) return false;
    output[code_index] = code;
    output_bytes = write;
    return true;
}

// Decoding reads one block per iteration: the code byte, then code - 1 data
// bytes. A block that is not 0xFF is followed by one zero in the output, except
// when it is the last block in the input. A 0xFF block is followed by no zero,
// mirroring the encoder.
bool CobsCodec::decode(const std::uint8_t* input,
                       std::size_t         input_bytes,
                       std::uint8_t*       output,
                       std::size_t         output_capacity,
                       std::size_t&        output_bytes) {
    output_bytes = 0U;
    std::size_t read = 0U;
    std::size_t write = 0U;

    while (read < input_bytes) {
        // Read the code byte. A zero code is never valid, and the data it
        // announces must fit in the rest of the input.
        const std::uint8_t code = input[read++];
        if (code == 0U || (std::size_t) (code - 1U) > input_bytes - read) {
            return false;
        }

        // The decoded data must fit in the output buffer.
        if (write + (std::size_t) (code - 1U) > output_capacity) {
            return false;
        }

        // Copy the block's data bytes.
        for (std::uint8_t copy = 1U; copy < code; ++copy) {
            output[write++] = input[read++];
        }

        // Restore the zero that the encoder removed. It is omitted after a 0xFF
        // block, which had no zero, and after the final block.
        if (code != 0xFFU && read < input_bytes) {
            if (write == output_capacity) return false;
            output[write++] = 0U;
        }
    }

    output_bytes = write;
    return true;
}

} // namespace ft::transport::protocol
