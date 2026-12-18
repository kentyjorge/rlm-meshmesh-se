# Usage Products: Creating and Setting Up in Revenue Cloud

Reference for MeshMesh. Covers the design-time setup of usage-based (metered) products: the meters, how products bind to them, grants, policies and rates, and how to activate it all. Baseline is Release 264 (API v68.0); differences from 262 are called out.
This comes after the base product work in [product-creation-order-of-operations.md](../rc-k15-product-creation-order/product-creation-order-of-operations.md). A usage product is a normal `Product2` with a selling model and pricebook entry, plus the objects below.
Runtime consumption (recording usage, rating, drawdown) is only summarized at the end. The procedure is covered separately (usage consumption).

## Concepts

| Object | What it is |
|---|---|
| `UnitOfMeasureClass`, `UnitOfMeasure` | Units a meter counts in (minutes, TB, tokens) and units a rate is denominated in (USD, GBP, TOKEN-UOM) |
| `UsageResourceBillingPolicy` | The accumulation policy (daily or monthly, total or peak). It is the object behind `UsageAggregationPolicyId`; there is no SObject named `UsageAggregationPolicy` |
| `UsageResource` | The meter. `Code` is unique. `Category` is Usage, Token or Currency. `TokenResourceId` is a self-reference to a token resource |
| `ProductUsageResource` (PUR) | Binds a product to a meter |
| `ProductUsageResourcePolicy` (PURP) | Per-PUR rating frequency, accumulation, commitment and overage policy |
| `ProductUsageGrant` (PUG) | Included allowance (or commitment amount) per PUR, with renewal and rollover policies |
| `RatingFrequencyPolicy`, `UsageOveragePolicy`, `UsageCommitmentPolicy`, `UsageGrantRenewalPolicy`, `UsageGrantRolloverPolicy` | The policy records a PURP or PUG points at |
| `RateCard`, `RateCardEntry` (RCE), `RateAdjustmentByTier` (RABT) | What a unit of usage costs. Base cards hold a flat `Rate`. Tier cards hold empty-`Rate` entries with tier bands on RABT |
| Usage-definition product | A `Product2` (for example `QB-CPU-BLNG`) named as `UsageDefinitionProduct` on a meter or grant. It is not sold |

## Usage model types

`Product2.UsageModelType` is a restricted picklist. Set it on the product before PURs, PURPs or PUGs reference it.

| Type | Role | PURP allowed | Grant | Notes |
|---|---|---|---|---|
| `Anchor` | The metered product. Usage is recorded against it | Yes. Requires `RatingFrequencyPolicyId`. Only an Anchor may carry a `UsageOveragePolicy` | Optional included allowance | A token anchor needs its token PUR active first |
| `Pack` | Add-on that tops up an anchor's allowance | **No.** Platform rejects it | Yes (the top-up quantity) | The policy lives on the anchor that consumes the resource |
| `Commit` | Token commitment. Discounts the anchor's rate | Commitment policy only | Yes (the committed amount) | Carries no allowance of its own |
| `CommitmentQuantity` | Quantity commitment (for example CPU minutes, storage) | Commitment policy only | Yes | See the entitlement gotcha below |
| `CommitmentSpend` | Monetary commitment against a Currency-category resource | Commitment policy only | Yes | Needs its Currency PUR active before its Usage PURs |

Commit and Pack are opposites. A commit discounts a rate and brings no allowance. A pack adds allowance and carries no commitment policy.

## Order of operations

Parents before children. In the repo this is the `qb-pcm` plan, then `qb-rating`, then `qb-rates`, then activation.

