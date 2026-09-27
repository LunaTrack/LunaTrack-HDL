# Main Board Pre-order Review Record

Updated 2026-09-13. This is the current release checklist; historical review
recommendations are superseded where noted in
[PCB_COMPONENT_AND_SIGNAL_DECISIONS.md](PCB_COMPONENT_AND_SIGNAL_DECISIONS.md).
Record an owner and final evidence for each open item before fabrication/assembly
release. Completed local routing review is not whole-board approval.

**2026-09-14 current delta:** The
[corrected PCB / C3344 review](../eda/analysis/electrolytic_fixed_20260914/REVIEW.md)
closes the preceding electrolytic-polarity and QIO plane-crossing findings.
Current C37/C41/C47 are face/eye-0/eye-1 respectively, all correctly polarized,
47 uF/35 V C3344 with local 1 uF ceramics. Recommendation is to retain this
population for prototype bring-up; exact-part ripple/ESR and combined LN2115
PWM response remain qualification gates. C47's remote placement makes local
eye-1 output measurements particularly important. Current DRC is 4 known D2
cutout errors, 21 silk warnings, 0 unconnected and 0 parity issues; ERC is
0 errors / 134 warnings. This dated note supersedes older capacitor/DRC
population statements in the historical checklist below. See the decision
record for subsequent recovery/BOM changes already reviewed.

| Area | Current status and remaining evidence |
| --- | --- |
| Board strategy | Settled: one all-in-one six-layer board. Standard JLC06161H-3113 option retained; custom stackup rejected on quoted cost. Do not reopen four/eight-layer or split-board design by default. |
| Fast-signal layout | Closed on the final reviewed snapshot: In2.Cu GND under In3.Cu DVP/QIO/USB; data/clock/USB/VSYNC/XCLK stitching addressed. Review later source changes before inheriting this result. |
| DRC | Last reviewed native result: 4 D2 internal-cutout copper-edge errors, 20 intentional silk/text warnings, 0 unconnected, 0 parity issues. Record a narrow fabricator-supported D2 exception and physical cutout fit; no general imported-footprint waiver. |
| ERC and mapping | Full review: 0 native ERC errors, 134 warnings mostly imported pin types plus a wire endpoint. Recheck/resolve or document exceptions on final source. Use AG32 pinout CSV plus board.ve application assignments. |
| Camera | Single 2.8 V module supply and known user pin map recorded; SCCB pull-ups changed to +2V8. Exact module IO/current/timing and flex contact/pin-1/mating evidence remain open. |
| LED intent | Four series XL-3216HIRC-850 per eye, nominal 10 mA/string, on with device. No independent off requirement. Passive path, startup/discharge and optical qualification remain open; face wiring must support per-emitter current assumptions. |
| Capacitors/BOM | Six boost output caps changed to 22 µF nominal but remain 0603 and unqualified. Select bias-effective capacitance, OVP/transient rating and appropriate footprints. Bind all provisional resistors/caps and exact active/package variants. |
| Crystal | CL=9 pF identity/label resolved, two 12 pF loads plausible; startup/ESR/drive/frequency measurement still open. PCLK DNP shunts deliberately removed, not missing required components. |
| Power | Dedicated USB and PC startup/debug budgets, inrush, cable drop, U19 three-camera dropout/thermal budget, L1 enclosure load and LED behavior remain open. The 15 mil camera branch is not the entire 3.3 V feed. |
| Recovery | GPIO28 access agreed but still unrouted at documentation time. Test C5 hardware recovery and both AG32 SWD owners; keep C5 high impedance with external debugger attached. |
| Manufacturing | Bind actual ordered stackup/USB impedance, filled/capped via-in-pad process, finish, land patterns, double-sided assembly, fiducials/tooling, camera/enclosure/U.FL fit. Revalidate lifecycle/stock after MPN lock. |
| Final outputs | Generate and compare final Gerbers, PTH/NPTH drills, BOM/CPL, fabrication and assembly notes to final source. Prior review exports and stitching trial are not production files. |
| Hardware acceptance | Current-limited bring-up, camera timing, sustained transport, rail transient/thermal and optical evidence remain pending. No analyzer score substitutes for measurements. |

## Exact provenance

The last return-path check is
[return_path_final_20260913/REVIEW.md](../eda/analysis/return_path_final_20260913/REVIEW.md),
PCB SHA-256 `a31298936a15066acad571a383bf75a1b6abe73670f2d3f1f9593e4071d7ed0c`.
At documentation time the current PCB hash was
`18edd202cf2aef11ad6af6f626147fd62e4e109cd24ddc061c6f5856b0a32580`; that newer save
was not rerun through the full review by this documentation task. Preserve exact
source hashes, KiCad version, date, reviewers and source commit/dirty-state
information beside the final manufacturing bundle.
