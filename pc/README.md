# Windows Receiver and Preview

`crates/facial-protocol` is a dependency-free Rust implementation of shared record/control validation and is testable before the board exists. The eventual Windows 11 application will use this core from a Tauri backend with a strict TypeScript UI.

Hardware UDP discovery, preview, recording, and C5 integration are intentionally deferred until the board exists.
