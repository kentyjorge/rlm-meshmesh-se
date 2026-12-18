# RC-85 Billing · Collections Run (collection plans, promise to pay, dispute)

> **Status: validated** on a QuantumBit admin demo org (Release 264, Dec 18 2026). The run created three collection plans on the overdue invoices from RC-84, one promise to pay, and one dispute case. The org's case automation opened a collections case per plan. It adds **no configuration**. Write-off is documented, but it needs reason-code values this org lacks (see the optional step).
> Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), collections, reviewed 05fd64ac. The script is rewritten for this recipe.

## Overview
Demo story: "Finance sees overdue receivables. A collections specialist works three accounts:
- a high-risk account 289 days past due;
- a large account that agrees a three-instalment **promise to pay**;
- a small balance the customer **disputes**."

Billing collections gives you the objects, but **doesn't run the plan for you**. `DaysPastDue`, `Duedate` and `InitialDueAmount` are entered, and the script computes them from the invoices. Plan items link the invoices, and `TotalInvoiceBalance` rolls up automatically.

## Prerequisites
- **Posted, overdue invoices**, for example from RC-84 (invoice dates in the past and balances open).
- `CollectionPlanReason` rows. The QB build seeds five: Missed payments, Bounced checks, High-risk borrower, Deceased account, Bankruptcy.
- A contact on each account.

## Files
- `collections_run.py.txt`: rename it to `.py` and run it with `python3`. It writes a JSON manifest.
- `plan.example.json`: the validated plan, with invoice numbers from the RC-84 run. Replace them with yours.

## Steps

### Step 1: Pre-check (read-only)
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT InvoiceNumber, BillingAccount.Name, DueDate, Balance FROM Invoice WHERE Status = 'Posted' AND Balance > 0 AND DueDate < TODAY ORDER BY DueDate"
sf data query -o {{ORG_ALIAS}} -q "SELECT Name FROM CollectionPlanReason"
sf data query -o {{ORG_ALIAS}} -q "SELECT ApiName, IsActive FROM FlowDefinitionView WHERE ApiName IN ('RLM_Create_Case_for_Collection','RLM_Create_Promise_to_Pay','RLM_Close_Collection_Plan_and_Associated_Cases')"
```

### Step 2: Run
```bash
python3 collections_run.py --org {{ORG_ALIAS}} --plan plan.json
```
Per plan item, the script does the following:
1. Creates the `CollectionPlan` (account, contact, reason, risk indicator, oldest due date, days past due, initial due amount, `UsageType` Billing, max 3 promises).
2. Creates one `CollectionPlanItem` per invoice.
3. Optionally creates a **promise to pay**: a `PaymentSchedule` (Type PromiseToPay, UsageType CollectionPlan, Status Draft, referencing the plan) with **1–3** `PaymentScheduleItem` instalments, then sets `PromiseToPayCount`.
4. Optionally creates a **dispute** `Case` on the account, which references the plan and invoices.

### Step 3 (optional, configuration): Write-off and plan status
- **Write-off:** `POST /commerce/invoicing/invoices/actions/write-off` with `{"invoices":[{"invoiceId":…,"reasonCode":…,"reason":"Bad Debt"}]}`. The field is `reason`, not `description`. It **fails** while the Credit Memo / Debit Memo `ReasonCode` picklists are empty. They are empty in QB builds, this org included, so add values first. After a write-off, no further credits or payments can be applied to that invoice.
- **Plan status:** `CollectionPlan.Status` and `CollectionPlanSegment` picklists are empty in QB builds, so a plan's status stays blank. Add values (e.g. Active, Pending, Closed) if the demo needs a status.
- **Closing plans:** the shipped close flow (`RLM_Close_Collection_Plan_and_Associated_Cases`) is **inactive**. Setting `IsClosed`/`ClosedDate` by hand fires nothing.

## Verification (org read-back)
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Name, Account.Name, Duedate, DaysPastDue, InitialDueAmount, TotalInvoiceBalance, OverdueRiskIndicator, CollectionPlanReason.Name, PromiseToPayCount FROM CollectionPlan"
sf data query -o {{ORG_ALIAS}} -q "SELECT CollectionPlan.Name, Invoice.InvoiceNumber, Invoice.Balance FROM CollectionPlanItem"
sf data query -o {{ORG_ALIAS}} -q "SELECT Status, TotalRequestedAmount, (SELECT TargetPaymentProcessingDate, RequestedAmount FROM PaymentScheduleItems) FROM PaymentSchedule WHERE Type = 'PromiseToPay'"
sf data query -o {{ORG_ALIAS}} -q "SELECT CaseNumber, Account.Name, Subject FROM Case WHERE CreatedDate = TODAY"
```
Validated run:

| Plan | Account | Invoices | Days past due | Balance | Risk | Extra |
|---|---|---|---|---|---|---|
| CP-000000001 | Apex Dynamics | 1 | 289 | 33,000 | High | Escalation story |
| CP-000000002 | Infinitech | 2 | 184 | 80,300 | Medium | Promise to pay: 30,000 (Jan 15), 25,000 (Feb 15), 25,300 (Mar 15) |
| CP-000000003 | Global Media | 1 | 319 | 2,064 | Low | Dispute case |

The active flow `RLM_Create_Case_for_Collection` also opened one "‹Account› Collections Case" per plan automatically.

## Things to know
- **Billing keeps its own payment schedules.** Every posted invoice already has a `PaymentSchedule` with a blank Type. Filter promise queries on `Type = 'PromiseToPay'`.
- **Collection plan `BillingAccountId` isn't an Account lookup.** It points to a separate billing-account object. Set `AccountId`.
- **The promise-to-pay screen flow** (`RLM_Create_Promise_to_Pay`) is plan-level and defaults to the plan's total balance. Creating the records directly, as here, gives the same structure headlessly.
- **Access:** the collections specialist permission needs the Billing Advanced licence, and the managed specialist set has no Case, Payment or Task access. For a persona-based demo, see RC-K25.

## Cleanup
Plans, items, promise schedules and cases can be deleted, and their ids are in the manifest. Invoices and payments stay; they're RC-84's history.

## Notes
- Feeds: RC-82's collections panels (open plans, promises, disputes).
- Concepts, object model and permissions: RC-K25.
