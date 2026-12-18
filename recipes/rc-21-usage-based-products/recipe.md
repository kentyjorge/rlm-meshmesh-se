# Usage-Based (Metered) Product in Revenue Cloud: Plan + Allowance + Tiered Overage

## Overview
Creates a metered subscription product in Revenue Cloud (Revenue Lifecycle Management). The customer pays a fixed monthly plan fee that acts as the minimum, gets an included monthly allowance of a usage resource, and is rated per unit for usage, using volume tiers. Usage is summed and rated monthly. Unused allowance rolls over and the allowance refreshes each month.

Worked example (from the source demo, a managed-print provider):

| Item | Example value |
|---|---|
| Sellable plan | "Black & White Cost-Per-Copy Plan", Term Monthly, $30/month |
| Usage resource | "Black & White Copies", counted in copies |
| Allowance | 4,000 copies per month, refreshes monthly, rolls over |
| Base rate | $0.008 per copy |
| Tiers | 1–2,000 → $0.008 · 2,001–5,000 → $0.010 · 5,001–10,000 → $0.012 |

Everything is created as **data records** (no metadata deploy). Create records strictly in the order below, because each step needs the Ids from earlier steps. Record every Id you create in a scratch file (e.g. `ids.json`).

## Prerequisites

### Required Connections
- Salesforce org (salesforce-core connection) with System Administrator access and Revenue Cloud / Revenue Lifecycle Management with Usage Management enabled. Alias below: `{{ORG_ALIAS}}`.

### Other Requirements
- Standard price book Id → `{{PRICEBOOK_ID}}`: `SELECT Id FROM Pricebook2 WHERE IsStandard = true`.
- A **Term Monthly** ProductSellingModel (SellingModelType = TermDefined, PricingTerm 1, PricingTermUnit Months) → `{{PSM_TERM_MONTHLY_ID}}`.
- Base and Tier rate cards linked to the price book. Most RLM orgs ship them, so check first:
  `SELECT Id, Name, Type FROM RateCard` and `SELECT RateCardId, RateCardType FROM PriceBookRateCard WHERE PriceBookId = '{{PRICEBOOK_ID}}'`.
- The standard currency unit: `SELECT Id FROM UnitOfMeasure WHERE UnitCode = 'USD'` (class Code `CURRENCY`) → `{{UOM_CURRENCY_ID}}`.
- Default policies, if present (RLM orgs usually ship them), to reuse:
  - `SELECT Id, Name, RatingPeriod FROM RatingFrequencyPolicy`: want Monthly → `{{RATING_POLICY_ID}}`.
  - `SELECT Id, Name, OverageChargeable FROM UsageOveragePolicy`: want Yes → `{{OVERAGE_POLICY_ID}}`.
  - `SELECT Id, Name, Code, UsageAccumulationMethod, UsageAccumulationPeriod FROM UsageResourceBillingPolicy`: want Sum / Monthly → `{{AGGREGATION_POLICY_ID}}`.
- Values to collect from the user (or use the worked example):
  - Plan name/SKU `{{PLAN_NAME}}`/`{{PLAN_SKU}}` and monthly fee `{{PLAN_MONTHLY_FEE}}`.
  - Resource name/code `{{RESOURCE_NAME}}`/`{{RESOURCE_CODE}}`.
  - Allowance `{{ALLOWANCE_QTY}}`, base rate `{{BASE_RATE}}`, and the tier table.
  - Product category `{{CATEGORY_ID}}`.
- Use the **metadata** skill for general command patterns and the **salesforce-browser** skill only for optional UI checks.

All commands are `sf data create record --sobject <Object> --values "<Field=Value ...>" --target-org {{ORG_ALIAS}} --json`. Take the new Id from `.result.id`. Query before creating anything, so you reuse existing records rather than duplicating them.

## Steps

