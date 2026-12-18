# S10 · `rc-usage-product-from-spec`

**Tier 2** · score 8/12 (recurrence 2, variability 3, risk 2, tooling ready 1) · size M · status: proposed

## Description (front matter)

> Use when creating a usage-based (metered) Revenue Cloud product from a spec: unit of measure, usage resource, plan product, grant and policies, rate card entries and tier adjustments.

## Use when

- Metered / allowance / overage demo products

## Do not use for

- Simple recurring products (S9)

## Inputs

- usage spec JSON (resource, UoM, plan product, allowance, tiers)

## Operations

1. **Create the chain**
   - UoM class + unit → usage-definition product → UsageResource (Draft, then Active) → plan product (PSMO before PBE) → ProductUsageResource + policy → grant (renewal, rollover) → RateCardEntry base + tiers + RateAdjustmentByTier
2. **Finish**
   - S3 sync; verify QuoteLineRateCardEntry on a test quote

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-21-usage-based-products/recipe.md` | CLI chain: convert into one spec-driven script |
| `recipes/rc-21-usage-based-products/worked-example.json` | spec example |

## Guardrails (known errors and fixes)

- Derived fields (ProductId, UsageRsrcId, RateCardType, UsageProductId) are rejected on insert
- Zero QuoteLineRateCardEntry rows: sync, PSM effective dates, price book rate card link
- "Cannot have a fractional quantity"

## Verification (read-only)

- ProductUsageResource / ProductUsageGrant / RateCardEntry chain queries

## Reference material

- `knowledge/rc-k16-usage-products-setup`

## Recipes that will call it

RC-21

## Neutrality notes

- Worked example uses neutral DEMO- SKUs

## Proposed package layout

```
skills/rc-usage-product-from-spec/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
