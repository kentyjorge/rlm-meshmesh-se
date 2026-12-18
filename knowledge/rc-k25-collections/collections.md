# RC-K25 Knowledge · Collections (Billing)

Release 264 (API 68.0). Used by RC-85, RC-84 and RC-82.
Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), collections, reviewed 05fd64ac. Paraphrased. *Verified here* means re-checked on our QuantumBit admin demo org (Dec 18 2026).

## 1. Object model
| Object | What it is | Notes |
|---|---|---|
| `CollectionPlan` | Per-account work item | `AccountId` is the account. `BillingAccountId` points to a separate billing-account object, **not** Account (*verified*). `TotalInvoiceBalance` is read-only and rolls up from items (*verified*) |
| `CollectionPlanItem` | One invoice on a plan | Up to 10 invoices per run in the UI. Failures go to Revenue Transaction Error Logs |
| `CollectionPlanReason` | Why the plan exists | The QB build seeds 5 (*verified*) |
| `PaymentSchedule` (Type **PromiseToPay**, UsageType CollectionPlan) + `PaymentScheduleItem` | Promise to pay: **1–3 instalments**, summing to at most the balance | Billing also creates a payment schedule per invoice with a **blank Type**, so filter on Type (*verified*) |
| `Case` | Collections case or dispute | The QB flow `RLM_Create_Case_for_Collection` (active) opens one case per new plan (*verified*) |

## 2. The platform doesn't run the plan
- `DaysPastDue` isn't calculated, and `InitialDueAmount` isn't set. Enter them (*verified*). Plain DML on `DaysPastDue`, `PromiseToPayCount`, `IsClosed` and `ClosedDate` is accepted and fires nothing.
- `Status` and `CollectionPlanSegment` picklists are **empty** in QB builds (*verified*), so status stays blank until an admin adds values.
- The plan-closing flow ships **inactive** (*verified*).
- Nothing seeds `CollectionPlan` rows. Collections demos need data you create (RC-85).

## 3. Write-offs, late fees, disputes
- **Write-off:** `POST /commerce/invoicing/invoices/actions/write-off` with `invoices[{invoiceId, reasonCode, reason}]`. Use `reason`; `description` is rejected. It fails while the Credit/Debit Memo `ReasonCode` picklists are empty (they are in QB builds, *verified* empty here). After a write-off, no more credits or payments can be applied.
- **Late fee:** the shipped screen flow creates a debit memo but, as shipped, leaves required fields unset and ignores the entered amount. Run it in the UI and read the debit memo, or create the debit memo directly (AccountId, Status, InvoiceGenerationStatus required).
- **Disputes:** full Dispute Management needs Unified Catalog service-process templates and Billing Settings → Manage Billing Disputes. For a demo, a `Case` linked to the account and plan tells the story (RC-85).
- **Dunning** runs as DRO orchestration. Campaign emails need Data 360 and Marketing Cloud; emails can also be sent from the plan record.

## 4. Access and personas
- The **collections specialist** user permission needs the **Billing Advanced** licence.
- The managed specialist permission set grants **no** Case, Payment, Task or DebitMemo access. Add grants by task.
- The console's progress chart needs field access to `CollectionPlanItem.InitialDueAmount`, which no shipped set grants.
- In UIs, show "Unavailable" for a refused read, not 0. Only an absent feature (checked by describe) is a real 0.

## 5. Read-back
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Name, Account.Name, DaysPastDue, InitialDueAmount, TotalInvoiceBalance, OverdueRiskIndicator, PromiseToPayCount FROM CollectionPlan"
sf data query -o {{ORG_ALIAS}} -q "SELECT CollectionPlan.Name, Invoice.InvoiceNumber, Invoice.Balance FROM CollectionPlanItem"
sf data query -o {{ORG_ALIAS}} -q "SELECT TotalRequestedAmount, (SELECT TargetPaymentProcessingDate, RequestedAmount FROM PaymentScheduleItems) FROM PaymentSchedule WHERE Type = 'PromiseToPay'"
```