| # | Step | Objects | Depends on |
|---|---|---|---|
| 1 | Units | `UnitOfMeasureClass`, then `UnitOfMeasure`. Include one `CURRENCY`-class unit per currency you will rate in | - |
| 2 | Accumulation policies | `UsageResourceBillingPolicy` | - |
| 3 | Meters | `UsageResource`. Load token resources before the resources that point at them through `TokenResourceId` | 1, 2, usage-definition product |
| 4 | Products | `Product2` with `UsageModelType`, plus the usage-definition products. Normal PCM steps follow: selling model option, catalog, category | PCM doc |
| 5 | Policies | `UsageGrantRenewalPolicy`, `UsageGrantRolloverPolicy`, `UsageOveragePolicy`, `UsageCommitmentPolicy`, `RatingFrequencyPolicy` (required `Name`), `UsagePrdGrantBindingPolicy` | 4 |
| 6 | PUR | `ProductUsageResource`, one row per product and meter | 3, 4 |
| 7 | PURP | `ProductUsageResourcePolicy` | 5, 6 |
| 8 | PUG | `ProductUsageGrant` | 5, 6 |
| 9 | Pricing | `PricebookEntry` per product and selling model | 4 |
| 10 | Rates | `RateCard`, `PriceBookRateCard`, `RateCardEntry` (Draft), then `RateAdjustmentByTier` while the parent RCE is still Draft | 3, 6, 9 |
| 11 | Activate | `UnitOfMeasureClass` and `UsageResource`, then token PURs, then other PURs, then PUGs, then `RateCardEntry` | 1 to 10 |
| 12 | Refresh | Decision tables and the search index | 11 |

## Minimum path for one anchor product

1. Create the unit class and unit (for example `DATAVOL` and `GB`), plus a currency unit such as `USD`.
2. Create a `UsageResourceBillingPolicy` whose accumulation period is shorter than the rating period (for example `dailytotal`).
3. Create the usage-definition product, then the `UsageResource` with `Category = Usage`, the unit class, the default unit and the definition product.
4. Create the sellable `Product2` with `UsageModelType = Anchor`, then its selling model option, category link and pricebook entry.
5. Create a `RatingFrequencyPolicy` (`Name` and `RatingPeriod`, for example Monthly) and a `UsageOveragePolicy`.
6. Create the PUR (product plus meter), then the PURP with `RatingFrequencyPolicyId`, the accumulation policy and the overage policy.
7. Optionally create a PUG for an included allowance, with renewal and rollover policies.
8. Create a Base `RateCard`, its `PriceBookRateCard` link, and a Draft `RateCardEntry` with `Rate`, `RateUnitOfMeasure`, the product, the meter and a selling model that matches the product's pricebook entry.
9. Activate in order: unit class and meter, PUR, PUG, then `RateCardEntry`.
10. Refresh the rating decision tables.

## Add-on patterns

### Token-backed anchor

A token anchor (`QB-DB-TOKEN` in the QuantumBit data) holds a Token-category PUR on `QB-TOKEN` plus Usage PURs on dedicated `-TKN` resources (`UR-CPUTIME-TKN`, `UR-DATASTORAGE-TKN`). Base rate entries for the usage resources are denominated in `TOKEN-UOM`. The token resource itself is rated in money.
Products with `UsageModelType = Anchor` need the token PUR active before their non-token PURs can activate.

### Pack

1. Create the pack product with `UsageModelType = Pack`.
2. Give it a PUR and a PUG for the top-up quantity. Give it **no** PURP.
3. Put the rating and accumulation policy on the anchor product that consumes the same resource.
4. Base rate card entries can exist on the pack's product (QuantumBit's throughput pack has one).

### Commitment

1. Create the commit product with the right type and a PUR on the resources it discounts. Those must be resources the anchor actually consumes, because a discount on a resource no anchor holds never matches.
2. Give the PURP **only** `UsageCommitmentPolicyId`.
3. Add a PUG for the committed amount.
4. Put the discount on Tier rate card entries and `RateAdjustmentByTier` rows. For token commitments the discount sits on the Usage-category resources, and the Token-category resource is held neutral at 0 percent.
5. Selling it takes three steps: sell the anchor, sell the commitment, then link them with a `UsageCmtAssetRelatedObj` row (`AssetId` is the commitment asset, `RelatedObjectId` is the anchor). Without the link the commitment does nothing.
6. `UsageCommitmentPolicy.CommitmentRate` decides overage pricing: `Lowest Commitment Rate` keeps the discount past the commitment, `Bounded Object Rate` reverts to the anchor rate. It is a global design-time switch that no runtime record snapshots.

