# Main Board Hardware Package

## Current source and review status — 2026-09-27

The latest focused review is [2026-09-26 routing and fabrication closure](../eda/analysis/routing_fpc_closure_20260926/REVIEW.md). Its verdict is limited to the reviewed bare-PCB prototype / hand-assembly batch; hardware qualification remains pending. The older dated sections below are historical and do not supersede that closure.


This contains engineering inputs and release gates for the single
production-intent all-in-one main board. The active KiCad 10 design now lives
in `../eda/`; it is routed and reviewed with unresolved release items. Option 2
(one six-layer board) is the active target. Option 3 (two regions in one
uncut fabrication outline, separated after delivery) is retained as a
documented fallback. The cross-session starting point is
[PCB_COMPONENT_AND_SIGNAL_DECISIONS.md](PCB_COMPONENT_AND_SIGNAL_DECISIONS.md),
updated 2026-09-13 with the entire review discussion, settled choices, implementation
status, source hashes and dated evidence links. Read it together with
[MAIN_PCB_DESIGN_BRIEF.md](MAIN_PCB_DESIGN_BRIEF.md) and
[PREORDER_REVIEW.md](PREORDER_REVIEW.md) before changing the design.

The final reviewed ground-reference/stitching work is closed. Capacitor/BOM,
camera current/IO/physical data, GPIO28 recovery, power/thermal, optical and final
manufacturing qualification remain open. A newer saved PCB existed at handoff;
do not infer its review status solely from an older report.

Keep KiCad source, libraries, manufacturing exports, BOM, centroid data, and completed review records together with the project. Gerbers alone are not the source of truth.
