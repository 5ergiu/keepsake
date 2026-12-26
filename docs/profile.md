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
