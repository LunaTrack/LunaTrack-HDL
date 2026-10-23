#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workspace_dir=$(cd -- "$script_dir/.." && pwd)
source "$script_dir/lib/script_common.sh"

output_arg=''
rtl_arg=''
yosys_arg=''

usage() {
    cat <<'USAGE'
Usage: map_logic.sh [--output-dir DIR] [--rtl-directory DIR] [--yosys-path PATH]

Flatten the active RTL with sv2v and run AGM/Yosys mapping. The default output
directory is logic/. No fit is run by this script.
USAGE
}

while (($# > 0)); do
    case "$1" in
        --output-dir)
            (($# >= 2)) || { usage >&2; exit 2; }
            output_arg=$2
            shift 2
            ;;
        --rtl-directory)
            (($# >= 2)) || { usage >&2; exit 2; }
            rtl_arg=$2
            shift 2
            ;;
        --yosys-path)
            (($# >= 2)) || { usage >&2; exit 2; }
            yosys_arg=$2
            shift 2
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            printf 'ERROR: unknown argument: %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

logic_dir="$workspace_dir/logic"
output_dir=${output_arg:-$logic_dir}
if [[ -d "$output_dir" ]]; then
    output_dir=$(cd -- "$output_dir" && pwd)
else
    mkdir -p "$output_dir"
    output_dir=$(cd -- "$output_dir" && pwd)
fi
rtl_dir=${rtl_arg:-$workspace_dir/logic/rtl}
rtl_dir=$(cd -- "$rtl_dir" && pwd)

sv2v_bin=$(script_resolve_program sv2v "${SV2V_BIN:-$workspace_dir/tools/sv2v.exe}")
yosys_bin=$(script_resolve_external_tool "$yosys_arg" YOSYS_PATH 'Yosys' yosys.exe yosys)
python_bin=$(script_resolve_program python "${PYTHON_BIN:-python}")
mkdir -p "$output_dir/build" "$output_dir/alta_logs"

if [[ "$output_dir" != "$logic_dir" ]]; then
    for file in board.v facial_v2.v board.pre_map.asf board.post_map.asf \
        board.proj board.sdc board.vex board.asf board.pre.asf board.post.asf \
        af_ip.tcl af_run.tcl; do
        script_require_file "$logic_dir/$file"
        cp -f "$logic_dir/$file" "$output_dir/$file"
    done
fi

head=$(git -C "$workspace_dir" rev-parse HEAD) || script_die 'cannot identify source revision'
names=(common.sv lifecycle.sv sdp8x1024.sv dvp.sv spatial_dpcm.sv rice.sv bitpacker.sv packer16_32.sv ahb.sv main.sv)
sources=()
for name in "${names[@]}"; do
    script_require_file "$rtl_dir/$name"
    sources+=("$rtl_dir/$name")
done

pushd "$output_dir" >/dev/null
trap 'popd >/dev/null' EXIT
if ! grep -Eq '^[[:space:]]*MAIN[[:space:]]+main[[:space:]]*\(' facial_v2.v; then
    script_die 'facial_v2.v has no project-owned MAIN instance; run prepare_logic.sh with the body fragment first'
fi
script_log 'sv2v active MAIN RTL'
# Exclude simulation guards before sv2v expands their severity tasks.
if ! "$sv2v_bin" -DALTA_SYN --top=MAIN "${sources[@]}" > alta_logs/sv2v.raw.v 2> alta_logs/sv2v.stderr.log; then
    script_die 'sv2v failed; see alta_logs/sv2v.stderr.log'
fi
[[ -s alta_logs/sv2v.raw.v ]] || script_die 'sv2v produced no RTL'
mv -f alta_logs/sv2v.raw.v build/gen.v

af_map_path="$logic_dir/af_map.tcl"
script_require_file "$af_map_path"
af_map_tcl=$(script_windows_path "$af_map_path")
af_map_tcl=${af_map_tcl//\\//}
cat > build/map_current.tcl <<EOF
set argv [list "@set RETIMING 100" "board.v" "facial_v2.v" "build/gen.v"]
source {$af_map_tcl}
EOF

sv2v_version=$($sv2v_bin --version 2>&1 || true)
yosys_version=$($yosys_bin -V 2>&1 || true)
"$python_bin" "$script_dir/lib/mapping_manifest.py" "$workspace_dir" "$output_dir" "$rtl_dir" "$head" "$script_dir/map_logic.sh" "$sv2v_version" "$yosys_version" "${sources[@]}"

script_log 'AGM/Yosys mapping'
"$yosys_bin" -TQd -v 1 -L alta_logs/map.log -p 'tcl build/map_current.tcl'
if grep -Eq '^[[:space:]]+[0-9]+[[:space:]]+\$mem' alta_logs/map.log; then
    script_die 'mapping left unresolved memory cells; LUT/FF statistics are incomplete'
fi
printf 'MAPPING PASS: %s (fit was not run)\n' "$output_dir"
