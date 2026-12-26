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
| `--preview-month` | Check monthly eligibility, proposed stories and additions without changing Photos |
| `--scheduled` | Update managed albums and create eligible automatic stories after a successful foreground run |
| `--enable-alerts` | Open Monthly in the foreground and request macOS alert permission if undecided |
| `--verify` | Recompute the plan, check pending additions and validate outputs |

Run scheduling in the signed-in user's graphical session. Use the installed app executable directly as the launchd program with `--scheduled`. The scheduler configuration belongs to the host. A job that cannot access Photos exits with an error. Rebuilding an ad hoc signed app may require a new Photos grant. To use an existing signing identity, set `SIGN_IDENTITY` when building.

Keep the private application state outside version control. The plan and ledger contain asset and collection identifiers. Back up the state and `~/Pictures/Keepsake` together. The ledger records previously added memberships so that deliberate removals are respected. Changes in selections, sources or layout can create a new edition on a subsequent foreground run. Historical albums are additive and the rule limit applies to a selection, not the lifetime size of the album.

## Monthly updates

The host only schedules the installed app. No external reviewer or second schedule is needed. A foreground scan or the first monthly run initializes discovery at the start of the previous calendar month. The app revisits completed months from that point, so a missed run can catch up. The preview uses the same window as a run today. It can refresh the local cache, plan and pinned titles. It never writes to Photos.

Scheduled runs use PhotoKit to add existing assets. They can create folders and albums for [automatic stories](profile.md#automatic-stories) only. A new manually configured path still requires a foreground update. A conflicting title or a near-identical collection is held for review. Resolve discrepancies in the profile or Photos before trying again. Never remove receipts to force an update.

Open **Monthly** to see the last success or failure. Use **Enable alerts for problems** to request local notifications. A failed or partially skipped run can send a generic alert without album names. If the job never runs, the app can flag an overdue previous report when opened. It cannot send an alert from a process that never started. Preview and foreground commands preserve the last scheduled result.

## What stays on the Mac

| Location under `~/Library/Application Support/Keepsake` | Purpose |
| --- | --- |
| `family.json`, `profile.json` | Library and person mapping, album rules and design templates |
| `cache/` | Derived image features, face bounds and quality signals |
| `plan.json` | Latest proposed memberships, story candidates, review and layouts |
| `stories.json` | First discovery month, stable event keys, pinned paths and naming source |
| `monthly.json` | Latest scheduled outcome, including a failure before Photos access |
| `ledger.json` | Managed collection IDs, additions and edition receipts |
| `status.txt`, `report.txt`, `scheduled.txt` | Progress and run summaries |

Keep this directory private. The first three lines of a successful text report give the date, selection totals and changes. `scheduled.txt` retains the last success if a later attempt fails. Subsequent lines include private collection names. Use encrypted storage. The files are not separately encrypted by the app.

## Troubleshooting

- **Photos access changed.** Open the installed app and use Check access. If previously denied, check System Settings → Privacy & Security → Photos.
- **A named person or album changed.** Reconcile the mapping in Photos before the next update. Do not remove the ledger to suppress a mismatch.
- **Catalog changed during a scan.** Allow Photos to finish syncing, then retry. An incompatible catalog after a macOS upgrade may require a reader update.
- **A preview or original is unavailable.** Let Photos synchronize. Scheduled updates never turn on network access for image retrieval. An interactive export may need iCloud access and sufficient disk space.
- **An edition fails verification.** Keep the existing file. Check its name, its Photos import and the matching receipt. A verification run does not regenerate missing artwork.
