#!/usr/bin/env bash
set -Eeuo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
output_dir=${MCU_TRANSPORT_TEST_OUTPUT_DIR:-"$repo_root/logic/build/mcu_transport_host"}
cxx=${CXX:-g++}
mkdir -p "$output_dir"
output_dir=$(cd -- "$output_dir" && pwd)
cd -- "$repo_root"

protocol_sources=(src/transport/protocol/protocol_codec.cpp src/transport/protocol/cobs_codec.cpp)
compiler_flags=(-std=c++17 -Wall -Wextra -Werror -I src/include)

"$cxx" "${compiler_flags[@]}" tests/mcu/test_transport_protocol.cpp "${protocol_sources[@]}" \
    -o "$output_dir/test_transport_protocol"
"$output_dir/test_transport_protocol" "$repo_root/protocol/v2/golden_vectors.json"
echo "PASS: MCU v2 protocol and golden vector"

"$cxx" "${compiler_flags[@]}" tests/mcu/test_transport_service.cpp "${protocol_sources[@]}" \
    src/transport/transport_service.cpp src/transport/control/control_channel.cpp src/log/log_ring.cpp     -o "$output_dir/test_transport_service"
"$output_dir/test_transport_service"
echo "PASS: MCU capture lifecycle and transport service"

"$cxx" "${compiler_flags[@]}" tests/mcu/test_capture_config.cpp src/camera/capture_config.cpp src/log/log_ring.cpp \
    -o "$output_dir/test_capture_config"
"$output_dir/test_capture_config"
echo "PASS: MCU capture parameters and log ring"

CXX="$cxx" SDK_CRC_HOST_TEST_OUTPUT_DIR="$output_dir" bash scripts/test/test_sdk_crc_qualification.sh
