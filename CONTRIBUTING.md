# Working on Keepsake

Use an Apple silicon Mac, Swift 6, the macOS SDK and stable Rust. Work on a branch. Pull requests must pass **macOS build and tests** and resolve open review discussions.

## Repository map

| Path | Responsibility |
| --- | --- |
| `src/` | Rust engine for the catalog snapshot, preview index, selection rules and layout plan |
| `macOS/Analysis/` | Vision helper that accepts local preview requests as JSON lines |
| `macOS/App/` | SwiftUI window, application state and bounded preview loader |
| `macOS/Core/` | Workflow, plan decoding, change receipts, PhotoKit, verification and rendering |
| `macOS/Resources/` | Bundle metadata and permission descriptions |
| `examples/` | Synthetic starter profile |
| `Tests/` | Native integration fixtures, render checks and synthetic gallery |
| `scripts/` | App icon generation, installation and preview tools |

## Local checks

```sh
./test.sh
./build.sh
./scripts/gallery.sh
```

The tests use temporary directories and synthetic data. Rust emits a plan that Swift decodes, renders and verifies. The gallery script produces `.build/gallery.png` without reading a real library. Only the explicit `--install` option replaces the installed app.

Preserve compatibility with existing configurations, edition keys, ledger receipts and the aggregate report header. Keep scheduled runs additive. Never call PhotoKit mutation methods from preview or verification code. Exercise malformed or incomplete inputs as well as successful runs.

Use generated test cases for catalog or identity changes. Keep local library snapshots, names, locations, receipts, screenshots and export files out of patches. When reporting an issue, share the affected command and a minimal reproduction with fictional data.
