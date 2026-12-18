# QuantumBit Catalog, Products, and Branding

Reference for MeshMesh. Revenue Cloud v68.0 (Winter '27 / Release 264).
What the default QuantumBit product build ships. Object shapes are in [Product Data Model](../rc-k1-product-data-model/product-data-model.md). Pricing procedure steps are in [Pricing Procedures](../rc-k2-pricing-references/pricing-procedures.md).

The catalog is loaded by `insert_quantumbit_pcm_data` from `datasets/sfdmu/qb/en-US/qb-pcm/` when `qb=true` (step 1 of `prepare_product_data`).

## Catalogs and categories

Three sales catalogs. `CatalogType` is `Sales`.

| Code | Name |
|---|---|
| `CAT-QB-HW` | QuantumBit Hardware |
| `CAT-QB-SFT` | QuantumBit Software |
| `CAT-QB-SRV` | QuantumBit Services |

`QuantumBit Software` is the Product Discovery default catalog. See [Product Discovery and Indexing](../rc-k11-product-discovery-indexing/product-discovery-and-indexing.md).

18 categories, all navigational. Software categories carry a sort order. Hardware categories do not, except the one child: Network Adapter (`PC-QB-HW-NIC`) sits under PCIe.

| Catalog | Categories |
|---|---|
| Hardware | Accessories, GPU, Hard Drive, Hardware Maintenance, Memory, PCIe, Power Supplies, Processor, Server, Solid State Drive, Network Adapter |
| Software | Bundle (10), API (20), Licenses (30), Training (40), Maintenance (50), Subscription (100) |
| Services | Services |

The plan assigns 100 `ProductCategoryProduct` rows. The product table lists 314 `Product2` rows, so most products are not placed in a category by this plan.

## Products, selling models, and prices

Products upsert on `StockKeepingUnit`. The plan table lists 314 products, 267 selling-model options, and 6 ramp segments.

Nine active selling models. Pricing term is 1. One-Time has no term unit. `DoesAutoRenewAssetByDefault` is false on all nine.

| Name | Type | Term unit |
|---|---|---|
| One-Time | `OneTime` | — |
| Evergreen Monthly | `Evergreen` | Months |
| Evergreen - Quarterly | `Evergreen` | Quarterly |
| Evergreen - Semi-Annual | `Evergreen` | Semi-Annual |
| Evergreen Annual | `Evergreen` | Annual |
| Term Monthly | `TermDefined` | Months |
| Term Based - Quarterly | `TermDefined` | Quarterly |
| Term Based - Semi-Annual | `TermDefined` | Semi-Annual |
| Term Annual | `TermDefined` | Annual |

One proration policy is loaded with the selling models. Price book entries are not in `qb-pcm`; they come from the pricing plan (`datasets/sfdmu/qb/en-US/qb-pricing/`).

## Bundles and components

| Object | Records |
|---|---|
| `ProductRelationshipType` | 4 |
| `ProductComponentGroup` | 109 |
| `ProductRelatedComponent` | 234 |

`QB-QRack-750` is the only bundle with a two-level group tree: Computing (Processor, Cooling), PCIe (GPUs, I/O, Networking), Storage (Hard Drives, Solid State Drives). `QB-BDL-R750`, `QB-BDL-SRVC`, `QB-BDL-STND`, and `QB-COMPLETE` have flat groups.

`ProductComponentGrpOverride` and `ProductRelComponentOverride` are excluded and empty.

## Attributes and classifications

| Object | Records |
|---|---|
| `AttributePicklist` | 25 |
| `AttributePicklistValue` | 87 |
| `AttributeDefinition` | 39 |
| `AttributeCategory` | 18 |
| `AttributeCategoryAttribute` | 34 |
| `ProductClassification` | 18 |
| `ProductClassificationAttr` | 36 |
| `ProductAttributeDefinition` | 17 |
| `ProdtAttrScope` | 3 |

All 18 classifications are root-level. Named examples: `PC-QB-DB` (QuantumBit Database) and `PC-QB-SERVICES` (Services). Five unit-of-measure classes and 12 units ship with the attributes.

`ProductQualification`, `ProductDisqualification`, `ProductCategoryQualification`, and `ProductCategoryDisqual` are present as empty placeholders (0 rows).

## Services and labor (SOW)

Services products use `Family` = `Services` and, where set, classification `PC-QB-SERVICES`. They live in catalog `CAT-QB-SRV`.

| SKU | Name |
|---|---|
| `QB-SRV-OG-AC-PSH` | Professional Services - Associate Consultant Daily Rate |
| `QB-SRV-OG-PM-PSH` | Professional Services - Project Management Daily Rate |
| `QB-SRV-OG-PSH` | Professional Services Daily Rate |
| `QB-SRV-SOW` | Professional Services Scope of Work |

The SOW product description is an in-house implementation with an agreed scope of work. Daily-rate rows are priced per day. This is not a full labor catalog; these are the services rows called out in `Product2.csv`.

## Branding

The common product image is the static resource `RLM_quantumBit_logo_sq` (`DisplayUrl` `/resource/RLM_quantumBit_logo_sq`). The daily-rate product uses `/resource/ps_daily_rate`. The SOW product uses `/resource/ps_scope`. Image paths are loaded by `insert_quantumbit_product_image_data` from `datasets/sfdmu/qb/en-US/qb-product-images/`.

A single QuantumBit primary colour is not set on the product plan. The shipped Partner Central theme (`unpackaged/post_prm/.../themes/partnerCentralEnhanced.json`) paints quick links and link cards `#081534`.

## Partner accounts

Loaded by `insert_quantumbit_prm_data` when `prm` and `qb` are true (`datasets/sfdmu/qb/en-US/qb-prm/`).

| Record | Value |
|---|---|
| Account | Robot Resellers (Type `Partner`, San Francisco, CA). `IsPartner` is set on a second pass because the field is not createable. |
| Channel program | Reseller Program |
| Levels | Platinum (rank 1, discount 15%), Gold (rank 2, discount 10%, 60-day deal expiration, minimum deal 20000), Silver (rank 3, discount 5%), Bronze (rank 4, discount 2%) |
| Member | Robot Resellers in Reseller Program |

`prepare_prm` then applies the `PartnerAccount` context plan.

## Approvals and clause sets

The shipped quote flow is `RLM_Quote_Smart_Approval`. Notification rows and clause sets are listed in [Approval Orchestration](../rc-k12-approval-orchestration/approval-orchestration-design.md). Platform objects are in [Advanced Approvals](../rc-k13-advanced-approvals/advanced-approvals.md).

## Pricing procedure names

Procedures that ship with the build, bound to `RLM_SalesTransactionContext` unless noted in [Pricing Procedures](../rc-k2-pricing-references/pricing-procedures.md):

- `RLM_DefaultPricingProcedure`
- `RLM_ProductDiscoveryPricingProcedure`
- `RLM_PRM_DISTI_Pricing_Procedure`
- `RLM_Price_Distribution_Procedure`
- `RLM_Revenue_Management_Recalc_Procedure`
- `RLM_DefaultPricingDiscoveryProcedure`
- `Salesforce_Pricing_Discovery_Procedure`
- `RLM_DefaultRatingProcedure`
- `RLM_DefaultRatingDiscoveryProcedure`
- `Negotiable_Rating_Procedure`
- `RLM_ProductDiscoveryQualificationProcedure`

## Sources

- `datasets/sfdmu/qb/en-US/qb-pcm/` (`ProductCatalog.csv`, `ProductCategory.csv`, `ProductSellingModel.csv`, `Product2.csv`, `README.md`)
- `datasets/sfdmu/qb/en-US/qb-prm/README.md`, `Account.csv`, `ChannelProgramLevel.csv`
- `datasets/sfdmu/qb/en-US/qb-product-images/README.md`
- `docs/meshmesh/pricing-procedures.md`

## Not verified here

Price book names and unit prices. The full services SKU list beyond the four rows above. A QuantumBit brand hex outside the partner theme. Live-org record counts after a build.

Source: adapted from Salesforce Revenue Cloud Base Foundations (bgaldino/rlm-base-dev, Apache 2.0): its advanced-approvals, product catalog and load-order (qb-pcm), and usage-setup material, Release 264. Paraphrased; see NOTICE.
