# Nearbind Phase 2

Send Anything and approved Windows screen/keyboard/touchpad control from Android.

Source lives directly in `android/` and `desktop/`. Start with [the complete handover and test instructions](docs/PHASE-2-HANDOVER.md). The dev review is recorded in [DEV-REVIEW.md](docs/DEV-REVIEW.md).

Run `powershell -ExecutionPolicy Bypass -File .\Build-Phase2.ps1` to build. Local packages are in `artifacts/`, which is excluded from Git. Do not publish until the physical-device checklist passes.

Run `node --test desktop/test-*.js` for desktop automated tests. For the optional real-browser test, install `npm install --prefix .work/browser --no-audit --no-fund playwright` and run `node scripts/test-phase2-ui.cjs`.

Only the `phase-2` branch is used for this work. Keep application identity and signing continuity as described in AGENTS.md. Keys and passwords must remain private.
