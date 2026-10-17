#include "transport/protocol/cobs_codec.hpp"

namespace ft::transport::protocol {

bool CobsCodec::encode(const std::uint8_t* input,
                       std::size_t         input_bytes,
                       std::uint8_t*       output,
                       std::size_t         output_capacity,
                       std::size_t&        output_bytes) {
    output_bytes = 0U;
    if (output_capacity == 0U) return false;

    std::size_t  code_index = 0U;
    std::size_t  write = 1U;
    std::uint8_t code = 1U;

    for (std::size_t read = 0U; read < input_bytes; ++read) {
        if (input[read] == 0U) {
            if (code_index >= output_capacity || write >= output_capacity) {
                return false;
            }
            output[code_index] = code;
            code_index = write++;
            code = 1U;
        } else {
            if (write >= output_capacity) return false;
            output[write++] = input[read];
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

    if (code_index >= output_capacity) return false;
    output[code_index] = code;
    output_bytes = write;
    return true;
}

bool CobsCodec::decode(const std::uint8_t* input,
                       std::size_t         input_bytes,
                       std::uint8_t*       output,
                       std::size_t         output_capacity,
                       std::size_t&        output_bytes) {
    output_bytes = 0U;
    std::size_t read = 0U;
    std::size_t write = 0U;

    while (read < input_bytes) {
        const std::uint8_t code = input[read++];
        if (code == 0U || (std::size_t) (code - 1U) > input_bytes - read) {
            return false;
        }
        if (write + (std::size_t) (code - 1U) > output_capacity) {
            return false;
        }
        for (std::uint8_t copy = 1U; copy < code; ++copy) {
            output[write++] = input[read++];
        }
        if (code != 0xFFU && read < input_bytes) {
            if (write == output_capacity) return false;
            output[write++] = 0U;
        }
    }

    output_bytes = write;
    return true;
}

} // namespace ft::transport::protocol
