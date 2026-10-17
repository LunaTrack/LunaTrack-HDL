#pragma once

#include <cstddef>
#include <cstdint>

namespace ft::transport::protocol {

class CobsCodec {
public:
    static bool encode(const std::uint8_t* input,
                       std::size_t         input_bytes,
                       std::uint8_t*       output,
                       std::size_t         output_capacity,
                       std::size_t&        output_bytes);

    static bool decode(const std::uint8_t* input,
                       std::size_t         input_bytes,
                       std::uint8_t*       output,
                       std::size_t         output_capacity,
                       std::size_t&        output_bytes);
};

} // namespace ft::transport::protocol
