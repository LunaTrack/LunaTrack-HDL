# Rebuild the mapped VQM from the current sv2v output.  This wrapper avoids
# Windows command-line quote splitting of the RETIMING argument.
set argv [list "@set RETIMING 100" "board.v" "facial_v2.v" "src/gen.v"]
source af_map.tcl