### Step 1: Unit of measure for the usage resource
Reuse an existing count class if present: `SELECT Id, Name, Code, Type, BaseUnitOfMeasureId FROM UnitOfMeasureClass WHERE Type = 'Usage'`. Otherwise create a class plus a base unit, then link the base unit back to the class:
```bash
sf data create record --sobject UnitOfMeasureClass --values "Name='Quantity' Code='QTY01' Type='Usage' Status='Draft' Description='Discrete counts (meters)'" --target-org {{ORG_ALIAS}} --json      # -> UOM_CLASS_ID
sf data create record --sobject UnitOfMeasure --values "Name='Count' UnitCode='COUNT' UnitOfMeasureClassId={{UOM_CLASS_ID}} ConversionFactor=1 Sequence=1 Status='Active'" --target-org {{ORG_ALIAS}} --json   # -> UOM_ID
# optional bigger unit: Name='Thousand' UnitCode='THOU' ConversionFactor=1000 Sequence=2
sf data update record --sobject UnitOfMeasureClass --record-id {{UOM_CLASS_ID}} --values "BaseUnitOfMeasureId={{UOM_ID}} DefaultUnitOfMeasureId={{UOM_ID}} Status='Active'" --target-org {{ORG_ALIAS}} --json
```
Do not use a "Case"-type class for meters. Keep usage counts in a dedicated Usage class.

### Step 2: Usage-definition product (not sold)
This product defines the meter. Customers never buy it directly.
```bash
sf data create record --sobject Product2 --values "Name='{{RESOURCE_NAME}} Usage Definition' ProductCode='{{RESOURCE_CODE}}-DEF' StockKeepingUnit='{{RESOURCE_CODE}}-DEF' IsActive=true ConfigureDuringSale='NotAllowed' IsSoldOnlyWithOtherProds=true Description='Usage definition for {{RESOURCE_NAME}}. Not sold in the catalog.'" --target-org {{ORG_ALIAS}} --json   # -> DEF_PRODUCT_ID
```
Do not add it to a catalog category, and do not give it a price book entry.

### Step 3: Usage resource (the meter)
```bash
sf data create record --sobject UsageResource --values "Name='{{RESOURCE_NAME}}' Code='{{RESOURCE_CODE}}' Category='Usage' Status='Draft' Description='{{RESOURCE_NAME}} count. Rated on monthly total.' UnitOfMeasureClassId={{UOM_CLASS_ID}} DefaultUnitOfMeasureId={{UOM_ID}} UsageDefinitionProductId={{DEF_PRODUCT_ID}}" --target-org {{ORG_ALIAS}} --json   # -> USAGE_RESOURCE_ID
sf data update record --sobject UsageResource --record-id {{USAGE_RESOURCE_ID}} --values "Status='Active'" --target-org {{ORG_ALIAS}} --json
```

### Step 4: Sellable plan product with the monthly minimum fee
`UsageModelType='Anchor'` makes the plan the anchor that carries the allowance and usage rates.
```bash
sf data create record --sobject Product2 --values "Name='{{PLAN_NAME}}' ProductCode='{{PLAN_SKU}}' StockKeepingUnit='{{PLAN_SKU}}' IsActive=true IsAssetizable=true ConfigureDuringSale='Allowed' UsageModelType='Anchor' Family='Usage Plans' Description='{{PLAN_NAME}} with a {{PLAN_MONTHLY_FEE}} monthly minimum. Per-unit usage is rated on top.'" --target-org {{ORG_ALIAS}} --json   # -> PLAN_PRODUCT_ID
sf data create record --sobject ProductSellingModelOption --values "Product2Id={{PLAN_PRODUCT_ID}} ProductSellingModelId={{PSM_TERM_MONTHLY_ID}} IsDefault=true" --target-org {{ORG_ALIAS}} --json
sf data create record --sobject PricebookEntry --values "Pricebook2Id={{PRICEBOOK_ID}} Product2Id={{PLAN_PRODUCT_ID}} ProductSellingModelId={{PSM_TERM_MONTHLY_ID}} UnitPrice={{PLAN_MONTHLY_FEE}} IsActive=true" --target-org {{ORG_ALIAS}} --json
sf data create record --sobject ProductCategoryProduct --values "ProductCategoryId={{CATEGORY_ID}} ProductId={{PLAN_PRODUCT_ID}}" --target-org {{ORG_ALIAS}} --json
```
Create the selling model option **before** the price book entry. The plan can also be a component of a bundle; in the source demo it sits inside a printer bundle.

