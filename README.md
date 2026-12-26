# Keepsake

A local family photo curator for Apple silicon Macs. Rust builds a repeatable selection plan. A native SwiftUI app uses Vision to analyze previews, PhotoKit to add existing originals to albums, and Core Graphics to produce print layouts and wallpapers.

## Scope

This is a source build for macOS 27 and Photos 12. It assumes the system library lives at `~/Pictures/Photos Library.photoslibrary` and that two adults and one child already have distinct confirmed names in People & Pets. The sample profile contains synthetic dates and captions. Edit your private copy before running a curation.

Only PhotoKit performs library changes. Keepsake creates ordinary folders and albums, adds references to existing photos, and imports newly rendered JPEGs. Existing favorites, edits, originals and videos stay untouched. PDF copies remain on disk. iCloud Photos can sync album additions and new JPEGs to other devices.

### Compatibility and privacy

Apple's public API does not provide the named associations needed here. The catalog reader copies the local catalog and its current transaction log to a private temporary directory, checks for concurrent changes and opens the copy read-only. It uses version-specific tables and preview paths. An OS update may require adapting the reader. A missing person, mismatched library or insufficient cache stops the scan. Verify the plan after any migration.

Preview analysis runs locally. No external model or telemetry service is required. The private cache includes image feature vectors, face rectangles and quality metrics. The Photos database copy can contain sensitive metadata. Use a private account and encrypted storage. The files are not separately encrypted by Keepsake.

## Build and configure

Install Xcode or matching Command Line Tools with Swift 6, the macOS 27 SDK, and stable Rust with Cargo, rustfmt and Clippy. The first Cargo build fetches the locked Rust dependencies. These commands start in the checkout.

```sh
./test.sh
./build.sh --install
umask 077
state="$HOME/Library/Application Support/Keepsake"
mkdir -p "$state" "$HOME/Pictures/Keepsake"
cp -n example.json "$state/profile.json"
"$HOME/Applications/Keepsake.app/Contents/MacOS/Engine" --setup
```

Setup asks for three exact, confirmed display or full names in the order adult one, adult two, child. It stores the local library and person IDs in `family.json` and refuses to overwrite an existing mapping. If an identity is ambiguous, resolve it in Photos before proceeding. No face matching is trained.

Edit `profile.json` in the private state directory. Set the milestone to the child's birth date and `through` to the last day of the initial highlight window. Adjust every date, title, caption and template filter. The optional boost for existing album membership uses the exact title in `reference_album`. The two adults have mask values 1 and 2, the child has 4. Add values for combinations. A mask of 5 means the first adult and child.

| Rule | Selection |
| --- | --- |
| family | Any configured person |
| exact / include | Exact configured mask / at least that mask |
| portrait / expression | Single detected face, exact mask, with composition or expression criteria |
| monthly | Up to the limit for each calendar month |
| highlights / location | General highlights or geotagged candidates in a date range |
| holiday | December 24–25 or holiday classification within the configured range |

Rules use inclusive dates, a unique `Folder/Album` path and a daily cap. Exact masks concern configured family members only. Other people can still appear. The ranker combines aesthetic, lighting, detail, composition, relationship and milestone signals. It reranks for date and location coverage, suppresses bursts and discounts visually similar scenes. These are suggestions. Named associations can contain errors and smiles are only a weak signal.

Design frames use top-left pixel coordinates. They refer to a curated album and may narrow candidates by date prefix or exact mask. Designs with too few eligible photos are skipped. The renderer requests current edited versions only for selected frames. It fits the full photo when a crop would cut through a detected face. A 300 dpi output tag does not guarantee that each source has sufficient resolution for every print size. Inspect enlargements before printing.

## Operation

Open `~/Applications/Keepsake.app`. Use **Scan** to prepare a plan, then **Check access** for a read-only PhotoKit preflight. macOS requires full Photos access for album management. Inspect the proposed counts and the private plan before choosing **Update albums & editions**. **Review** shows locally available milestone images without a confirmed child association. **Verify** checks the current plan and edition receipts. Moving or renaming a managed collection stops further updates to that path.

The app also accepts these arguments through its main executable.

| Mode | Behavior |
| --- | --- |
| `--plan` | Refresh local metadata and analyze new or changed previews |
| `--check` | Match selections to PhotoKit and calculate missing memberships |
| `--apply` | Apply additions, render editions and import each new JPEG once |
| `--scheduled` | Update known albums only after a successful foreground run, without prompting or requesting originals |
| `--verify` | Recompute the plan, check pending additions and validate outputs |

Run scheduling in the signed-in user's graphical session. Use the installed app executable directly as the launchd program with `--scheduled`. The scheduler configuration belongs to the host. A job that cannot access Photos exits with an error. Rebuilding an ad hoc signed app may require a new Photos grant. To use an existing signing identity, set `SIGN_IDENTITY` when building.

Keep the private application state outside version control. The plan and ledger contain asset and collection identifiers. Back up the state and `~/Pictures/Keepsake` together. The ledger records previously added memberships so that deliberate removals are respected. Changes in selections, sources or layout can create a new edition on a subsequent foreground run. Historical albums are additive and the rule limit applies to a selection, not the lifetime size of the album.

## Tests

`./test.sh` uses synthetic metadata and color blocks. It checks ranking, similarity suppression, profile validation, layout geometry, typography, face-safe framing and stable edition keys. It neither requests Photos permission nor reads a real library.