## Rates and multicurrency

- **Base** cards: `Rate`, `RateUnitOfMeasure` and `RateNegotiation` sit on the RCE.
- **Tier** cards: the RCE has an empty `Rate`. Bands go on RABT (`AdjustmentType` Override or Percentage, `LowerBound`, `UpperBound`). Bounds are consumption quantities, never money. This is `RateAdjustmentByTier`, not `PriceAdjustmentTier`, which belongs to price adjustment schedules.
- **Currency**: no rate object has a `CurrencyIsoCode`. The rate's `RateUnitOfMeasure` (a `CURRENCY`-class unit) is the currency. A GBP quote rates only if a GBP-denominated RCE exists. Token-denominated entries are single-currency.
- **Selling model**: `RateCardEntry.ProductSellingModelId` must be the same selling model as the product's Standard `PricebookEntry`.
- **Effective dates**: `EffectiveFrom` must fall before the day you will quote or sell.
- `UsageResourceId` on an RCE is required, and the rating procedures key on it. An entry with a blank resource is never selected.

## Known gotchas

- **Commitment PURP shape.** For `Commit`, `CommitmentQuantity` and `CommitmentSpend` products, setting `RatingFrequencyPolicyId` or `UsageAggregationPolicyId` fails with "This field must be empty when the product associated with the product usage resource is one of the commitment usage model types". Commit-only is the only legal shape.
- **Pack PURP.** Inserting one fails with "We can't save the pack usage model type record. Change the product usage model type from Pack to another valid option and try again."
- **Overage policy.** Only an Anchor's PURP may carry `UsageOveragePolicyId`. Packs and commits are rejected.
- **Period ordering.** Billing must be at least rating, and rating must be strictly longer than accumulation. Monthly rating with monthly accumulation fails the Create Empty Summaries batch with "Specify values for the Billing Period, Rating Period and Usage Accumulation Period parameters in descending order", which blocks the whole pipeline. The repo binds every QuantumBit meter to a daily accumulation policy.
- **`RatingFrequencyPolicy.Name`** is required. Without it the insert fails and Anchor PURPs then fail with "Complete this field when the product... is of Anchor usage model type".
- **`TokenResourceId` auto-population.** The platform fills it on PURs whose meter has a token association. Activating then fails with "TokenResourceId can't be edited when the PUR is Active". The workaround is a single update that sets `TokenResourceId = null` and `Status = 'Active'`, and it only works when the field changes from non-null to null. `activateRatingRecords.apex` pre-populates it for that reason.
- **Activation order.** Token PURs, then other PURs, then PUGs. A Currency PUR must be active before the Usage PURs of a `CommitmentSpend` product.
- **One tier per token resource.** A `Category = Token` resource accepts only one `RateAdjustmentByTier` row.
- **Draft entries.** A Draft `RateCardEntry` is invisible to rating. RABT must be inserted while its parent RCE is still Draft, so load both in one pass and activate afterward.
- **Rates need a decision table refresh.** Loading rates does not refresh the rate decision tables. After an ad hoc reload, run `refresh_dt_rating` and `refresh_dt_rating_discovery`, or rating keeps using the old rates with no error.
- **Reloading into a live org.** `qb-rating` and `qb-rates` use `Insert` plus `deleteOldData`, which cannot clear design-time records that live entitlements reference. For an org with usage assets, load a new product surgically instead. Reload rates only after resetting the accounts, or Draft duplicates appear next to the Active entries.
- **264 removals.** `UsageResource.UsageResourceBillingPolicyId` is gone, so the accumulation policy is named only on the PURP. `RatingFrequencyPolicy.ProductId` and `.UsageResourceId` are gone.
- **Commitment entitlements.** On a live check (2026-07-24, `pr308`), `CommitmentQuantity` and `CommitmentSpend` assets never left `PENDING` entitlement status, with no error. Only the token `Commit` products were demonstrable end to end at that time.
- **SFDMU.** PUR, PURP and PUG are shipped as `Insert` plus `deleteOldData` (a pre-5.6.4 workaround). Do not change them to or from `Upsert` without the approval the repo's contributor guidelines require.

