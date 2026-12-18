# Revenue Cloud Pricing Data Model

Reference for MeshMesh. Revenue Cloud (RLM) v68.0 (Winter '27 / Release 264).
Covers the pricing objects, what each holds, and how they depend on each other.
Product, catalog and selling-model objects are in product-data-model.md.

## Core idea

A price is not stored on the product. It is resolved at quote or order time by a pricing procedure,
which reads these objects (usually through decision tables, see decision-tables-and-lookups.md):

1. Base price: PricebookEntry (one per product + selling model + currency).
2. Cost: CostBookEntry (for cost and margin).
3. Adjustments: PriceAdjustmentSchedule / PriceAdjustmentTier (volume), attribute-based and bundle-based adjustments.
4. Contract prices: ContractItemPrice and tiers (negotiated prices).
5. Proration: ProrationPolicy plus the selling model's term.

## Objects

### Price books and entries
| Object | Purpose | Key fields |
|---|---|---|
| Pricebook2 | Price book container | Name, IsStandard, IsActive, CostBookId, ValidFrom, ValidTo |
| PricebookEntry | Price for one product + selling model + currency in a price book | Pricebook2Id, Product2Id, ProductSellingModelId, UnitPrice, CurrencyIsoCode, IsActive, IsDerived |
| PricebookEntryDerivedPrice | Contributing-product rows for derived (formula) pricing | PricebookId, PricebookEntryId, ProductId, ContributingProductId, ProductSellingModelId |
| CurrencyType | Active currencies | IsoCode |
| CostBook / CostBookEntry | Cost per product and currency | CostBookId, ProductId, CurrencyIsoCode, Cost |

### Adjustments
| Object | Purpose | Key fields |
|---|---|---|
| PriceAdjustmentSchedule (PAS) | Container for an adjustment type | Name, ScheduleType (Attribute, Bundle, Volume), AdjustmentMethod (e.g. Range), Pricebook2Id, CurrencyIsoCode, IsActive, EffectiveFrom, EffectiveTo |
| PriceAdjustmentTier (PAT) | A volume or discount tier | PriceAdjustmentScheduleId, Product2Id, ProductSellingModelId, TierType, TierValue, LowerBound, UpperBound, AdjustmentType (e.g. Percentage), CurrencyIsoCode, EffectiveFrom |
| AttributeBasedAdjRule | Rule container for attribute-driven pricing | Name |
| AttributeAdjustmentCondition | Condition inside a rule | AttributeBasedAdjRuleId, AttributeDefinitionId, ProductId |
| AttributeBasedAdjustment | The adjustment value for a rule | AttributeBasedAdjRuleId, PriceAdjustmentScheduleId, ProductId, ProductSellingModelId, CurrencyIsoCode |
| BundleBasedAdjustment | Adjustment for a component inside a bundle | PriceAdjustmentScheduleId, ProductId, ParentProductId, RootBundleId, selling model ids, CurrencyIsoCode |

### Contract and other pricing objects
ContractItemPrice and ContractItemPriceAdjTier (negotiated prices and tiers), IndexRate,
PriceRevisionPolicy, ProductPriceRange, ProductPriceHistoryLog, PricingProcedureResolution,
ProcedurePlanCriterion, PricingAPIExecution.

### Procedure structure objects
| Object | Purpose |
|---|---|
| ExpressionSetDefinition / ExpressionSetDefinitionVersion | The pricing procedure and its versions (see pricing-procedures.md) |
| DecisionTable | Materialized lookup the procedure reads (see decision-tables-and-lookups.md) |
| PricingRecipe / PricingRecipeTableMapping | Maps a recipe component (for example ListPrice) to a decision table |
| ProcedurePlanDefinition / ProcedurePlanDefinitionVersion | Plan that selects which procedure runs, with sections and options |
| ContextDefinition | Context attributes and tags the procedure reads |

## Key relationships

PriceBook2 has many PricebookEntry rows. Product2 has many PricebookEntry rows.
ProductSellingModel has many PricebookEntry rows, tiers and adjustments.
PriceAdjustmentSchedule has many PriceAdjustmentTier rows. Attribute and bundle adjustments also point at a schedule.
AttributeBasedAdjRule has many AttributeAdjustmentCondition rows and many AttributeBasedAdjustment rows.
CostBook has many CostBookEntry rows. Pricebook2.CostBookId points at a CostBook.

## Load dependencies (order)

Products and selling models must exist first (see product-creation-order-of-operations.md).
Then, in the repo's qb-pricing data plan:

1. CurrencyType
2. ProrationPolicy (already provisioned by the platform, only updated)
3. Read-only references: ProductSellingModel, AttributeDefinition, Product2
4. CostBook (before Pricebook2, because Pricebook2 has a CostBookId)
5. Pricebook2
6. PriceAdjustmentSchedule (before any child adjustment)
7. PriceAdjustmentTier
8. AttributeBasedAdjRule, then AttributeAdjustmentCondition, then AttributeBasedAdjustment
9. BundleBasedAdjustment
10. PricebookEntry, then PricebookEntryDerivedPrice
11. CostBookEntry

After loading: activate the price adjustment schedules, then refresh all decision tables
(otherwise pricing silently ignores the new rows).

## Rules and gotchas

- There is exactly one schedule per type (Attribute, Bundle, Volume), in the corporate currency. Tiers and
  adjustments in every currency reference that single schedule by name and are told apart by their own
  CurrencyIsoCode. Do not create per-currency schedules: non-USD adjustment lookups then resolve nothing.
- A PricebookEntry is needed per product, per selling model, per currency. Missing currency rows give wrong or missing prices.
- Derived pricing: a derived product carries UnitPrice = 0 in every currency. PricebookEntry.IsDerived is maintained
  by the system from PricebookEntryDerivedPrice and is evaluated only at insert, so an existing org needs those entries
  deleted and reinserted if derivation changes.
- Multicurrency: a lookup step that does not pass CurrencyIsoCode matches the first row for the product regardless of
  currency. The symptom is a plausible but wrong price, not an error. Every currency-denominated lookup step
  (list price, schedule, tier) must take CurrencyIsoCode as an input.
- Records created by quick actions or flows default to the running user's currency, not the account's.
- Order activation can fail on derived-price products if the formula lacks the required fixed variables
  (UnitPrice, TotalPrice, ListPrice, HeaderTotal). The repo's fix was to make that product fixed-price.

## Sources

datasets/sfdmu/qb/en-US/qb-pricing/README.md and CSVs.

## Not verified here
Platform-required fields per object (use sf sobject describe against a live org). Exact field lists above come from the
repo's ERD and data-plan CSVs and are not a complete field list.
