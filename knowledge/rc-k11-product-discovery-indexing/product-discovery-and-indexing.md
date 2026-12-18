# RC-K11 Knowledge · Product Discovery & Indexing

**Used by:** A2 (sole owner of pricing sync and index rebuild, RC-20/20S), A3 (RC-32 product list, RC-35 workspace), A1 (gap G-08 / RC-12).
**Read when:** new products don't appear in browse or search, after any catalog change, or when RC-32/RC-35 can't find the discovery classes.
**Revenue Cloud line:** RLM v68.0. Paths are relative to `/services/data/v68.0`.

| Tag | Meaning |
|---|---|
| [doc] | User's *Product Discovery and Indexing* reference |
| [org] | Verified read-only in the QuantumBit reference org, Dec 2026 |

## 1. Setup in a QuantumBit org

| Item | Value | Source |
|---|---|---|
| Default catalog (Product Discovery Settings → Select Default Catalog) | **QuantumBit Software** (`CAT-QB-SFT`); set by setup after the catalog exists; the page saves on selection | [doc] |
| Discovery context | `RLM_ProductDiscoveryContext`, base `ProductDiscoveryContext__stdctx`, default mapping `ProductDiscoveryMapping` (also `ProductDiscoveryPromoMapping`); active, version 8 | [doc] [org] |
| Qualification decision tables | `RLM_ProductQualification`, `RLM_ProductCategoryQualification` (Active) | [doc] [org] |
| Procedures | `RLM_ProductDiscoveryPricingProcedure`, `RLM_ProductDiscoveryQualificationProcedure`, `RLM_DefaultPricingDiscoveryProcedure`, `Salesforce_Default_Pricing_Discovery_Procedure` | [doc] [org] |
| Qualification data | Zero rows in the QB plan. The metadata deploys while the data is empty | [doc] |
| Index | Snapshot **ACTIVE**, `IMMEDIATE`, built `FULL`; language en_US | [org] |
| Apex/flow | `RLM_RebuildSearchIndex` (Apex) and `RLM_DiscoverProducts` (flow) are present | [org] |
| **Discovery classes for RC-32/RC-35** | `RLM_ProductDiscoveryService`, `RLM_ProductDiscoveryRequest`, `RLM_DiscoveryPbeService`, LWC `rlmQuantityStepper` are **absent** → gap **G-08** (capture as RC-12) | [org] |

## 2. Discovery vs PCM [doc]
- **PCM** (`/connect/pcm/`) is the admin catalog API.
- **Discovery** (`/connect/cpq/`, `/revenue/product-discovery/`) is the quoting and storefront API. It is context-aware and uses POST so the buyer context travels in the body.
- Search uses the PCM index when index data is enabled. List and search take an optional `cursor`.
- **With indexed search on:** `contains` is not a supported filter, and sort is limited to `name`. Code in RC-32/RC-35 must not rely on `contains` or other sorts.

## 3. Index APIs [doc]

| Call | Path | Use |
|---|---|---|
| GET | `/connect/pcm/index/configurations` | Indexed fields (`fieldTypes`: STANDARD, CUSTOM, ProductDynamicAttribute, ProductAttributeDefinitionStandard, ProductAttributeDefinitionCustom) |
| PUT | `/connect/pcm/index/configurations` | **Replaces the whole list.** GET first, append, then PUT. Each entry needs `name` + `type` |
| GET/PATCH | `/connect/pcm/index/setting` | Languages and grouping (`settingId` query parameter on PATCH) |
| GET | `/connect/pcm/index/snapshots` | `numberOfIndexLogs` 0–100 (default 25) |
| POST | `/connect/pcm/index/deploy` | Build for a snapshot. `buildType` FULL or INCREMENTAL (63.0+); `activationType` IMMEDIATE |
| GET | `/connect/pcm/index/error` | Errors for `indexId` + `snapshotIndexId` |

## 4. A2 order of operations after catalog changes
1. Catalog, products and price book entries are created or changed (RC-20, RC-20B, RC-21, RC-22).
2. Pricing sync: `/connect/core-pricing/sync/syncData` (RC-K2).
3. If a custom field must be searchable: GET configurations → append → PUT.
4. Index deploy: INCREMENTAL for small changes, FULL after bulk loads or a configuration change. Poll the snapshots until the new snapshot is ACTIVE.
5. Check the index errors, then spot-check browse in the default catalog.

A2 is the **only** agent that runs steps 2–4. Others ask A2 through the ledger (gate G2c).

## 5. Symptoms → fix

| Symptom | Likely cause | Fix |
|---|---|---|
| New product not in browse or search | Index not rebuilt, or product not in the **default catalog** (QuantumBit Software) | Run §4; assign to a category in a catalog the user browses, or change the default catalog |
| Product shows but no price | Pricing sync not run, or PBE missing for the selling model | Run pricing sync; check the PBE |
| Search filter fails with indexed search | `contains` operator, or a non-name sort | Use supported operators; sort by name |
| Custom field filter ignored | Not in index configurations | GET → append → PUT, then FULL build |
| PUT wiped indexed fields | PUT replaces the list | Re-PUT the full list from the earlier GET |
| RC-32/RC-35 stop with missing classes | G-08 | Capture or deploy the discovery classes (RC-12) first |
| Products hidden for some accounts | Qualification rules (decision tables) | Check `RLM_ProductQualification` rows |
