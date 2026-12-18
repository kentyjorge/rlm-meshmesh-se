# Revenue Cloud Product Data Model (PCM + Selling Models + Pricebook)

Reference for MeshMesh. Revenue Cloud (RLM) v68.0 (Winter '27 / Release 264).
Covers the objects needed to define a sellable product. Custom `__c` fields are out of scope.

## Core idea

`Product2` is the hub. A product is **sellable** only when it has:
1. a `Product2` record (identified by `StockKeepingUnit`),
2. at least one `ProductSellingModelOption` (how it is sold),
3. a `ProductCategoryProduct` link into a `ProductCatalog` category (so it is browsable),
4. a `PricebookEntry` per selling model (what it costs).

Bundles add `ProductComponentGroup` and `ProductRelatedComponent`. Attributes add
`AttributeDefinition` + `ProductAttributeDefinition`.

## Object map

### Product
| Object | Purpose | Key fields |
|---|---|---|
| `Product2` | The product | `Name`, `StockKeepingUnit` (external ID in repo plans), `ProductCode`, `Family`, `IsActive`, `Type`, `IsAssetizable`, `CanRamp`, `IsSoldOnlyWithOtherProds`, `ConfigureDuringSale`, `QuantityUnitOfMeasure`, `UnitOfMeasureId`, `BasedOnId` (-> ProductClassification), `BillingPolicyId`, `TaxPolicyId`, `UsageModelType` |
| `ProductClassification` | Hierarchical taxonomy; products inherit attributes from it | `Code`, `Name`, `Status`, `ParentProductClassificationId` (self-ref) |
| `ProductClassificationAttr` | Attribute assigned at classification level | `ProductClassificationId`, `AttributeDefinitionId` |

### Attributes
| Object | Purpose | Key fields |
|---|---|---|
| `UnitOfMeasureClass` / `UnitOfMeasure` | Units for quantities and attributes | `Code`; `UnitCode`, `ConversionFactor`, `UnitOfMeasureClassId` |
| `AttributePicklist` / `AttributePicklistValue` | Allowed values for a picklist attribute | `Name`, `Code`; `Value`, `PicklistId`, `Sequence`, `IsDefault` |
| `AttributeDefinition` | An attribute (size, color...) | `Code`, `Name`, `DataType`, `PicklistId`, `UnitOfMeasureId`, `IsActive`, `IsRequired` |
| `AttributeCategory` / `AttributeCategoryAttribute` | Groups attributes | `Code`, `Name`; junction on both ids |
| `ProductAttributeDefinition` | Binds an attribute to a product | `Product2Id`, `AttributeDefinitionId`, `AttributeCategoryId`, `IsRequired`, `IsHidden`, `IsReadOnly`, `IsPriceImpacting`, `DefaultValue`, `DisplayType` |

### Catalog
| Object | Purpose | Key fields |
|---|---|---|
| `ProductCatalog` | Top-level container | `Code`, `Name`, `CatalogType` (**must be `Sales`**), `EffectiveStartDate/EndDate` |
| `ProductCategory` | Hierarchical category | `Code`, `Name`, `CatalogId`, `ParentCategoryId`, `IsNavigational`, `SortOrder` |
| `ProductCategoryProduct` | Product <-> category | `ProductCategoryId`, `ProductId`, `IsPrimaryCategory`. `CatalogId` is **read-only**: it derives from the category. |

### Selling models
| Object | Purpose | Key fields |
|---|---|---|
| `ProductSellingModel` (PSM) | A way of selling | `Name`, `SellingModelType` (`OneTime`, `Evergreen`, `TermDefined`), `PricingTerm`, `PricingTermUnit` (Months, Quarterly, Semi-Annual, Annual), `DoesAutoRenewAssetByDefault`, `Status` |
| `ProrationPolicy` | Partial-period rules | `Name`, `ProrationPolicyType` (e.g. `StandardTimePeriods`), `ArePartialPeriodsAllowed`, `RemainderStrategy` |
| `ProductSellingModelOption` (PSMO) | Binds product to PSM | `Product2Id`, `ProductSellingModelId`, `ProrationPolicyId`, `IsDefault`, `Minimum`, `Maximum`, `Increment` |
| `ProductRampSegment` | Ramp schedule segment | `ProductId`, `ProductSellingModelId`, `SegmentType`, `DurationType`, `TrialDuration` |

Repo PSMs seen: One-Time (OneTime); Evergreen Monthly/Quarterly/Semi-Annual/Annual (Evergreen);
Term Monthly/Quarterly/Semi-Annual/Annual (TermDefined).

### Bundles
| Object | Purpose | Key fields |
|---|---|---|
| `ProductRelationshipType` | Kind of relationship | `Name` (e.g. `Bundle to Bundle Component Relationship`), `MainProductRoleCat`, `AssociatedProductRoleCat` |
| `ProductComponentGroup` | Group of components in a bundle | `Code`, `Name`, `ParentProductId`, `ParentGroupId` (self-ref), `MinBundleComponents`, `MaxBundleComponents`, `Sequence` |
| `ProductRelatedComponent` | One component in a bundle | `ParentProductId`, `ChildProductId`, `ProductComponentGroupId`, `ProductRelationshipTypeId`, `ChildProductRole`/`ParentProductRole` (`BundleComponent`/`Bundle`), `IsComponentRequired`, `IsDefaultComponent`, `IsQuantityEditable`, `Quantity`, `MinQuantity`, `MaxQuantity`, `DoesBundlePriceIncludeChild`, `QuoteVisibility`, `Sequence`, `ChildSellingModelId`, `ParentSellingModelId`, `ChildProductClassificationId` |
| `ProductComponentGrpOverride`, `ProductRelComponentOverride` | Per-context overrides | `Name`, `OverrideContextId` |

### Qualification
`ProductQualification`, `ProductDisqualification`, `ProductCategoryQualification`,
`ProductCategoryDisqual` - rules (with `EffectiveFromDate/ToDate`) controlling which products or
categories qualify in a context.

### Pricing
| Object | Purpose | Key fields |
|---|---|---|
| `Pricebook2` | Price book | `Name`, `IsStandard` |
| `PricebookEntry` | Price of product + selling model | `Pricebook2Id`, `Product2Id`, `ProductSellingModelId`, `UnitPrice`, `IsActive`, `CurrencyIsoCode` |
| `PriceAdjustmentSchedule` / `PriceAdjustmentTier` | Discounts, tiers | tier keyed by `Product2Id` + `ProductSellingModelId` |

## Relationships (summary)

```
ProductCatalog <- ProductCategory (CatalogId) <- ProductCategoryProduct -> Product2
ProductCategory <- ProductCategory (ParentCategoryId)
Product2 <- ProductSellingModelOption -> ProductSellingModel ; PSMO -> ProrationPolicy
Product2 <- PricebookEntry -> Pricebook2 ; PricebookEntry -> ProductSellingModel
Product2 (parent) <- ProductRelatedComponent -> Product2 (child)
ProductRelatedComponent -> ProductComponentGroup (ParentProductId = bundle)
ProductRelatedComponent -> ProductRelationshipType
Product2 <- ProductAttributeDefinition -> AttributeDefinition -> AttributePicklist
Product2.BasedOnId -> ProductClassification (self-ref hierarchy)
```

## Sources
- (SKILL.md, `domains/pcm.md`, `domains/pricing.md`)
- `datasets/sfdmu/qb/en-US/qb-pcm/` (export.json and CSVs)
- `python scripts/ai/query_erd.py describe <Object>`

## Required fields

- **`Product2.Type` must be set to `Bundle` for any product that might be a bundle, and it must
  be set when the product is created.** Do not plan to set it later; set it on the initial insert.

## Not verified here
Beyond the note above, which fields are **required** by the platform is not in the ERD. Check a live org with
`sf sobject describe --sobject <Object> --target-org <alias>` (fields where `nillable=false`
and `defaultedOnCreate=false`) before relying on any required-field list.

## Modelling rules (Release 264, upstream-verified)
- **Decide `Product2.Type` first.** It can't be changed later, except a one-way simple → Bundle conversion. Plan a wrong choice as a new product.
- **Attribute or product?** A choice is an attribute unless something downstream needs its own record: SKU, price book entry, selling model, asset, fulfilment line or category placement.
- **Bundle components sit under groups**, never directly under the root, and groups nest at most two levels. Component cardinality counts quantity. Group cardinality behaves like a count of **lines** at run time.
- **Attributes reach a product only through its classification.** Put price-driving attributes on the classification the adjustment names.
- **One `ProductSellingModelOption` per selling model**, with at most one default. Selling model *type* isn't unique (Term Monthly and Term Annual are both TermDefined), so select price book entries by selling model **name**.
- **`IsAssetizable` on a bundle root governs every child.**
- **Category codes are unique org-wide**, compared without regard to case.
- After loading catalog data, check that classification attribute overrides (`AttributeNameOverride`, `IsRequired`) took the plan's values, not the definition defaults.

Source: Salesforce Revenue Cloud Base Foundations (Apache 2.0), product catalog modeling, reviewed 05fd64ac. See RC-23 for the bundle and configuration-rule recipe.
