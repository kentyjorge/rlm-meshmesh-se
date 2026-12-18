# S12 · `rc-demo-data-seed`

**Tier 2** · score 9/12 (recurrence 3, variability 3, risk 1, tooling ready 2) · size M · status: proposed

## Description (front matter)

> Use when loading demo records into an org: accounts, contacts and opportunities from a seed file, or backdated lifecycle history (quotes, orders, contracts, amendments) for analytics demos.

## Use when

- Fresh demo org
- Dashboards that need history

## Do not use for

- Catalog data (S9)

## Inputs

- seed JSON
- flags: dry-run, no-custom, force
- date shift

## Operations

1. **Tree load**
   - composite/tree in batches of 200; drop unknown fields and picklist values; ISO state/country codes; relative dates; duplicate retry; write load-result.json for rollback
2. **Lifecycle history**
   - Idempotent state file; per customer: place quote → order → activate → contract → amend/cancel; retry with backoff
3. **Rollback**
   - Delete created Ids in reverse order with Database.delete(ids,false)

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-01-demo-seed-data/load_seed.py.txt` | tree loader with unwrap() |
| `recipes/rc-81-arr-sku-insights/seed-history.py.txt` | lifecycle seeder |
| `recipes/rc-82-billing-finance-cockpit/seed_billing.py.txt` | date shifting (shift_text) |

## Guardrails (known errors and fixes)

- "BATCH FAILED" although records were created: unwrap {statusCode, headers, body}
- INVALID_OR_NULL_FOR_RESTRICTED_PICKLIST on State/Country: use ISO codes
- DUPLICATES_DETECTED: drop and retry
- Account currency without price book entries: "Could not find product with ID"
- Never run customers in parallel

## Verification (read-only)

- Created counts vs seed; dry run reports no updates needed

## Reference material

- `recipes/rc-01-demo-seed-data/recipe.md`

## Recipes that will call it

RC-01, RC-81, RC-82

## Neutrality notes

- Seed data stays fictional

## Proposed package layout

```
skills/rc-demo-data-seed/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
