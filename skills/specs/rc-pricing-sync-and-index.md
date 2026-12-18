# S3 · `rc-pricing-sync-and-index`

**Tier 1** · score 11/12 (recurrence 3, variability 2, risk 3, tooling ready 3) · size M · status: proposed

## Description (front matter)

> Use after any product, price, rate, adjustment, bundle or category change in Revenue Cloud: sync pricing data, check decision-table freshness, rebuild the product discovery index and verify Browse returns products with prices.

## Use when

- Prices empty or stale on quotes
- New products missing from Browse Catalog
- Before a demo (preflight refresh)

## Do not use for

- Changing procedure logic (S2)

## Inputs

- API version
- index mode: FULL or INCREMENTAL
- expected product count / spot-check products

## Operations

1. **Sync pricing**
   - GET /connect/core-pricing/sync/syncData; wait 60-70 s before testing; use a new quote
2. **Decision-table freshness**
   - Compare DecisionTable.LastSyncDate with the last Product2 / PricebookEntry change; refresh via Flow/REST only (40-60 per hour)
3. **Rebuild the index**
   - Try the API first: /connect/pcm/index (configurations GET, append, PUT the full list; deploy; poll snapshots)
   - Fall back to the Setup UI: Rebuild Index, click the "Full Index Rebuild" card text
4. **Verify Browse**
   - POST /connect/cpq/products without pageSize, page with the cursor; every product has prices

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-00-demo-orchestrator/refresh_pricing.py.txt` | sync + decision-table refresh |
| `recipes/rc-00-demo-orchestrator/rebuild_index.py.txt` | index rebuild |
| `recipes/rc-00-demo-orchestrator/preflight.py.txt` | freshness checks (decision tables, index snapshot) |

## Guardrails (known errors and fixes)

- Browse returns "result": []: rebuild the index; the product must be in the default catalog
- Empty prices: sync and set a default PSMO
- "Required fields are missing: [PricebookEntryId]" / missing rate card entries: sync not run
- PUT on index configurations replaces the whole list
- With indexed search, "contains" does not work and sort is by name only

## Verification (read-only)

- Index snapshot ACTIVE and newer than the last catalog change
- DecisionTable.LastSyncDate >= last price change
- Browse spot checks

## Reference material

- `knowledge/rc-k11-product-discovery-indexing`
- `knowledge/rc-k2-pricing-references`

## Recipes that will call it

RC-20, RC-21, RC-22, RC-00 (A2 owner of sync and index)

## Resolved conflict

C4 resolved in main 7e39f05: RC-20 now tries the index-deploy API first and falls back to the UI.

## Proposed package layout

```
skills/rc-pricing-sync-and-index/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
