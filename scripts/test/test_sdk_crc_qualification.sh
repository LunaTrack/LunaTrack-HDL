#!/usr/bin/env bash
set -Eeuo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
output_dir=${SDK_CRC_HOST_TEST_OUTPUT_DIR:-"$repo_root/logic/build/sdk_crc_qualification_host"}
mkdir -p "$output_dir"

cxx=${CXX:-g++}
executable="$output_dir/test_sdk_crc_qualification"
"$cxx" \
    -std=c++20 \
    -Wall -Wextra -Werror -Wno-unused-parameter \
    -DFT_CRC_BACKEND_HOST_TEST \
    -I "$repo_root/tests/sdk_transport_fake_sdk" \
    -I "$repo_root/src/include" \
    "$repo_root/tests/test_sdk_crc_qualification.cpp" \
    "$repo_root/src/transport/io/sdk_transport_backend.cpp" \
    "$repo_root/src/transport/protocol/protocol_codec.cpp" \
    -o "$executable"

"$executable"
