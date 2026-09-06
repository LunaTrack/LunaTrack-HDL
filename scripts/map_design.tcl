# Map the complete board design from the current sv2v output.  This wrapper
# avoids Windows command-line quote splitting of the RETIMING argument.
set argv [list "@set RETIMING 100" "board.v" "facial_v2.v" "build/gen.v"]
set repo_dir [file dirname [file normalize [info script]]]
source [file join $repo_dir .. logic af_map.tcl]
