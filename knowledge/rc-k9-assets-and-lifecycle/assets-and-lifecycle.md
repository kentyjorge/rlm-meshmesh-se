# RC-K9 Knowledge · Assets & Lifecycle Data Model

**Used by:** A4 (RC-60, RC-61, RC-62, RC-00S storyline), A0 (DONE checks).
**Read when:** building the quote → contract → order → asset chain, amending or renewing, or when assets, renewal terms or asset actions look wrong.
**Revenue Cloud line:** RLM v68.0 (Winter '27 / Release 264).

| Tag | Meaning |
|---|---|
| [doc] | User's *Revenue Cloud Assets and Lifecycle* reference (repo scripts, flows, 264 schema; no live org) |
| [org] | Verified read-only in the QuantumBit reference org, Dec 2026 |
| [RC-00] | Orchestrator rule |

## 1. The chain (and the house rule)

**House rule [RC-00]: the contract is always created and activated before the order, and Order start = Contract start = Quote start** (new business and renewals). With RC-60 v4, Close Won & Create Order does the contract in one run (create/reuse/use → terms → activate). The background flow `<prefix>_Order_Align_To_Quote_Contract` then re-dates the order and links it. Without RC-60, the storyline runs S5 `contractActivate` before S6.

| Step | How | Source |
|---|---|---|
| 1 Quote | Place Sales Transaction (`POST /connect/rev/sales-transaction/actions/place`), see RC-K10 | [doc] |
| 2 Contract | **RC-60 v4:** standard action `createContract` (`sourceId` = quote, `CONTRACT_HEADER_ONLY`), or reuse an open contract, or use the activated one. **Renewal quotes always get a new contract** (they inherit the old `Quote.ContractId`; v4 ignores it). Then StartDate = **quote start**, ContractTerm = quote term (renewals: from the latest term-defined line end, because `RLM_TermMonths__c` / `RLM_EndDate__c` are blank), **RenewalTerm2 = 1, RenewalTermUnit = Annual**, SourceQuoteId, Status = Activated. No contracted prices; PricingSource not set. **Otherwise:** flow `RLM_CreateContractFromQuote` | [doc] [org] |
| 3 Order | Standard invocable `createOrdersFromQuote` (what `RLM_CreateOrdersFromQuote` runs). It has **no date input**: the order is created **dated today**. It **fails** ("Order Start Date can't be earlier than the contract's start date") if the quote is already linked to a future-start contract, so RC-60 v4 clears `Quote.ContractId` first. After commit, `<prefix>_Order_Align_To_Quote_Contract` sets EffectiveDate = quote start and ContractId (one update succeeds), re-links the quote and syncs it to the opportunity (`syncQuoteOpportunity`, a flow-only action; the manual equivalent is the Quote page button **Initiate Sync**, standard action `QuoteToOpportunitySync`) | [doc] [org] |
| 4 Activate | Change the order from Draft to Activated. `RLM_Submit_Order_on_Activation` reacts, and the platform derives the asset, `LifecycleStartDate`/`LifecycleEndDate`, the **Initial Sale** asset action and the asset state period | [doc] [org: flow Active] |

**Never insert `Asset`, `AssetStatePeriod` or `AssetAction` directly** to create an asset [doc].

**Org note [org]:** a baseline QuantumBit org has the flow `RLM_CreateContractFromQuote`, but no Quote quick action for it showed in the org's action list (Quote actions: `RLM_Create_Proposal`, `RLM_Submit_for_Approval`, `SendEmail`). A4 checks for the action. If it's missing, invoke the flow directly, or expose it through RC-60's anchor. Gap G-05 is **closed** by RC-60 v3, which creates the contract inside Close Won & Create Order.

Other lifecycle flows active in a QuantumBit org [org]:
- `RLM_ARC_Assets`, `RLM_Auto_Renew`, `RLM_CreateQuoteFromRenewalOpp`;
- `RLM_CreateUpdateRenewalOpportunities`, `RLM_ConsolidateRenewalOpportunities`, `RLM_RenewalPreflightChecks`, `RLM_RenewalCoveredAssets`;
- `RLM_SyncRenewalQuoteOnOrderActivation`, `RLM_CloseRenewalOpportunityOnQuoteSync`;
- `RLM_Platform_Event_CreateAssetOrderEvent_Stamp_Asset_Renewal_Info`, `RLM_Set_Asset_Parent_From_Relationship`, `RLM_Update_Asset_Pricing_Source_if_Price_Revision`, `RLM_Contract_Activation_Refresh_Pricing_Tables`.

RC-61 and RC-62 deploy flows with their own names, so check for overlap with these before adding auto-renew or renewal-opportunity logic.

**Baseline data [org]:** 0 orders and 0 lifecycle-managed assets. Every asset in a standard demo comes from the storyline.

## 2. Object chain [doc]
```
Quote ← Order (QuoteId)        Contract ← Order (ContractId)
Order ← OrderItem              QuoteLineItem ← OrderItem (QuoteLineItemId)
Asset ← AssetAction ← AssetActionSource → OrderItem
Asset ← AssetStatePeriod       Asset ← Asset (ParentId, RootAssetId)
Asset ← AssetContractRelationship → Contract
```

## 3. Asset fields used by RLM [doc]

| Field | Meaning |
|---|---|
| `HasLifecycleManagement` | Lifecycle-managed asset (the storyline's DONE check counts these) |
| `LifecycleStartDate` / `LifecycleEndDate` | Set by the platform on activation, never by hand |
| `CurrentMrr` | Current monthly recurring revenue |
| `PricingSource` | `PriceBookListPrice` or `LastTransaction` |
| `RenewalTerm` + `RenewalTermUnit` | Renewal default. Unit picklist: `Months`, `Quarterly`, `Semi-Annual`, `Weekly` (new in 264), `Annual` |
| `ParentId` / `RootAssetId` | Bundle hierarchy (root is system-maintained) |

## 4. Renewal term vs selling model [doc]
- Renewal reads `Contract.RenewalTerm2` as a **count of the selling model's pricing term**, and ignores `RenewalTermUnit`.
- `RLM_CreateContractFromQuote` therefore sets `RenewalTerm2` = contract length ÷ (`PricingTerm` × `PricingTermUnit`) of the **first term-defined line**, rounded, minimum 1.
  - Annual: months ÷ 12
  - Semi-Annual: ÷ 6
  - Quarterly: ÷ 3
  - Weekly: days ÷ 7
  - Anything else: months
- **QuantumBit term models** [org]: Term Annual, Term Based - Semi-Annual, Term Based - Quarterly, Term Monthly. For a 12-month contract that gives 1 / 2 / 4 / 12. These values are in `lifecycle.renewalTermBySellingModel` (RC-K7 spec).

## 5. AssetAction categories [doc]
`CategoryEnum` (restricted, not customizable): Initial Sale, Renewals, Upsells, Downsells, Upgrades, Downgrades, Cancellations, Cross-Sells, Swaps, Transfers, Terms And Conditions Changes, Other.

`Subtype` (65.0+): FieldAmendment, Rollback, StartDateAdjustment, SwapIn/Out, TransferFrom/To, UpgradeFrom/To, DowngradeFrom/To.

**Check after a storyline build:** exactly one `Initial Sale` per asset; an amend adds `Upsells`/`Cross-Sells`; a renew adds `Renewals`.

## 6. AssetRelationship [doc]

| Field | Values |
|---|---|
| `AssetRole` | Add-on, Bundle, Set (Bundle = main asset is the bundle parent) |
| `RelatedAssetRole` | Add-on, Bundle, Set, Simple, Variation Parent |
| `RelatedAssetPricing` | IncludedInBundlePrice, NotIncludedInBundlePrice |
| `RelationshipType` | Replacement (default), Upgrade, Crossgrade |

A design-time bundle (`ProductRelatedComponent` Bundle/BundleComponent) becomes a runtime `AssetRelationship` with `AssetRole = Bundle`. QuantumBit bundles such as `QB-COMPLETE` produce a parent asset plus component assets.

## 7. Amend and renew [doc]
- **Never use place for amend, renew or cancel** (RC-K10).
- **`initiateAmendment`** (flow action, `/actions/standard/initiateAmendment`).
  - Inputs: `amendAssetIds`, `amendStartDate`, `quantityChange`, `amendOutputType` (Quote), `amendContractId`, `actionSubtype`.
  - `amendContractId` is optional. Pass it only when every asset in `amendAssetIds` is linked to that contract (`AssetContractRelationship`, created when the contract comes from the quote, as in RC-60); otherwise the call fails with "Asset <id> doesn't belong to <contract id>". Without it, the amendment runs on the assets alone (verified Dec 18, 2026).
  - The account path omits the contract.
- **`initiateRenewal`**.
  - Inputs: `renewAssetIds`, `renewOutputType`, `renewContractId`, `renewStartDate`, `renewEndDate`.
  - Used by `RLM_CreateQuoteFromRenewalOpp` and `RLM_Auto_Renew`.
- **Business APIs:** `POST /connect/revenue-management/assets/actions/amend` and `…/renew`.
- These start a transaction and do **not** write `AssetAction` rows. Activating the resulting order records the action.

## 8. Symptoms → fix

| Symptom | Likely cause | Fix |
|---|---|---|
| Order activated but no assets | Products not assetizable, or `RLM_Submit_Order_on_Activation` inactive or failing | Check `Product2.IsAssetizable` and the flow interview errors |
| Renewal quote term is wrong (for example 12 years) | `RenewalTerm2` set in months while the selling model is Annual | Recompute per section 4 |
| Order created before contract | Scene order broken | Activate the contract first (house rule); set `Order.ContractId` |
| Order dated today instead of the quote start | Expected for a few seconds (`createOrdersFromQuote` has no date input) | RC-60 v4's align flow re-dates it; if it doesn't, check Order.Description and the contract's SourceQuoteId |
| Renewal reused the old contract | The renewal quote inherits the old `Quote.ContractId` | RC-60 v4 (renewals always get a new contract) |
| Renewal contract term wrong | Renewal quotes leave `RLM_TermMonths__c` / `RLM_EndDate__c` blank | Derive the term from the latest term-defined line end (RC-60 v4) |
| Amend Contract says "no active assets" | No `AssetContractRelationship`: the order was attached to a contract not created from the quote | Create the contract from the quote (RC-60); RC-64.1 / RC-64 need these links |
| Dates a day off in scripts | The org's "today" uses the org time zone | Take dates from the quote, not the clock |
| Duplicate `Initial Sale` actions | Assets inserted directly, or the order was activated twice | Rebuild through the order path |
| Amend or renew via place fails | Place doesn't do amend/renew/cancel | Use `initiateAmendment`/`initiateRenewal` or the asset APIs |
| Weekly renewal unit rejected | Pre-264 org | Use Months |
| "Order Start Date can't be earlier than the contract's start date" | Contract starts in the future (quote start in the future) while `createOrdersFromQuote` dates the order today | Start the contract today (RC-60 v3 `fx_Contract_Start`); an already-activated future contract can't be used for today's order |
| A 36-month contract renews for 36 months | RenewalTerm2 set to the term in months | RenewalTerm2 = 1, RenewalTermUnit = Annual (one pricing term of the Term Annual model) |
| "Quote is syncing with uncommitted changes" / order without products | `Opportunity.SyncedQuoteId` set by DML on a test quote | Use the quote picker or Start Sync in the UI |
| Amendment / renewal quote loses the quote's groups | Platform puts all lines in one group | RC-63 Asset Groups (capture on assetization, replay on the new quote); RC-64 to amend selected groups (RC-64.1 amends all assets without groups) |
