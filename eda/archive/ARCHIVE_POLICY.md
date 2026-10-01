# Local EDA analysis archive

The `eda/analysis/` tree is a local working set. It contains historical PCB and schematic snapshots, netlists, CAM exports, supplier material, simulation inputs and generated review data. These files are useful for later investigation but are not part of the public source tree.

Only review Markdown under `eda/analysis/` is tracked by Git. Python helpers, JSON results, datasheets, generated images, source snapshots and manufacturing files remain local. Do not publish an analysis archive to a public repository or release without reviewing its contents first.

Use `pack_analysis.sh` to create a timestamped `analysis_yyyyMMdd_HHmmss_KST.tar.xz` archive under this directory. The archive uses the available `tar` XZ compressor and writes a sidecar manifest with the archive hash, source file list and per-file SHA-256 values. Existing archive files under the input tree are excluded from a new snapshot.

Use `unpack_analysis.sh` to restore an archive to `eda/analysis/`. An explicit `--archive-path` may be supplied; otherwise the newest timestamped archive is selected. The script validates archive paths and the sidecar hash, asks for confirmation before extraction, and verifies restored files against the manifest when one is present.

The archive is local and ignored by Git. If a future archive must be shared, review it separately and upload it as a private or access-controlled release asset only after removing design and manufacturing inputs that should not be public.
