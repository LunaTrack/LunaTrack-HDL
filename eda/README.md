# KiCad Main PCB Project

## Current source and review status — 2026-09-27

The latest focused review is [2026-09-26 routing and fabrication closure](analysis/routing_fpc_closure_20260926/REVIEW.md). Its verdict is limited to the reviewed bare-PCB prototype / hand-assembly batch; hardware qualification remains pending. The older dated sections below are historical and do not supersede that closure.


This directory is the KiCad 10 source for the VR facial tracker production-intent
board. The active target is one all-in-one six-layer PCB (option 2): power
entry, AG32, ESP32-C5, cameras, transport, service, and IR illumination are
designed together in one schematic and one board outline.

Option 3 remains an explicit fallback if the all-in-one floorplan does not fit:
the same rectangular fabrication board may contain a power/front-panel region
and a compute/camera region, with the user separating them after delivery. Do
not add a V-score, tabs, mouse-bites, milling slot, or separation drill pattern
unless this fallback is deliberately selected at release time.

## Latest capacitor/layout delta — 2026-09-14

The [new electrolytic-output review](analysis/electrolytic_review_20260914/REVIEW.md)
reopens PCB review after footprint rework. **C37/C41/C47 are reversed, and the new
LED_E1_VDD power trace interrupts the QIO ground reference.** Resolve these before
release. This latest stage supersedes the preceding schematic-only review scope.

## Current partial BOM stage — 2026-09-14

The [latest schematic/BOM review](analysis/bom_partial_20260913/REVIEW.md) resolves
all selected LCSC identities and records capacitor, footprint-assignment and
assembly-exclusion checks. **The PCB is intentionally awaiting footprint rework;
this latest review excludes PCB/layout checks.** Read this newer status before
applying the routed-board handoff below.

## Current review handoff — 2026-09-13

The board is routed. Ground-reference and USB/DVP/QIO/VSYNC/XCLK return-via
cleanup is closed on the [last reviewed snapshot](analysis/return_path_final_20260913/REVIEW.md).
This is not whole-board fabrication approval. A newer save existed at handoff;
compare source hashes before carrying review results forward.

The [current decision record](../hardware/PCB_COMPONENT_AND_SIGNAL_DECISIONS.md)
consolidates this session, superseded recommendations, exact hashes and links to
all review stages. The [pre-order checklist](../hardware/PREORDER_REVIEW.md)
identifies remaining work. Do not restore removed PCLK DNP capacitors, demand an
independent eye-off mode, adopt the rejected custom stackup, or copy an analysis
trial board into the live project based on older reports.

Before editing the schematic or PCB, read:

1. `../hardware/MAIN_PCB_DESIGN_BRIEF.md` — current architecture and explicit
   open decisions.
2. `../hardware/DESIGN_INPUTS.md` — release-blocking physical/electrical data.
3. `../hardware/PCB_COMPONENT_AND_SIGNAL_DECISIONS.md` — selected L1/L2--L4
   candidates, capacitor/crystal decisions, current LED intent, routing closure,
   review provenance and unresolved implementation items.
4. `../hardware/SUB_PCB_REUSE.md` — legacy sub-PCB information and the
   optional bench-fixture rules; it is not the production power architecture.
5. `../hardware/PREORDER_REVIEW.md` and `../hardware/FIRST_POWER_UP.md` —
   required release and bring-up evidence.

Main project files:

- `main_pcb.kicad_pro`
- `main_pcb.kicad_sch`
- `main_pcb.kicad_pcb`

Do not treat lock files, `.kicad_prl`, automatic backups, or Gerber exports as
the only design record. Keep custom library symbols and footprints
inside this directory, and review their pin/pad mapping against primary
datasheets and physical parts before release.

## 3D models

The models of the parts below come from EasyEDA, whose terms do not allow
distributing them, so they are not in this repository. The boards open and can be
manufactured without them; only the 3D view misses these parts.

To get them, install the
[JLCImport](https://github.com/jvanderberg/kicad_jlcimport) plugin in KiCad and
import each part by its LCSC number. The boards look for the `.wrl` files in
`JLCImport.3dshapes/` next to the project file. The import can also rewrite the
symbol and footprint of the part; keep the versions from this repository.

| Model | LCSC number | Board |
|---|---|---|
| `05B20L10P` | C5362168 | main |
| `5001-FPC0520-24R1-00` | C48689028 | main, `fpc_recv_pcb` |
| `GT-USB-7010ASV` | C2988369 | main |
| `PS14` | C2843519 | main |
| `SMD-3225_4P_12_000MHZ_9PF` | C362368 | main |
| `XL-3216HIRC-850` | C965891 | main |

The symbols and footprints in `JLCImport.kicad_sym` and `JLCImport.pretty` were
imported from EasyEDA with the same plugin, except `logo`.
