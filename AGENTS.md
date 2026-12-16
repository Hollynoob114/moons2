# MoonS2 Agent & Contributor Guide

## Toolchain & Zero-Dependency Rule
- **Pinned MoonBit**: `1.0.0-rc1+3c0520448` (enforced by `.github/workflows/ci.yml`).
- **Node.js**: v24+ for `scripts/bench.mjs` and `scripts/smoke-studio.mjs`.
- **Dependencies**: Pure MoonBit only (`moonbitlang/core/*`); do not add external MoonBit packages.
- **Targets**: Keep `wasm-gc` (preferred), `js`, `wasm`, and `native` building and passing without warnings.

## Non-Negotiable CI & License Guardrails
- **README parity**: `README.md` and `README.mbt.md` must stay byte-for-byte identical; update `README_ZH.md` alongside them and keep all relative links/assets case-exact.
- **Upstream notices**: Never weaken or remove license attributions in `NOTICE`, `web/engine/THIRD_PARTY_LICENSES.txt`, `scripts/engine-license-header.txt`, or the header of `web/engine/moons2.js`.
- **Web engine builds**: Whenever library or `bridge/` code changes, rebuild artifacts via `.\scripts\build-web.ps1` (Windows) or `sh scripts/build-web.sh` (Unix). Never hand-edit `web/engine/moons2.js` or `web/engine/moons2.wasm`.
- **Test baseline**: Never delete or weaken existing tests (65 passing tests as of M1 `54c5451`).
- **Packaging**: `.moonignore` excludes `AGENTS.md`, `web/`, `docs/`, and `scripts/` from `mooncakes.io` packages—keep it intact.

## Required Verification Before Committing
1. `moon check --deny-warn --target all`
2. `moon fmt --check`
3. `moon test --target wasm-gc --release`
4. `moon test --target js --release`
5. `moon test --target wasm --release` (plus `--target native --release` when MSVC/C compiler is available)
6. `moon run cmd/main --target wasm-gc`
7. If source/bridge/web changed: `.\scripts\build-web.ps1` and `node scripts/smoke-studio.mjs` (falls back to installed Chrome/Edge if Playwright Chromium is absent)
8. If benchmarks changed: `node scripts/bench.mjs` (report measured numbers only; verify output correctness outside timed loops)

## Git & Delivery Workflow
- Use focused, atomic commits (`feat(...)`, `fix(...)`, `test(...)`, `build(...)`, `docs(...)`).
- Do **not** run `git push` unless explicitly requested by the user.
- Keep the working tree clean; never leave temporary SDKs, logs, or scratch files inside the repo.