### Step 5: Link the meter to the plan, and set its policies
```bash
sf data create record --sobject ProductUsageResource --values "ProductId={{PLAN_PRODUCT_ID}} UsageResourceId={{USAGE_RESOURCE_ID}} Status='Active' EffectiveStartDate=2026-01-01T00:00:00.000Z" --target-org {{ORG_ALIAS}} --json   # -> PUR_ID
sf data create record --sobject ProductUsageResourcePolicy --values "ProductUsageResourceId={{PUR_ID}} ProductSellingModelId={{PSM_TERM_MONTHLY_ID}} RatingFrequencyPolicyId={{RATING_POLICY_ID}} UsageAggregationPolicyId={{AGGREGATION_POLICY_ID}} UsageOveragePolicyId={{OVERAGE_POLICY_ID}}" --target-org {{ORG_ALIAS}} --json
```
If the default policies don't exist, create them first:
```bash
sf data create record --sobject RatingFrequencyPolicy --values "Name='Monthly Rating Frequency' RatingPeriod='Monthly'" --target-org {{ORG_ALIAS}} --json
sf data create record --sobject UsageResourceBillingPolicy --values "Name='Monthly Total' Code='monthlytotal' UsageAccumulationMethod='Sum' UsageAccumulationPeriod='Monthly' Status='Active'" --target-org {{ORG_ALIAS}} --json
sf data create record --sobject UsageOveragePolicy --values "Name='Default Usage Overage Policy' OverageChargeable='Yes'" --target-org {{ORG_ALIAS}} --json
```
Set the EffectiveStartDate on or before the earliest quote start date you will test.

### Step 6: Included monthly allowance (grant), with renewal and rollover
```bash
sf data create record --sobject UsageGrantRenewalPolicy --values "Name='{{RESOURCE_NAME}} Refresh Policy' Code='{{RESOURCE_CODE}}-RENEW' Status='Active' IsRenewalAllowed=true RenewalFrequency=1 RenewalFrequencyUnit='Month'" --target-org {{ORG_ALIAS}} --json   # -> RENEWAL_POLICY_ID
sf data create record --sobject UsageGrantRolloverPolicy --values "Name='{{RESOURCE_NAME}} Rollover Policy' Code='{{RESOURCE_CODE}}-ROLL' Status='Active' IsRolloverAllowed=true" --target-org {{ORG_ALIAS}} --json   # -> ROLLOVER_POLICY_ID
sf data create record --sobject ProductUsageGrant --values "ProductUsageResourceId={{PUR_ID}} Type='Grant' Status='Draft' Quantity={{ALLOWANCE_QTY}} UnitOfMeasureId={{UOM_ID}} UnitOfMeasureClassId={{UOM_CLASS_ID}} UsageDefinitionProductId={{DEF_PRODUCT_ID}} ValidityPeriodTerm=1 ValidityPeriodUnit='Month' DrawdownOrder='GrantedFirst' RenewalPolicyId={{RENEWAL_POLICY_ID}} RolloverPolicyId={{ROLLOVER_POLICY_ID}} EffectiveStartDate=2026-01-01T00:00:00.000Z" --target-org {{ORG_ALIAS}} --json   # -> GRANT_ID
sf data update record --sobject ProductUsageGrant --record-id {{GRANT_ID}} --values "Status='Active'" --target-org {{ORG_ALIAS}} --json
```
`ProductId`, `UsageRsrcId` and `UsageModelType` on the grant are system-derived from the ProductUsageResource. Do not set them.