## Repo tooling

| Need | Command |
|---|---|
| Load meters, PURs, PURPs, PUGs | `cci task run insert_qb_rating_data` (plan `datasets/sfdmu/qb/en-US/qb-rating`) |
| Load rate cards, entries, tiers | `cci task run insert_qb_rates_data` (plan `datasets/sfdmu/qb/en-US/qb-rates`) |
| Activate PURs and PUGs | `cci task run activate_rating_records` (`scripts/apex/activateRatingRecords.apex`) |
| Activate rate entries | `cci task run activate_rates` (`scripts/apex/activateRateCardEntries.apex`) |
| Refresh rate decision tables | `cci task run refresh_dt_rating` and `refresh_dt_rating_discovery` |
| Whole sequence | `cci flow run prepare_rating` |
| Tear down | `cci task run delete_qb_rates_data`, then `delete_qb_rating_data` (rates first, because they reference PURs) |
| Add currencies to rates | `python scripts/expand_currency_rates_data.py --apply` |

Some of these tasks take no `--org` flag and run against the CCI default org. Set the default first.
For a customer demo (not QuantumBit), the `customer-template-rating` and `customer-template-rates` plans follow the same order.

## Verification queries

Run each as SOQL against the target org:
- `SELECT Product.StockKeepingUnit, UsageResource.Code, Status FROM ProductUsageResource`
- `SELECT ProductUsageResource.Product.StockKeepingUnit, RatingFrequencyPolicy.RatingPeriod, UsageCommitmentPolicyId FROM ProductUsageResourcePolicy`
- `SELECT ProductUsageResource.Product.StockKeepingUnit, Status FROM ProductUsageGrant`
- `SELECT Product.StockKeepingUnit, UsageResource.Code, RateCard.Name, Status FROM RateCardEntry`
- `SELECT StockKeepingUnit, UsageModelType FROM Product2 WHERE UsageModelType != null`

Offline: `python tests/test_qb_multicurrency_data.py`. Design and runtime audit: `python scripts/qb_usage.py audit --org <alias>`.

## After setup: consumption

The order is build asset, record usage, orchestrate, once per period. Record usage into a past period and against the anchor, never the commitment. A closed period never reopens. Details: and `docs/guides/usage-consumption-runbook.md`.

## Not verified here

- This doc was compiled from the repo's plan READMEs, the usage data-model domain doc and tooling notes. Nothing was run against an org.
- Field-level required rules beyond those quoted (use `sf sobject describe`).
- Whether the `qb_usage.py audit` option set matches the example. Check `--help`.
- The commitment `PENDING` finding is from one 2026-07-24 org and may have changed on a later 264 build.
- The `ProductSellingModelId` lookups on PUG and PURP (new in 260) are not covered, because the shipped plans do not load them.

## Sources

`datasets/sfdmu/qb/en-US/qb-rating/README.md` and `qb-rates/README.md`, `cumulusci.yml` (task names), and the sibling doc `product-creation-order-of-operations.md`.

Source: adapted from Salesforce Revenue Cloud Base Foundations (bgaldino/rlm-base-dev, Apache 2.0): its advanced-approvals, product catalog and load-order (qb-pcm), and usage-setup material, Release 264. Paraphrased; see NOTICE.
