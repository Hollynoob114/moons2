# Contributing to MoonS2

Use MoonBit `1.0.0-rc3+59b6157b9` and Node.js 24.19.0 to match [CI](.github/workflows/ci.yml). Native builds require a C compiler and platform SDK. On Windows, use a developer shell with MSVC and the Windows SDK.

## Geometry changes

Keep the library's imports within `moonbitlang/core`. For a bug fix, include a small failing example and the expected result. For geometry near a pole, a face boundary or the date line, give the input coordinates and units. Keep the existing regressions and tolerances. The [reference corpus](scripts/differential/README.md) runs offline. Its generator has separate Python requirements.

Run these checks from the repository root.

```sh
moon check --deny-warn --target all
moon fmt --check
moon build --target all --release
moon test --target wasm-gc --release
moon test --target js --release
moon test --target wasm --release
moon test --target native --release
moon run cmd/main --target wasm-gc
```

Run `moon info` after a public API change and review the generated interface. Keep [README.md](README.md) and [README.mbt.md](README.mbt.md) byte-for-byte identical. The latter contains executable examples. Update [README_ZH.md](README_ZH.md) with the same information and check link capitalization.

## Browser builds

After a library or bridge change, run `sh scripts/build-web.sh` on Unix or `.\scripts\build-web.ps1` on Windows. Commit the resulting changes to both engine files in `web/engine/`. Always regenerate these files from source. The build checks the exports and normalizes numeric literals so the generated JavaScript matches across hosts.

Preserve [NOTICE](NOTICE), [third-party licenses](web/engine/THIRD_PARTY_LICENSES.txt), the [header template](scripts/engine-license-header.txt) and the license header it generates. Check the package contents with `moon package --list`. Keep the exclusions for local tools, browser files, documentation and test scripts in [.moonignore](.moonignore).

For changes to the library, bridge or site, run the browser checks against the rebuilt engines. Both browser suites start their own HTTP servers.

```sh
npm install --no-save playwright@1.65.2
npx --no-install playwright install chromium
node scripts/test-normalize-bridge.mjs
node scripts/check-adaptive-bridge.mjs
node scripts/check-polyline-bridge.mjs
node scripts/check-intersection-bridge.mjs
node scripts/smoke-studio.mjs
node scripts/test-web-suite.mjs
```

## Benchmark results

The index audit script `scripts/audit-adaptive.py` requires Python 3.10 or later. On Unix, use `python3` if `python` is unavailable. Use Node.js 24.19.0 for the index benchmarks. Node.js 24.0 and 24.1 lack `import.meta.main` and skip the command-line entry point in `bench-adaptive.mjs`.

Run `node scripts/bench.mjs` for the browser bridge. For index changes, follow the [index benchmark procedure](docs/M2.5.md). Validate results outside the timed loop and report the target, hardware, toolchain and sample count. Separate construction cost from repeated queries. Write new measurements to a separate file so reviewers can compare them with the archived runs.

## Pull requests

Keep commits focused on a single change. Describe the behavior that changed, the checks you ran and any platforms you could not test. Leave local SDKs, logs and temporary files out of commits.
