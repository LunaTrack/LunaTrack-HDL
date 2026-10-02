"""Generate independent deterministic payload CRCs using Python's zlib."""
import argparse
import pathlib
import zlib

SEEDS = (0x1D0F, 0x2A5B, 0x5A31)

def next_lfsr(value):
    feedback = ((value >> 15) ^ (value >> 13) ^ (value >> 12) ^ (value >> 10)) & 1
    return ((value << 1) | feedback) & 0xFFFF

def payload(stream, pattern):
    value = SEEDS[stream] ^ (pattern << 8)
    result = bytearray()
    for offset in range(700):
        markers = (0xD000 | stream, 0xC000 | pattern,
                   0xA000 | (stream << 5) | pattern)
        word = markers[offset] if offset < 3 else value
        result.extend(word.to_bytes(2, 'little'))
        value = next_lfsr(value)
    return bytes(result)

def matrix_times(matrix, value):
    return_value = 0
    for bit in range(32):
        if value & (1 << bit):
            return_value ^= matrix[bit]
    return return_value

def shift_crc(value, length):
    # Reflected IEEE polynomial: one zero bit, then square to byte powers.
    odd = [0xEDB88320] + [1 << bit for bit in range(31)]
    even = [matrix_times(odd, entry) for entry in odd]
    odd = [matrix_times(even, entry) for entry in even]
    while length:
        even = [matrix_times(odd, entry) for entry in odd]
        if length & 1:
            value = matrix_times(even, value)
        length >>= 1
        if not length:
            break
        odd = [matrix_times(even, entry) for entry in even]
        if length & 1:
            value = matrix_times(odd, value)
        length >>= 1
    return value

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=pathlib.Path, required=True)
    args = parser.parse_args()
    assert zlib.crc32(b'123456789') == 0xCBF43926
    rows = [[zlib.crc32(payload(stream, pattern)) for pattern in range(32)]
            for stream in range(3)]
    shift = [shift_crc(1 << bit, 1400) for bit in range(32)]
    for stream in range(3):
        for pattern in range(32):
            metadata = bytes((index * 37 + pattern) & 255 for index in range(16))
            assert (matrix_times(shift, zlib.crc32(metadata)) ^ rows[stream][pattern]) == \
                zlib.crc32(metadata + payload(stream, pattern))
    text = '#pragma once\n\n#include <cstdint>\n\nnamespace ft::bench {\n'
    text += 'inline constexpr std::uint32_t k_payload_crc[3][32] = {\n'
    for row in rows:
        text += '    {\n'
        for start in range(0, 32, 4):
            text += '        ' + ', '.join(f'0x{x:08X}U' for x in row[start:start+4]) + ',\n'
        text += '    },\n'
    text += '};\n\ninline constexpr std::uint32_t k_crc_shift1400[32] = {\n'
    for start in range(0, 32, 4):
        text += '    ' + ', '.join(f'0x{x:08X}U' for x in shift[start:start+4]) + ',\n'
    text += '};\n}  // namespace ft::bench\n'
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(text, encoding='utf-8', newline='\n')

if __name__ == '__main__':
    main()
