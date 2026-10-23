#pragma once

#include <cstddef>
#include <cstdint>

namespace ft::transport::protocol {

// Consistent Overhead Byte Stuffing for the control UART frames. Encoding
// removes every 0x00 byte from the payload, so a 0x00 can mark the end of a
// frame. Both directions are bounds-checked: they return false rather than
// write past the output capacity.
class CobsCodec {
public:
    // Encodes input_bytes bytes from input into output. The result has no 0x00
    // delimiter; the caller appends it. On success output_bytes is the encoded
    // length. On failure output_bytes is 0.
    static bool encode(const std::uint8_t* input,
                       std::size_t         input_bytes,
                       std::uint8_t*       output,
                       std::size_t         output_capacity,
                       std::size_t&        output_bytes);

    // Decodes one COBS-encoded frame (without its 0x00 delimiter) from input into
    // output. Returns false for a malformed frame or when the decoded data would
    // not fit in output_capacity. On success output_bytes is the decoded length.
    static bool decode(const std::uint8_t* input,
                       std::size_t         input_bytes,
                       std::uint8_t*       output,
                       std::size_t         output_capacity,
                       std::size_t&        output_bytes);
};

} // namespace ft::transport::protocol
