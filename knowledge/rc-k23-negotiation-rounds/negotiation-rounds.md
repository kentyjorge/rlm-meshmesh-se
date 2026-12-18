# RC-K23 Knowledge · Negotiation Rounds & Quote Cloning

Release 264 (API 68.0). Used by RC-65, RC-41 and RC-42.
Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), quote negotiation rounds, reviewed 05fd64ac. Paraphrased. *Verified here* means re-checked on our QuantumBit admin demo org (Dec 18 2026).

## 1. Model
- **One round = one quote**, deep-cloned from the previous round on the **same opportunity**. The clone starts in Draft.
- **Clone API:** `POST /connect/rev/sales-transaction/actions/clone`. For a whole quote, pass the quote id as both `salesTransactionId` and `recordIds[0]`. The `deepCloneSalesTransaction` invocable may not be available. (*Verified here.*)
- **For ramps:** clone only the last segment group, with `lineScope` (see RC-K10 / RC-31).

## 2. What carries over
| Carries over | Doesn't carry over or changes |
|---|---|
| Opportunity, groups, lines, line discounts | **Name** becomes "‹name› Copy" (*verified*) |
| Product, quantity, price book entry | `Description`, `ExpirationDate` come back blank (*verified*) |
| | Custom header picklists come back at their default; checkboxes come back false |
| | **Attributes:** a line with no attribute row can gain the **default** row. Attribute-based pricing then re-prices the line (*verified*: Additional API gained `Type = Flex`, and its total dropped from 25,500 to 17,000) |
| | Approval submissions and work items |

The reason: a clone is **rebuilt from the quote's context definition**, so anything the definition doesn't map comes back at its default.

## 3. Approvals per round
Each round is **approved from scratch**. The clone has no submission and the approval status field is blank, and submitting it creates a new submission while the source's stays as it was. Smart Approvals skip already-approved steps **only on a resubmission of the same quote**, never across rounds.

## 4. Sync and order
- **Only one quote syncs per opportunity.** Syncing a new round unsyncs the previous one.
- With **Asynchronous Opportunity Sync** on (QB builds), use the `syncQuoteOpportunity` action, or the build's Sync to Opportunity flow. Writing `Opportunity.SyncedQuoteId` directly marks the quote as syncing but copies no lines, and Create Order then refuses it ("currently syncing … uncommitted changes"). (*Verified here*: the action synced and created the opportunity products immediately.)
- Sync runs quote → opportunity only. It flattens bundles and drops attributes.
- **Order of operations for the winner:**
  1. Status and other edits.
  2. Sync.
  3. Create Order.

  An edit after the sync can block Create Order briefly; retry after about 15 seconds.

## 5. Internal-only rounds
These aren't a platform feature. Design a gate (a flag plus validation on status change, sync, document generation and order) and test each gate. A clone of an internal round comes back **unflagged**.

## 6. Checklist per round
1. `CalculationStatus` settled.
2. Name set to "‹deal› – Round N".
3. Header fields restored.
4. Attributes equal to the source.
5. Totals checked by hand (quantity × price × (1 − discount)).
6. Approval submitted if needed.
7. Only the current customer-facing round is synced.
