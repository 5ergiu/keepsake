# Run and maintain Keepsake

The window and command line share the same workflow. Launch the signed executable in the installed application bundle so Photos can identify the caller.

```sh
app="$HOME/Applications/Keepsake.app/Contents/MacOS/Keepsake"
"$app" --check
"$app" --verify
```

| Mode | Behavior |
| --- | --- |
| `--plan` | Refresh local metadata and analyze new or changed previews |
| `--check` | Match selections to PhotoKit and calculate missing memberships |
| `--apply` | Apply additions, render editions and import each new JPEG once |
| `--scheduled` | Update known albums only after a successful foreground run, without prompting or requesting originals |
| `--verify` | Recompute the plan, check pending additions and validate outputs |

Run scheduling in the signed-in user's graphical session. Use the installed app executable directly as the launchd program with `--scheduled`. The scheduler configuration belongs to the host. A job that cannot access Photos exits with an error. Rebuilding an ad hoc signed app may require a new Photos grant. To use an existing signing identity, set `SIGN_IDENTITY` when building.

Keep the private application state outside version control. The plan and ledger contain asset and collection identifiers. Back up the state and `~/Pictures/Keepsake` together. The ledger records previously added memberships so that deliberate removals are respected. Changes in selections, sources or layout can create a new edition on a subsequent foreground run. Historical albums are additive and the rule limit applies to a selection, not the lifetime size of the album.

## What stays on the Mac

| Location under `~/Library/Application Support/Keepsake` | Purpose |
| --- | --- |
| `family.json`, `profile.json` | Library and person mapping, album rules and design templates |
| `cache/` | Derived image features, face bounds and quality signals |
| `plan.json` | Latest proposed memberships, review candidates and layouts |
| `ledger.json` | Managed collection IDs, additions and edition receipts |
| `status.txt`, `report.txt`, `scheduled.txt` | Progress and run summaries |

Keep this directory private. The first three lines of a successful run report give the date, selection totals and changes. Subsequent lines include private collection names. Use encrypted storage. The files are not separately encrypted by the app.

## Troubleshooting

- **Photos access changed.** Open the installed app and use Check access. If previously denied, check System Settings → Privacy & Security → Photos.
- **A named person or album changed.** Reconcile the mapping in Photos before the next update. Do not remove the ledger to suppress a mismatch.
- **Catalog changed during a scan.** Allow Photos to finish syncing, then retry. An incompatible catalog after a macOS upgrade may require a reader update.
- **A preview or original is unavailable.** Let Photos synchronize. Scheduled updates never turn on network access for image retrieval. An interactive export may need iCloud access and sufficient disk space.
- **An edition fails verification.** Keep the existing file. Check its name, its Photos import and the matching receipt. A verification run does not regenerate missing artwork.
