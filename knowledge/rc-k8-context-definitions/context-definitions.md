# RC-K8 Knowledge · Context Definitions

**Used by:** A1 (RC-11 PST), A2 (pricing, partner pricing RC-22, sync), A3 (RC-31 ramp, RC-50/51 DocGen), A4 (contracts, assets).
**Read when:** a recipe adds a field the pricing engine, configurator or DocGen must see; when a quote save fails with "Invalid tag attribute name key"; when a context deploy or activate fails.
**Revenue Cloud line:** RLM v68.0 (Winter '27 / Release 264).

| Tag | Meaning |
|---|---|
| [doc] | User's *Context Definitions* reference (repo metadata and context-service skill, no live org) |
| [org] | Verified read-only in the QuantumBit reference org, Dec 2026 |

## 1. Mental model [doc]
- **Nodes** form the hierarchy. **Attributes** hold the values. **Tags** are the names that pricing, expression sets, the configurator, DocGen, billing and DRO bind to. **Mappings** project nodes onto SObject fields.
- A field the engines must see needs **an attribute + a tag + a mapping rule per lens**. Quote and Order are separate lenses.
  - With no tag, the attribute is invisible to expression sets.
  - With no mapping, it is never filled from org data.
- Missing tag at quote save → **"Invalid tag attribute name key"**.

## 2. What a QuantumBit org has [org]

| Definition | Notes |
|---|---|
| `RLM_SalesTransactionContext` | Extends `SalesTransactionContext__stdctx`. **Active**, versionNumber **15** in the org (doc file: 3). 44 nodes, 3 transposable nodes, references `AssetContext__stdctx` |
| `RLM_ProductDiscoveryContext` | Extends `ProductDiscoveryContext__stdctx`, active, version 8. Mappings `ProductDiscoveryMapping`, `ProductDiscoveryPromoMapping` |
| `RLM_AssetContext`, `RLM_BillingContext`, `RLM_RatingDiscoveryContext`, `RLM_RateManagementContext`, `RLM_FulfillmentAssetContext`, `RLM_CollectionPlanSegmentCtx` | Present |
| `RLM_QuoteDocGenContext` | Present (the DocGen **create-new** definition) |
| `RLM_ProductDeepCloneContext`, `RLM_ContractsContextDefinition` | In the repo [doc] but **not in this org** [org]; don't assume them |

**Mappings on `RLM_SalesTransactionContext`** [doc][org]:
- Entity mappings: `SalesTransaction`, `QuoteEntitiesMapping`, `OrderEntitiesMapping`, `SalesAgreementEntitiesMapping`, `QuoteToContractSlsTrxnMapping`, `OrderToContractSlsTrxnMapping`, `ContractNodeMapping`, `AssetEntitiesMapping`.
- Link mappings: `ProductDiscoveryContextMapping`, `SalesTransactionToAssetMapping`, `AssetToSalesTransactionMapping`, `ContractToSalesTxnMapping`, `SalesTxnItmToAssetStatePrdMap`, `AssetStatePrdToSalesTxnItmMap`.

**Custom attributes already on it** [org]: `ConstraintEngineNodeStatus__c`, `AssetConstraintEngineNodeStatus__c`, `PartnerAccount__c`, `RLM_Distributor_Account__c`, `RLM_Distributor_Discount_Percent__c`, `RLM_Transient_Distributor_Discount_Percent__c`, `RLM_Distributor_Unit_Price__c`, `RLM_Partner_Net_Total_Price__c`, `RLM_Approval__c`, `RLM_Approval_Level_Calc__c`.

Before adding a partner or approval attribute (RC-22, RC-41), check this list first; it is probably already there.

The default-mapping flag isn't in retrieved metadata (it isn't packageable) [doc][org]. Read it from the API or the UI.

## 3. Rules for changing one [doc]
1. **Extend, don't clone.** Never edit a `__stdctx` definition. Clone only when no standard base fits (DocGen).
2. **`__c` suffix** is required on custom nodes, attributes and tags added to an *extended* definition, and is not used on a *create-new* one. Definition names (`RLM_SalesTransactionContext`) take no suffix.
3. **Active versions:**
   - **Additive changes are allowed:** new node, attribute, tag or mapping shell.
   - **Blocked with `RECORD_UPDATE_FAILED`:** changing or deleting an existing node, attribute or tag, flipping `IsTransient`, or patching `isDefault`. Deactivate first.