### Step 7: Usage rates (base rate + volume tiers)
Rates live on rate card entries for the **plan** product and the **usage resource**, on the same selling model.
```bash
# Base rate (what is charged when no tier applies)
sf data create record --sobject RateCardEntry --values "RateCardId={{BASE_RATE_CARD_ID}} ProductId={{PLAN_PRODUCT_ID}} UsageResourceId={{USAGE_RESOURCE_ID}} ProductSellingModelId={{PSM_TERM_MONTHLY_ID}} RateUnitOfMeasureId={{UOM_CURRENCY_ID}} Rate={{BASE_RATE}} RateNegotiation='Negotiable' Status='Active' EffectiveFrom=2026-01-01T00:00:00.000Z" --target-org {{ORG_ALIAS}} --json
# Tier entry (no Rate; the tiers carry the values)
sf data create record --sobject RateCardEntry --values "RateCardId={{TIER_RATE_CARD_ID}} ProductId={{PLAN_PRODUCT_ID}} UsageResourceId={{USAGE_RESOURCE_ID}} ProductSellingModelId={{PSM_TERM_MONTHLY_ID}} RateUnitOfMeasureId={{UOM_CURRENCY_ID}} RateNegotiation='Negotiable' Status='Active' EffectiveFrom=2026-01-01T00:00:00.000Z" --target-org {{ORG_ALIAS}} --json   # -> TIER_RCE_ID
# One RateAdjustmentByTier per band (AdjustmentType Override = the per-unit rate for that band)
sf data create record --sobject RateAdjustmentByTier --values "RateCardEntryId={{TIER_RCE_ID}} AdjustmentType='Override' LowerBound=1 UpperBound=2000 AdjustmentValue=0.008" --target-org {{ORG_ALIAS}} --json
sf data create record --sobject RateAdjustmentByTier --values "RateCardEntryId={{TIER_RCE_ID}} AdjustmentType='Override' LowerBound=2001 UpperBound=5000 AdjustmentValue=0.010" --target-org {{ORG_ALIAS}} --json
sf data create record --sobject RateAdjustmentByTier --values "RateCardEntryId={{TIER_RCE_ID}} AdjustmentType='Override' LowerBound=5001 UpperBound=10000 AdjustmentValue=0.012" --target-org {{ORG_ALIAS}} --json
```
- Bands must be contiguous and non-overlapping. Leave UpperBound blank on the last band if usage is unlimited.
- `RateCardType`, `UsageProductId`, and the default unit / unit class fields on RateCardEntry are derived. Do not set them.
- If the price book has no rate cards, create `RateCard` (Type `Base` and `Tier`, EffectiveFrom in the past) and link each with `PriceBookRateCard` (PriceBookId, RateCardId).

### Step 8: Sync pricing data
New rate card entries, tiers and price book entries are not used by pricing until the pricing lookup tables are refreshed. Run **Sync Pricing Data** (Salesforce Pricing Setup), or call it directly:
```bash
sf api request rest "/services/data/v66.0/connect/core-pricing/sync/syncData" --method GET --target-org {{ORG_ALIAS}}
```
Wait about a minute, then confirm the refresh:
```bash
sf data query --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName, LastSyncDate FROM DecisionTable WHERE DeveloperName LIKE 'Rate_Card_Entr%' OR DeveloperName LIKE 'Rate_Adjustment_by_Tier%' OR DeveloperName LIKE 'Price_Book_Entry%'"
```
All LastSyncDate values should be after your changes.

## Verification
1. **Chain is complete:**
   ```bash
   sf data query --target-org {{ORG_ALIAS}} -q "SELECT Product.StockKeepingUnit, UsageResource.Code, Status FROM ProductUsageResource WHERE ProductId='{{PLAN_PRODUCT_ID}}'"
   sf data query --target-org {{ORG_ALIAS}} -q "SELECT Quantity, ValidityPeriodUnit, Status, RenewalPolicy.Name, RolloverPolicy.Name FROM ProductUsageGrant WHERE ProductUsageResourceId='{{PUR_ID}}'"
   sf data query --target-org {{ORG_ALIAS}} -q "SELECT RateCard.Type, Rate, Status, (SELECT LowerBound, UpperBound, AdjustmentValue FROM RateAdjustmentByTiers) FROM RateCardEntry WHERE ProductId='{{PLAN_PRODUCT_ID}}' AND UsageResourceId='{{USAGE_RESOURCE_ID}}'"
   ```
   If the tier subquery relationship name is rejected, query RateAdjustmentByTier by RateCardEntryId instead.
2. **Quote test:**
   1. Create a Draft quote on a test opportunity with the Standard price book.
   2. Add the plan (Browse Catalogs or Place Sales Transaction), qty 1, Term Monthly, 12 months.
   3. Check that the line price is the monthly fee × term.
   4. Check that the usage rates are attached: `SELECT COUNT() FROM QuoteLineRateCardEntry WHERE QuoteLineItem.Product2Id='{{PLAN_PRODUCT_ID}}'` returns > 0 (one per base/tier entry).
   5. In the quote line editor, the usage/rates panel shows the base rate and tiers.
3. **Asset test (optional):** order and activate the quote. `SELECT COUNT() FROM AssetRateCardEntry WHERE Asset.Product2Id='{{PLAN_PRODUCT_ID}}'` returns > 0, and the asset shows the allowance.
4. Delete the test quote/opportunity afterwards if the user wants a clean org.

