# RC-K20 Knowledge · Usage, Rating & Rate Management

Release 264 (API 68.0). This builds on RC-K16 (usage product setup) and is used by RC-21, RC-24 and RC-80.
Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), usage consumption and rate management, reviewed 05fd64ac. Paraphrased. *Verified here* means re-checked on our QuantumBit admin demo org (Dec 18 2026).

## 1. The runtime pipeline
```
anchor asset (with entitlement buckets)
  → record usage            TransactionJournal (Pending, UsageType = UsageManagement)
  → orchestrate             UsageSummary (per resource, per period; drawdown against buckets)
                            → UsageRatableSummary (tier quantity × net unit rate = amount)
                            → liable summary → UsageBillingPeriodItem (OverageAmount, Ready for Invoicing)
```
*Verified here*: Create Empty Summaries → Process Consumption Overages → Create Ratable Summary → Retrieve Net Unit Rates → `Create_Liable_Summary_v4`.

## 2. Rules you can't undo
- **Record usage before the period is orchestrated.** The first orchestration closes every past period on the asset. A closed summary never reopens, and late journals stay *Pending* with no error. In QB orgs the orchestration flow runs **daily at 00:00 UTC**, so record usage on the same day the asset is built.
- **Only past periods settle.** A period is picked up once it ends. Usage in the current period sits *in progress*.
- **Record against the anchor**, never against a commitment.
- Re-testing a period needs a **fresh asset**, ideally on a fresh account. Clearing usage data doesn't reopen a period.

## 3. Product roles (UsageModelType)
| Type | Role | Notes |
|---|---|---|
| **Anchor** | The consumption target that holds the wallet (entitlement buckets) | QB: QB-DB, QB-DB-TOKEN |
| **Pack** | Extra quantity drawn against an anchor's wallet | Must bind to an existing anchor asset, or activation fails ("missing a binding instance") |
| **Commit** (Commit, CommitmentQuantity, CommitmentSpend) | A rate modifier, sold separately | Link it to the anchor afterwards with `UsageCmtAssetRelatedObj`, or it's **inert** (consumption rates at the anchor's rate, with no error). Its usage resource policy may carry **only** the commitment policy |

## 4. Rates
- **Rates live on rate card entries**, not products. An entry names a usage resource, a product, a selling model and a rate unit.
- A rate card does nothing until a **price book rate card** points at it.
- **Base** cards hold a flat per-unit rate. **Tier** cards hold range-based adjustments. Entries start Draft; finish them before activating, because active entries allow only limited edits.
- *Verified here*: tiered rates move with volume. Data Storage rated at 15.00/TB for 50 TB and 18.00/TB for 150 TB; Compute at 0.005/min for 5,000 and 0.006/min for 15,000.
- **Rating procedures:** clone the Default or Negotiable template, Simulate, then activate. *Rating Setting* is always the first element.
- **Rating reads decision tables.** After any change to rate data, refresh them and wait for completion (RC-K2 wait rule). Rating tables have no runtime refresh.
- Attribute-based rate cards aren't supported for usage.

## 5. Reading the numbers correctly
- `UsageSummary.ConsumptionUnits` is what was used. `DebitedUnits` is what was drawn from a grant. `OverageUnits` is anything beyond the grant. With no included grant, all usage is overage. (*Verified here.*)
- `UsageRatableSummary.TotalAmount` = `TierQuantity` × `NetUnitRate`. A non-zero `OverageQuantity` on ordinary rows means "beyond the included allowance", **not** commitment exhaustion.
- `UsageBillingPeriodItem.OverageAmount` is the billable figure (*Ready for Invoicing*). Some builds bill overage as 0 when there is no commitment, through a liable-summary procedure issue. If `OverageAmount` is 0 while the rated summary is non-zero, that's the cause.
- Key waits on batch-job **status**, not names. Job names changed between releases (the 262 `_v3` names are gone in 264).

## 6. Read-back
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Status, COUNT(Id) n FROM TransactionJournal WHERE UsageType = 'UsageManagement' GROUP BY Status"
sf data query -o {{ORG_ALIAS}} -q "SELECT BatchJobDefinitionName, Status FROM BatchJob WHERE CreatedDate = TODAY AND Status NOT IN ('Completed','Failed','Canceled','CompletedWithFailures')"
sf data query -o {{ORG_ALIAS}} -q "SELECT UsageResource.Name, StartDateTime, TierQuantity, NetUnitRate, TotalAmount, Status FROM UsageRatableSummary WHERE AssetId = '<ASSET_ID>' AND TierQuantity > 0"
sf data query -o {{ORG_ALIAS}} -q "SELECT UsageResource.Name, StartDateTime, OverageQuantity, OverageAmount, Status FROM UsageBillingPeriodItem WHERE AssetId = '<ASSET_ID>' AND TotalUsedQuantity > 0"
```
