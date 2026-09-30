# Local EDA analysis archive

The `eda/analysis/` tree is a local working set. It contains historical PCB and schematic snapshots, netlists, CAM exports, supplier material, simulation inputs and generated review data. These files are useful for later investigation but are not part of the public source tree.

Only review Markdown under `eda/analysis/` is tracked by Git. Python helpers, JSON results, datasheets, generated images, source snapshots and manufacturing files remain local. Do not publish an analysis archive to a public repository or release without reviewing its contents first.

The former `pack_analysis.ps1` and `unpack_analysis.ps1` helpers were removed as part of the repository-wide shell migration. Archive creation and restoration are currently manual operations; preserve the timestamped `analysis_yyyyMMdd_HHmmss_KST.tar.xz` naming convention, exclude existing archives from new input snapshots, and verify the sidecar manifest and SHA-256 values before restoring data.

The archive is local and ignored by Git. If a future archive must be shared, review it separately and upload it as a private or access-controlled release asset only after removing design and manufacturing inputs that should not be public.
