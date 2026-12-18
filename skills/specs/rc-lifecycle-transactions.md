# S6 · `rc-lifecycle-transactions`

**Tier 1** · score 11/12 (recurrence 3, variability 3, risk 3, tooling ready 2) · size L · status: proposed

## Description (front matter)

> Use when moving a Revenue Cloud deal through its lifecycle: quote → contract → order → activate → assets, then amend, renew or cancel, including renewal-term backfill and date alignment checks.

## Use when

- Storyline and test data that need activated contracts, orders and assets
- Amend / renew / cancel from Apex, flow or REST
- Renewal failures caused by blank asset terms

## Do not use for

- Writing quote lines (S1)
- Never insert Asset, AssetStatePeriod or AssetAction directly

## Inputs

- quote Id (dates taken from the quote)
- asset Ids (top-level), amendment start date, quantity change
- selling model → renewal term and unit

## Operations

1. **Contract and order**
   - createContract from the quote (RenewalTerm2 = 1, RenewalTermUnit = Annual; start = quote start, never in the future)
   - Activate the contract before createOrdersFromQuote
   - Re-date the order to the quote start; invariant Order EffectiveDate = Contract StartDate = Quote StartDate
2. **Activate and assetize**
   - Activate the order; confirm HasLifecycleManagement and AssetContractRelationship rows
3. **Renewal-term backfill**
   - Every lifecycle asset (bundle children and one-time items included) gets RenewalTerm + RenewalTermUnit in the selling model's unit (Annual: 1 / Annual)
4. **Amend / renew / cancel**
   - initiateAmendment / initiateRenewal / initiateCancellation (standard actions or asset REST); Ids as strings; asset Ids as an array of top-level assets
   - amendContractId is optional: pass it only when every asset is linked to that contract (AssetContractRelationship, created when the contract comes from the quote); otherwise omit it
   - Never use place for amend, renew or cancel
   - Renewal quotes always get a new contract
5. **Verify**
   - One Initial Sale AssetAction per asset; amend adds Upsell/Cross-Sell; renew adds Renewal

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-81-arr-sku-insights/seed-history.py.txt` | REST wrappers for place, createOrdersFromQuote, createContract, initiateAmendment, initiateCancellation with retry |
| `recipes/rc-64.1-amend-contract-all-assets/AmendAllAssetsController.cls` | initiateAmendment from Apex + amend-date window |
| `recipes/rc-62-renewal-quote-from-opportunity/RLM_Asset_Default_Renewal_Term.flow-meta.xml` | default-term flow |
| `recipes/rc-60-close-won-create-order/recipe.md` | contract-before-order rules, order alignment |

## Guardrails (known errors and fixes)

- "All assets in a request must have values for RenewalTermUnit and RenewalTerm": backfill every asset
- "Order Start Date can't be earlier than the contract's start date": clear Quote.ContractId, order, then re-link and re-date
- A 36-month contract renewing for 36 months (or 12 years): term set in months; use 1 / Annual
- "Unexpected data type ... expected String": pass Ids with String.valueOf
- "This contract has no active assets to amend": contract not created from the quote (no AssetContractRelationship)
- "Asset <id> doesn't belong to <contract id>": amendContractId passed but not every asset is linked to that contract; omit it or create the contract from the quote
- Max 500 assets per amendment; "no valid amendment date left": renew instead
- "Quote is syncing with uncommitted changes": SyncedQuoteId set by DML; use the sync action
- Ramp rebuild (RC-31 `rebuildGroupRamp`, Dec 18, 2026), all in one call:
-   1. record the segment-only products;
-   2. DeleteSegment, last first;
-   3. ConvertToNonRampedGroup;
-   4. reset segment 1 line dates (one-time lines: start only);
-   5. rebuild with segment 1 as the forced base;
-   6. delete empty groups with DML after the callouts.
-   - **Never reprice between the reset and the rebuild**: it prices Year 1 over the old term.
- Already-ramped quotes: the Build Ramp Schedule button refuses them; only the AI tool with an explicit `replaceExistingRamp` confirm rebuilds.

## Verification (read-only)

- SELECT Status, RenewalTerm2, RenewalTermUnit, StartDate FROM Contract
- Order EffectiveDate vs Contract StartDate vs Quote StartDate
- COUNT of lifecycle assets with blank RenewalTerm = 0

## Reference material

- `knowledge/rc-k9-assets-and-lifecycle`

## Recipes that will call it

RC-60, RC-61, RC-62, RC-63, RC-64, RC-64.1, RC-81 seed, RC-00 storyline

## Neutrality notes

- seed-history.example.json rows must stay fictional

## Resolved conflict

C1 resolved in main 7e39f05 (tested): amendContractId is optional and valid only when every asset is linked to that contract; documented in RC-64, RC-64.1, RC-81 and RC-K9. C2 resolved: RC-61 now uses 1 / Annual.

## Proposed package layout

```
skills/rc-lifecycle-transactions/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