## Troubleshooting

### Issue: Quote line has no usage rates (QuoteLineRateCardEntry count 0)
**Cause:** one of the following:
- Pricing data not synced after creating rates.
- Rate card entry on a different selling model or product than the quote line.
- EffectiveFrom / EffectiveStartDate after the quote start date.
- Rate cards not linked to the quote's price book.

**Fix:** Step 8, then check that ProductSellingModelId, EffectiveFrom and PriceBookRateCard match. Re-add the line to the quote.

### Issue: Adding a product fails with "Required fields are missing: [PricebookEntryId]" or "Could not find product with ID"
**Cause:** new products or price book entries exist, but the pricing/config lookup tables weren't refreshed yet. This was seen in the source demo for brand-new products and bundle components.
**Fix:** Step 8 (Sync Pricing Data), wait a minute, retry.

### Issue: Price book entry insert fails with a selling model error
**Cause:** the PricebookEntry was created before the ProductSellingModelOption.
**Fix:** create the ProductSellingModelOption first (Step 4 order).

### Issue: Insert rejects ProductId / UsageRsrcId / RateCardType / UsageProductId
**Cause:** these fields are system-derived (not createable).
**Fix:** leave them out. They fill in from the parent ProductUsageResource / RateCard.

### Issue: Plan line priced for 1 month only when it sits inside a bundle
**Cause:** bundle children added automatically are created at qty 1 with a 1-month pricing term.
**Fix:** after adding the bundle, update each child line's Quantity, StartDate and EndDate to match the parent. Avoid parent quantity > 1 if the child is not quantity-editable; otherwise the bundle validation fails with "Cannot have a fractional quantity".

## Verified upstream (Release 264)
- **The refresh returns before the tables are fresh.** After a decision-table refresh (or Sync Pricing Data), upstream saw tiered, bundle-adjustment and cost tables stay stale for about 3 minutes. A quote priced about 30 seconds after the refresh "finished" got empty volume and cost lookups, with no error raised. **Don't price until the tables your pricing reads are done.**
- **Wait rule.** Note the time T0 just before you start the refresh. Then poll until **every** table your pricing reads meets both conditions:
  - the later of `LastSyncDate` and `LastIncrementalSyncDate` is after T0;
  - `RefreshStatus = 'Completed'`, with the same stamp on two polls about 30 seconds apart.

  Stop and report:
  - if a table is missing or inactive;
  - if `Failed` or `CompletedWithWarnings` appears once the stamp is after T0;
  - if a table hasn't met both conditions about 10 minutes after the last refresh request. Normal is 3–4 minutes.
  ```bash
  sf data query -o {{ORG_ALIAS}} -q "SELECT DeveloperName, Status, RefreshStatus, RefreshFailureReason, LastSyncDate, LastIncrementalSyncDate FROM DecisionTable WHERE DeveloperName IN ('<table1>','<table2>')"
  ```
- A "stale" check alone isn't enough. It can pass mid-refresh, because a deleted source row or a "not comparable" table never reads as stale.
- **Rating, qualification and tax tables have no runtime refresh.** After editing their setup data, refresh them explicitly (Decision Table Manager → refresh stale only) and wait the same way.
- Usage products also depend on **rating** tables, which have no runtime refresh. Refresh them explicitly after editing rates or tiers, and wait before rating a usage summary.
- Source: Revenue Cloud Base Foundations (Apache 2.0), decision tables, reviewed 05fd64ac.

## Notes
- Pricing model in plain terms: the customer always pays the plan fee (the minimum). The allowance is consumed first (DrawdownOrder GrantedFirst), and usage above it is rated per unit at the tier for the monthly total. Unused allowance rolls over, and the allowance refreshes monthly.
- To offer selectable volume tiers (e.g. Standard / Value / Premium plans with different minimums and rates), create one plan product per tier, or use attribute-based rate cards (`RateCard.Type = 'Attribute'`). Each plan repeats Steps 4–7 against the same usage resource.
- Keep the usage-definition product out of catalogs and price books. It exists only to define the meter.
- Source: a customer Revenue Cloud demo (Oct–Nov 2026). The base rate card entry, tier entry with 3 bands, and 4,000-copy allowance were verified working: usage rates were attached to 32 quote lines and 16 assets.
