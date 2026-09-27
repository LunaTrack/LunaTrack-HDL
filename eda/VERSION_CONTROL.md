# EDA version control

Track the native main/FPC projects, rules, local symbols/footprints/3D models, library tables, design decisions, review Markdown, analysis scripts and latest closure JSON. FPC libraries resolve through ${KIPRJMOD}/.. so a worktree needs no absolute checkout path.

History trees (including nested Git copies), automatic backups, personal KiCad settings, Gerber/drill exports, schematic PDFs and generated BOM CSVs remain local and ignored. Generate the two BOM CSV inputs before using merge_boms.py; the script is tracked. Do not delete the ignored artifacts as part of staging.

Analysis files omitted from Git are listed with sizes and SHA-256 in analysis_artifacts.json. Review links to those artifacts require the retained local data or regeneration; a clone includes summaries and latest closure metrics, not every historical source snapshot. The existing routing/fabrication verdict is historical evidence, not a new electrical or fabrication review.
