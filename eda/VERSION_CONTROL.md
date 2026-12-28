# EDA version control

Track the native main/FPC projects, rules, local symbols/footprints, library tables, design decisions and review Markdown. FPC libraries resolve through ${KIPRJMOD}/.. so a worktree needs no absolute checkout path.

The 3D models in `JLCImport.3dshapes` are not tracked, because EasyEDA's terms do not allow distributing them. They are only needed for the 3D view; [README.md](README.md#3d-models) says how to get them. `version_control_checks.json` is an older record and still lists them.

History trees (including nested Git copies), automatic backups, personal KiCad settings, Gerber/drill exports, schematic PDFs and generated BOM CSVs remain local and ignored. Generate the two BOM CSV inputs before using merge_boms.py; the script is tracked. Do not delete the ignored artifacts as part of staging.

Analysis inputs, scripts, generated results, datasheets and source snapshots are local working data. They are packed with `archive/pack_analysis.sh` into a timestamped XZ/LZMA2 archive and restored with `archive/unpack_analysis.sh`; the latter selects the newest archive when no path is supplied and asks for confirmation before extraction. Archive files and manifests remain ignored. Review Markdown is the only content from `analysis/` intentionally tracked, so a clone contains the conclusions but not the private or bulky evidence inputs. The existing routing/fabrication verdict is historical evidence, not a new electrical or fabrication review.

Repository scripts use checkout-relative paths for project files. External AGM, Yosys and PlatformIO executables are resolved from explicit script parameters, `AGM_TOOL_PATH`, `YOSYS_PATH`, and `PLATFORMIO_PIO`, or from `PATH`; developer-specific installation paths are not stored in the repository.
