# Keepsake

**A family photo curator for Apple silicon Macs.** Turn a camera roll into a few albums worth revisiting, a sequence of prints, or a wallpaper. Keepsake uses Apple Vision on your Mac to compare similar frames and PhotoKit to organize the photographs you already have.

[Getting started](#build-and-configure) · [Collection recipes](docs/profile.md) · [Monthly updates](docs/operations.md) · [Contributing](CONTRIBUTING.md)

![Keepsake’s gallery of travel and seasonal albums with illustrated landscape covers](docs/gallery.png)

*The gallery above uses original illustrations and synthetic album data. No personal photographs are included in this repository.*

## From a library to a selection

1. **Scan.** Read local previews and reuse cached analysis for unchanged images. Vision scores aesthetics and face capture quality. Rust combines those signals with dates, favorites, confirmed People & Pets associations, and location diversity.
2. **Review.** Browse proposed albums by folder, inspect a photograph, and look through milestone images that have no confirmed child association. A scan changes no Photos memberships.
3. **Collect.** Add existing assets to regular albums. One photograph can appear in several stories. The update ledger protects deliberate removals and prevents repeat imports.
4. **Print.** Compose selected images with type, color and whitespace. Export high-quality JPEGs and single-page PDFs for prints, plus portrait JPEGs for wallpapers. Only foreground exports request selected higher-resolution versions.

## A new story each month

Open **Monthly** to see how titles were chosen, preview eligible additions and review the last run. Keepsake looks for family days, trips, holidays, milestones and yearly highlights. [Apple Intelligence](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel) can choose an English title from a shortlist on this Mac. Local rules cover unavailable models and unexpected responses. The saved title and Photos collection identifier keep subsequent updates consistent.

## Before you start

Keepsake currently targets macOS 27 and Photos 12, the system library at `~/Pictures/Photos Library.photoslibrary`, and three named People & Pets entries for two adults and a child. It is a source build configured with a local JSON profile.

PhotoKit handles all library changes. Keepsake never writes to the Photos database, edits originals, removes album memberships or deletes media. iCloud Photos can sync new albums and imported designs to your devices.

**Compatibility matters.** Named associations and cached previews depend on version-specific Photos internals. The reader works from a temporary, read-only snapshot of the catalog and its transaction log. A macOS upgrade can change that format. Review the plan before applying changes after a migration.

## Build and configure

Install Xcode or Command Line Tools with Swift 6 and the macOS 27 SDK, plus stable Rust with Cargo, rustfmt and Clippy. Run these commands from the checkout.

```sh
./test.sh
./build.sh --install
```

For a first installation, create private settings and map three **confirmed** names in order. Setup refuses to overwrite an existing mapping.

```sh
umask 077
state="$HOME/Library/Application Support/Keepsake"
mkdir -p "$state" "$HOME/Pictures/Keepsake"
cp -n examples/profile.json "$state/profile.json"
"$HOME/Applications/Keepsake.app/Contents/MacOS/Engine" --setup
```

Edit your private copy of [the profile](docs/profile.md). Replace the example dates, captions and album rules. Open `~/Applications/Keepsake.app`, choose **Scan**, then **Check access** for a read-only PhotoKit preflight. macOS requires full Photos access for album management. Inspect the proposed selections before updating. Use **Verify** to check the results.

Upgrading an existing installation? Keep your current settings and ledger. Run `./build.sh --install` after quitting Keepsake, then check Photos access again. The installer preserves the previous bundle.

## Automation and privacy

The `--scheduled` command adds missing selections to managed albums and can create new folders and albums for qualifying automatic stories. It cannot request permission, fetch originals or create new artwork. Set `"automatic_stories": false` in your private profile to keep scheduled updates limited to configured managed albums. See [operations and recovery](docs/operations.md) for all commands, local files and troubleshooting.

Analysis uses no external model or telemetry service. Your private catalog, cache, reports and exports stay outside the source tree. Keep them out of bug reports and public commits.
