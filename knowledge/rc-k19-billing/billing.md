# RC-K19 Knowledge · Billing: Setup Decisions & Operations

Release 264 (API 68.0). Used by RC-67, RC-84, RC-82 and RC-85.
Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), billing setup and billing operations, reviewed 05fd64ac. Paraphrased. *Verified here* means re-checked on our QuantumBit admin demo org (Dec 18 2026).

## 1. Where billing starts
- **Billing starts at order activation.** The order-to-billing-schedule automation turns each billable order line into a `BillingSchedule` in a `BillingScheduleGroup`, with status *Ready for Invoicing*. (*Verified here*: 10 activated orders created 11 schedules.)
- Orders need a **bill-to contact, billing address and shipping address**, or activation fails. (*Verified here.*)
- **Invoices come from schedules, not orders.** A run picks schedules whose next billing date is on or before the target date.

## 2. Line fields: frequency, treatment, selling model
| Selling model | Billing frequency | End date | Notes |
|---|---|---|---|
| One-time | None, or **Milestone Plan** (with a milestone treatment) | Not allowed | Bill services in milestones on a one-time model |
| Evergreen | Required | Not allowed | |
| Term Defined | **Required** (Place doesn't default it) | Required | |

- Billing frequency is separate from the pricing term. When they differ, billing prorates the line over whole and partial periods.
- **A frequency that differs from the pricing term needs a billing treatment on the line that is Active and has `CanChangeBillingFrequency`.** A frequency equal to the term (Annual on Term Annual) needs no such treatment. The safest demo choice is to match them. (*Verified here*: in this org all three USD treatments have the flag on.)
- The field is `QuoteLineItem.BillingFrequency`, `OrderItem.BillingFrequency2` or `AssetStatePeriod.BillingFrequency`. `Asset` has none.

## 3. Choosing how invoices are produced
| Need | Use |
|---|---|
| Regular cycle for many accounts | Invoice **batch scheduler** (App Launcher → Billing Batch Schedulers). At most 30 active; 2,000 lines per invoice |
| Bill one customer now | **Generate Invoices** quick action on the account (add it to Order by hand) |
| Another system or a script triggers invoicing | **Invoice Creation API**: `…/invoices/collection/actions/generate`, then `…/post` (*verified here*) |
| Show the next invoice without creating it | **Preview**: up to 2 periods, 200 schedules |

- **Draft vs posted** is chosen per run. Estimated tax applies on drafts; actual tax is calculated on posting.
- Before the first run, **convert synchronous automation** (record-triggered flows or Apex triggers on billing objects). These can stall invoices in *Draft In Progress*, *Posting In Progress* or *Error*.
- The invoice date is stamped on the invoice and drives tax. The due date follows payment terms (+30 days *verified here*).

## 4. Payments, credits and corrections
- The **application level** (header/invoice or line) and the rule order are Billing Settings, and they change what a balance means. The apply API tells you which level the org expects. (*Verified here*: this QB org applies at invoice level; upstream measured line level on another build.)
- A test payment can be created directly as a record (`Status` Processed, `Type` Sale, `ProcessingMode` External) with no gateway. The apply call's `effectiveDate` is a **dateTime**.
- **Partial credit:** `…/invoices/{id}/actions/credit` with `taxStrategy: "Calculate"`. `CopyFromInvoiceLine` copies the whole line's tax. (*Verified here*: a 2,000 credit became 8,000.)
- **Credit before payment.** A credit plus its tax may not exceed the open balance.
- **Undo a credit memo:** unapply it (`…/credit-memo-inv-applications/{id}/actions/unapply`), then void it (`…/credit-memos/{id}/actions/void`, which creates a balancing debit memo).
- **Void, don't delete, a posted invoice.** Voids run most recent first. An invoice already settled by credits, payments or write-offs can't be voided; credit or write it off instead.
- Credit API failures return **HTTP 200** with `success: false`. Always check the body.

## 5. Tax and legal entity
- Tax is chosen per product: tax policy → treatment → engine, and engines can be mixed. (*Verified here*: the QB build taxed USD lines at 10%.)
- The **legal entity** is the accounting key. It's required for financial accounting, selects tax treatments when the policy says so, and owns journals and accounting periods. The QB build ships seven (US, Canada, EU, UK, Australia, Switzerland, Japan).

## 6. Lifecycle changes on billed assets
- Each amendment, cancel or renewal line gets **its own schedule** starting at the effective date. A reduction or cancel adds a **negative** schedule and sets `CancellationDate` on the original.
- Invoice through today **before** a change, then invoice only the **new** schedules after it. Generate rejects the whole request if any schedule in it has already been billed past the target date.
- A **negative invoice posts as a credit memo** referencing it. The invoice `Balance` settles a moment after the memo appears.

## 7. Read-back per stage
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Status, COUNT(Id) n FROM BillingSchedule GROUP BY Status"
sf data query -o {{ORG_ALIAS}} -q "SELECT InvoiceNumber, Status, InvoiceDate, DueDate, TotalAmountWithTax, Balance FROM Invoice ORDER BY CreatedDate DESC LIMIT 20"
sf data query -o {{ORG_ALIAS}} -q "SELECT CreditMemoNumber, Status, TotalAmountWithTax, TotalTaxAmount, Balance FROM CreditMemo ORDER BY CreatedDate DESC LIMIT 10"
sf data query -o {{ORG_ALIAS}} -q "SELECT Amount, Balance, Status FROM Payment ORDER BY CreatedDate DESC LIMIT 10"
```
