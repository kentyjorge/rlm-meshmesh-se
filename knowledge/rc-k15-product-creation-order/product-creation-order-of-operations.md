# Order of Operations: Creating Products in Revenue Cloud

Reference for MeshMesh. Parents must exist before children. Order below is the load order of
the repo's `qb-pcm` SFDMU plan (`datasets/sfdmu/qb/en-US/qb-pcm/export.json`), followed by pricing.

## Sequence

| # | Step | Objects | Depends on |
|---|---|---|---|
| 1 | Units of measure | `UnitOfMeasureClass`, then `UnitOfMeasure` | - |
| 2 | Attribute picklists | `AttributePicklist`, then `AttributePicklistValue` | UoM (optional) |
| 3 | Attribute definitions | `AttributeDefinition`, `AttributeCategory`, `AttributeCategoryAttribute` | picklists, UoM |
| 4 | Classifications | `ProductClassification` (parents first), `ProductClassificationAttr` | attribute definitions |
| 5 | **Products** | `Product2` | classification (`BasedOnId`), UoM, billing/tax policies if used |
| 6 | Product attributes | `ProductAttributeDefinition` | Product2, AttributeDefinition |
| 7 | Selling models | `ProductSellingModel`, `ProrationPolicy` | - |
| 8 | **Bind selling models** | `ProductSellingModelOption` | Product2, PSM, ProrationPolicy |
| 9 | Ramp segments (if `CanRamp`) | `ProductRampSegment` | Product2, PSM |
| 10 | Bundle structure | `ProductRelationshipType`, `ProductComponentGroup`, `ProductRelatedComponent` | Product2 (parent and child), PSM |
| 11 | Overrides (optional) | `ProductComponentGrpOverride`, `ProductRelComponentOverride` | bundle structure |
| 12 | Catalog | `ProductCatalog`, then `ProductCategory` (parents first) | - |
| 13 | **Categorize** | `ProductCategoryProduct` | Product2, ProductCategory |
| 14 | Qualification (optional) | `ProductQualification`, `ProductDisqualification`, `ProductCategoryQualification`, `ProductCategoryDisqual` | products, categories |
| 15 | **Pricing** | `Pricebook2`, `PricebookEntry` (one per product + selling model), adjustments | Product2, PSM, PSMO |

In the repo the pricing plan (`qb-pricing`) loads after `qb-pcm`. For customer demos, the
`prepare_customer_demo_catalog` flow recreates `PricebookEntry` rows via API **with**
`ProductSellingModelId`.

## Minimum path for one simple product
1. Ensure a `ProductSellingModel` and a `ProrationPolicy` exist.
2. Create `Product2` (`Name`, `StockKeepingUnit`, `ProductCode`, `IsActive`; `Type = Bundle` if it might ever be a bundle, set at creation).
3. Create `ProductSellingModelOption` (product + PSM + proration policy; set `IsDefault` on one).
4. Ensure `ProductCatalog` (`CatalogType = Sales`) and a `ProductCategory` exist.
5. Create `ProductCategoryProduct` (`IsPrimaryCategory = true`; do **not** set `CatalogId`).
6. Create a `PricebookEntry` per selling model (`Pricebook2Id`, `Product2Id`, `ProductSellingModelId`, `UnitPrice`).

## Bundle (parent with components)
1. Create parent and child `Product2` records first. The parent must have `Type = Bundle`, set at creation.
2. Create a `ProductRelationshipType` (the repo uses `Bundle to Bundle Component Relationship`).
3. Create `ProductComponentGroup` rows with `ParentProductId` = bundle; set `MinBundleComponents`/`MaxBundleComponents`.
4. Create `ProductRelatedComponent` rows: `ParentProductId` (role `Bundle`), `ChildProductId` (role `BundleComponent`), group, relationship type, `Quantity`, `IsDefaultComponent`/`IsComponentRequired`.

## Known gotchas
- **`Product2.Type` must be `Bundle` at creation for any product that might be a bundle.** Set it on the initial insert, not afterward.
- `ProductCatalog.CatalogType` must be `Sales`. `ProductCatalog` is rejected as a bad restricted picklist value.
- `ProductCategoryProduct.CatalogId` is read-only; setting it fails with "Unable to create/update fields: CatalogId".
- Hierarchies (`ParentCategoryId`, `ParentProductClassificationId`, `ParentGroupId`) require parents loaded first.
- Products are matched on `StockKeepingUnit`; keep it unique and stable.
- A selling model needs a `ProrationPolicy` on the PSMO in the repo's data (every sampled PSMO row has one); load `ProrationPolicy` before PSMO.
- SFDMU v5 caveat (repo-specific): newly upserted parents (`ProductCatalog`, `ProductCategory`, `ProrationPolicy`) may not resolve for children in the same run (appears as "Missing parent" in `MissingParentRecordsReport.csv`). Fix: run the PCM load twice, or create the catalog and categories first via `sf data create record`.
- SFDMU lookup columns: use single-field references (e.g. `ParentCategory.Code`), not composite dollar-sign notation, for lookups.

## Verification queries
Run each as a SOQL query against the target org:
- `SELECT Name, Code, CatalogType FROM ProductCatalog`
- `SELECT Product.StockKeepingUnit, ProductCategory.Code, IsPrimaryCategory FROM ProductCategoryProduct`
- `SELECT Product2.StockKeepingUnit, ProductSellingModel.Name, IsDefault FROM ProductSellingModelOption`
- `SELECT Product2.StockKeepingUnit, ProductSellingModel.Name, UnitPrice, IsActive FROM PricebookEntry`

## Not verified here
- Platform-required fields per object (use `sf sobject describe`).
- Whether Product2 must be activated before or after PSMO/PricebookEntry creation. The repo plans load `Product2` with `IsActive = true` up front.
- Behavior on a fresh 264 org vs an upgraded one; the repo treats a live 264 org as ground truth.

## Sources
`datasets/sfdmu/qb/en-US/qb-pcm/` and `qb-pricing/`.

Source: adapted from Salesforce Revenue Cloud Base Foundations (bgaldino/rlm-base-dev, Apache 2.0): its advanced-approvals, product catalog and load-order (qb-pcm), and usage-setup material, Release 264. Paraphrased; see NOTICE.