4. **One version row per definition.** An additive apply bumps `versionNumber`. Inserting a second version fails with `MAX_LIMIT_EXCEEDED`.
5. **Deactivation is refused** while a consumer references the definition: expression set, context rules, pricing action parameters, decision table. Deactivating the one a pricing procedure uses breaks that procedure.
6. **A Connect PATCH of node-mappings that omits existing attribute mappings deletes them,** and still returns success. Always send the full set.
7. A version will not activate without a default mapping (`DATA_MAPPING_NOT_FOUND`).
8. Don't put `primaryDomainObject` in a create payload (`JSON_PARSER_ERROR`).
9. **Metadata deploys:** one `ContextDefinition` file is one atomic unit.
   - Retrieve first, then deploy with `--metadata`.
   - Title ≤ 30 characters, API version ≥ 63, transposable parents.
   - Activation and the default mapping are set afterwards.
10. After a release, upgrade with **Sync**. **Override deletes custom artifacts.**

- **Line editor columns need context mappings (Release 264, upstream-verified).** A custom field shown in the sales transaction line editor must be mapped in the sales transaction context definition, or editor edits to it aren't saved. Extend the standard definition: an extended definition keeps the base's mandatory mappings and upgrades on Sync, and a cloned one doesn't. `IsActive` lives on the definition **version**, not the definition. Source: Revenue Cloud Base Foundations (Apache 2.0), reviewed 05fd64ac.

## 4. Recipe patterns

| Recipe | Context change |
|---|---|
| RC-31 Ramp | `RampMode__c` attribute on the existing `SalesTransactionItem` node (no new node) → `QuoteLineItem.RLM_RampMode__c` and `OrderItem.RLM_RampMode__c` [doc] |
| RC-22 Partner pricing | Reuse the partner and distributor attributes in section 2; add only what's missing, with tag and Quote and Order mappings |
| Constraint status (CML) | `ConstraintEngineNodeStatus__c` → `QuoteLineItem`/`OrderItem.RLM_ConstraintEngineNodeStatus__c`; `AssetToSalesTransactionMapping` is CONTEXT from `AssetActionSource` [doc][org] |
| RC-50/51 DocGen | `RLM_QuoteDocGenContext` is create-new: nodes Quote (root) and Line (parent Quote), mapping `QuoteDocGenMapping`, no `__c` [doc][org] |
| RC-K3 Aggregate-to-quote | Attribute + tag on the header node, a procedure step writes it, and the Quote mapping persists it |

## 5. Runtime [doc]
- A `contextId` is a per-request cache handle. It does not survive a separate CLI call. Hydrate, query and persist in one Apex transaction or one Flow.
- Persist is async. Read the `AsyncOperationTracker` row named by `referenceId`; `Completed` with `errorNodes` is still a failure.
- In hydration, `businessObjectType` is the SObject (`Quote`), not the node (`SalesTransaction`).

## 6. Symptoms → fix

| Symptom | Likely cause | Fix |
|---|---|---|
| "Invalid tag attribute name key" at quote save | Procedure references a tag that isn't on the context | Add the tag (and attribute) to `RLM_SalesTransactionContext`, then run pricing sync (A2) |
| New field never populates in pricing | Attribute or tag exists but there's no mapping for that lens | Add Quote **and** Order mapping rules |
| `RECORD_UPDATE_FAILED` "Cannot modify/delete an active context definition" | Edit on an active version | Additive-only, or deactivate (only if no consumer) → edit → reactivate |
| `MAX_LIMIT_EXCEEDED` | Tried to insert a second version | Apply additively to the existing version |
| `DATA_MAPPING_NOT_FOUND` on activate | No default mapping | Set the default (for example `QuoteEntitiesMapping`) via API/UI |
| Deploy rejects a custom node | Missing `__c` on an extended definition | Add the suffix |
