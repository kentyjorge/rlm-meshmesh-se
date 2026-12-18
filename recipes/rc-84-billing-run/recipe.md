# RC-84 Billing · Billing Run (schedules → invoices → payments → credits)

> **Status: validated** on a QuantumBit admin demo org (Release 264, Dec 18 2026). The run produced 11 posted invoices, 7 payments and 1 credit memo, invoiced from the billing schedules RC-67 created, with a realistic receivables mix for RC-82 and RC-85. It adds **no configuration**: it uses the shipped billing treatments, legal entities, tax and the order-to-billing-schedule automation.
> Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), billing setup and billing operations, reviewed 05fd64ac. The script is rewritten for this recipe.

## Overview
In a QuantumBit org, **billing schedules are created automatically when an order activates** (one schedule and one schedule group per billable line, status *Ready for Invoicing*). This recipe turns those schedules into a billing story:

1. **Generate** invoices (Draft) per schedule, with the invoice date set to the schedule's billing date. Older invoices therefore fall due in the past, which gives you real overdue balances.
2. **Post** them. Posting calculates the actual tax.
3. Optionally **credit** part of an invoice (goodwill credit memo).
4. **Pay** in full or in part, or leave unpaid.

## Prerequisites
- Activated orders with billing schedules in *Ready for Invoicing*, for example from RC-67.
- An active legal entity and tax setup. The QB build ships both: the run taxed USD lines at 10%.
- Know your org's **payment application level** (Billing Settings). This org applies at **invoice (header) level**; other builds apply at **invoice line** level. The script detects the level and handles both.
- Python 3 and the Salesforce CLI.

## Files
- `billing_run.py.txt`: the driver (rename to `.py`). It takes a dry-run flag and writes a JSON manifest.
- `plan.example.json`: the validated plan shape. Fill in the schedule ids from the pre-check query.

## Steps

### Step 1: Pre-check (read-only)
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Id, BillingAccount.Name, NextBillingDate, TotalAmount, Status FROM BillingSchedule WHERE Status = 'ReadyForInvoicing' ORDER BY BillingAccount.Name"
sf data query -o {{ORG_ALIAS}} -q "SELECT Name, Status FROM LegalEntity"
```
If there are no schedules, confirm the orders are **activated** and that the order-to-billing-schedule automation is on.

### Step 2: Write the plan
One item per schedule, with these fields:
- `pay`: `full`, `partial:<amount>` or `none`
- `credit`: an amount, or 0
- `invoice_date`: optional; it defaults to the schedule's next billing date

For a collections demo, leave a few older invoices unpaid, pay one partially, and credit one.

### Step 3: Dry run, then run
```bash
python3 billing_run.py --org {{ORG_ALIAS}} --plan plan.json --dry-run
python3 billing_run.py --org {{ORG_ALIAS}} --plan plan.json --manifest rc84-manifest.json
```

## API calls used (Release 264)
| Step | Call | Notes |
|---|---|---|
| Generate | `POST /commerce/invoicing/invoices/collection/actions/generate` `{"billingScheduleIds":[…],"action":"Draft","invoiceDate":"YYYY-MM-DD","targetDate":"<today>"}` | Generation is asynchronous, so poll for the new Draft invoice. Send only schedules due on or before the target date, or the whole request is rejected |
| Post | `POST /commerce/invoicing/invoices/collection/actions/post` `{"invoiceIds":[…]}` | An empty response was seen once and the retry posted cleanly. The script retries once |
| Credit | `POST /commerce/invoicing/invoices/{id}/actions/credit` `{"type":"POSTED","taxStrategy":"Calculate","taxEffectiveDate":…,"effectiveDate":…,"invoiceLines":[{"invoiceLineId":…,"amountToCredit":2000}]}` | See the rules below on tax strategy and order |
| Payment | Create a `Payment` record (`Status` Processed, `Type` Sale, `ProcessingMode` External), then `POST /commerce/billing/payments/{id}/actions/apply` `{"appliedToId":<invoice or line id>,"amount":…,"effectiveDate":"YYYY-MM-DDT00:00:00.000Z"}` | `effectiveDate` must be a **dateTime**. `appliedToId` must be an invoice or a line, depending on the application level |

## Rules learned in validation
- **Credit before payment.** A credit plus its tax may not exceed the open balance. A credit attempted after a full payment fails ("Adjust the credit and tax amounts…").
- **Use `taxStrategy: "Calculate"` for partial credits.** `CopyFromInvoiceLine` copies the **entire** line's tax: a 2,000 credit on a 60,000 + 6,000 tax line produced an 8,000 credit memo. `Calculate` produced 2,000 + 200.
- **Credit API failures come back as HTTP 200** with `success: false` inside `output`. Check the body, not just the status code.
- **Reversing a wrong credit memo:**
  1. Unapply it first (`POST /commerce/invoicing/credit-memo-inv-applications/{id}/actions/unapply`).
  2. Then void it (`POST /commerce/billing/credit-memos/{id}/actions/void`, which creates a balancing debit memo).

  A void is refused while the memo is still applied.
- **Payment application level differs by org.** The apply call tells you which level the org expects ("Specify an InvoiceId…" or "…InvoiceLineId…").
- Invoices take their **invoice date from the plan**, and the due date follows the payment terms (+30 days here). Back-dated invoices therefore create overdue balances without any date hacking.
- Don't delete posted invoices. Void them (this creates a credit memo) or credit them.

## Verification (org read-back)
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT BillingAccount.Name, InvoiceNumber, InvoiceDate, DueDate, TotalAmountWithTax, Balance FROM Invoice WHERE CreatedDate = TODAY ORDER BY InvoiceNumber"
sf data query -o {{ORG_ALIAS}} -q "SELECT CreditMemoNumber, Status, TotalAmountWithTax, TotalTaxAmount FROM CreditMemo WHERE CreatedDate = TODAY"
sf data query -o {{ORG_ALIAS}} -q "SELECT Status, COUNT(Id) n FROM BillingSchedule GROUP BY Status"
```
Validated run (Dec 18 2026):

| Account | Invoices | Paid | Open balance | Story |
|---|---|---|---|---|
| Acme | 2 | 2 | 0 | Clean payer |
| Apex Dynamics | 2 | 0 | 37,785 (33,000 overdue since Mar; 4,785 not yet due) | Overdue account |
| Global Media | 2 | 1 full, 1 partial (1,500) | 2,064 overdue | Partial payment |
| Infinitech | 4 | 2 | 80,300 overdue (includes a 2,200 goodwill credit) | Large overdue, credit issued |
| salesforce.com | 1 | 1 | 0 | Clean payer |

All 11 schedules ended *Completely Billed*. Seven payments totalled 156,864.

## Cleanup
Posted invoices, payments and credit memos are financial records. To reverse them, void or credit; don't delete. Records from this run carry "RC-84" in credit descriptions, and their ids are in the manifest.

## Notes
- Feeds RC-82 (finance cockpit) and RC-85 (collections on the overdue invoices).
- Billing setup decisions and operations reference: RC-K19.
