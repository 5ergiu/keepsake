# Configure a collection

Start with the [example profile](../examples/profile.json) in a private directory. Keepsake reads `~/Library/Application Support/Keepsake/profile.json` on every scan. The three roles correspond to the identities pinned during setup. Editing a caption never changes those associations.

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

## Add a rule

This rule selects at most two photographs per day and up to twelve over the whole period. Both adults must appear. Other people may appear too.

```json
{
  "path": "Stories/Summer evenings",
  "kind": "include",
  "people": 3,
  "start": "2011-06-01",
  "end": "2011-08-31",
  "per_day": 2,
  "limit": 12
}
```

Append the rule to `rules`, scan and inspect the new album before applying. Use a foreground update to create a new destination. Monthly runs can then add selections to it. Removing a rule from the profile stops future additions to that album. It preserves all existing memberships.

## Automatic stories

The optional top-level `automatic_stories` setting defaults to `true`. Setting it to `false` stops discovery and updates for automatic stories while preserving existing albums, names and receipts. The configured rules still run.

Only eligible photographs with at least one configured family association contribute. The engine applies the usual burst and similarity filters. It considers the following collections in completed calendar months.

- Child milestones at one, three, six and nine months and each birthday use confirmed associations within three days of the anniversary in that month. Shorter months use their last day.
- Christmas uses December 24–25. Existing matching holiday rules take priority.
- One trip per month requires a frequently photographed area on at least ten different days and a cluster of at least five distinct selections over twenty minutes, more than about 80 km away. Locations are approximate. No coordinates are sent to Maps and no city names are inferred.
- One additional family day per month needs at least six candidates, five distinct selections over thirty minutes and a favorite or a frame with multiple configured people.
- Yearly highlights require at least three represented months. An existing highlight rule for that year takes priority.

A matching rule category with a single folder supplies the folder name. Otherwise Keepsake uses Travels, Through the Years, Milestones, Holidays or Family Stories. The on-device model receives an event category, count, two yes/no cues for smiles and family members together, and allowed titles. It receives no photos, identifiers, coordinates or personal names. Only an exact title match is accepted. The app adds the date and saves the result. If the model becomes available later, it can choose titles for new stories. Earlier titles remain fixed.

Automatic titles are checked across regular Photos albums. A matching title or an overlap of at least 80% of the larger selection prevents automatic creation. A changed winning day or trip start within the same month cannot repurpose a saved title. Changing the profile never renames or removes existing Photos items.
