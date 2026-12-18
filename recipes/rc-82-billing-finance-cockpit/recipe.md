# RC-82 Analytics · Billing & Finance Cockpit

## Overview
Deploys the billing and finance analytics captured from a Revenue Cloud Billing demo org (Revenue Cloud Billing). Two custom Lightning pages, six standard dashboards and the reports behind them give a demo audience a complete "what was billed, what is open, what is waiting to bill, what needs attention before close" story.

| Surface | What it answers | Reads |
|---|---|---|
| **Accounting & Finance** tab (`AD_Finance_Cockpit`, LWC `adFinanceCockpit`) | Two modes, **Accounting** and **Finance**, with channel filter and drill-through to reports. The sections are Overview KPIs (Billed, Open AR, Overdue, Ready for next run, Draft invoices, Credits to process), Invoices & grouping, Billing & usage, Billing forecast, Receivables & aging (as-of aging), Credits & adjustments, Close & ERP (GL reconciliation, sync exceptions), Reports & dashboards. Finance mode adds ARR movement, bookings, cash-flow projection vs budget and prior year, and YoY. | Invoice, InvoiceLine, Payment, PaymentLineInvoice, CreditMemo(+InvApplication), BillingSchedule, Order, Asset/AssetAction/AssetStatePeriod, UsageBillingPeriodItem, `AD_Finance_Monthly__c`, `AD_Finance_Snapshot__c`, `AD_ERP_GL_Entry__c` |
| **Cash Application** tab (`AD_Cash_Application`, LWC `adCashApplication`) | Unapplied receipts by channel (Lockbox, ACH, Wire, Card), remittance advice, auto-match and apply to open invoices, plus a bank reconciliation tab | Payment, Invoice, `AD_Bank_Statement_Line__c` |
| **Invoice record add-ons** (`adInvoiceControls`, `adInvoiceJournals`) | Approve / post / customer PO / credit request / take payment on the invoice, plus GL journal lines | Invoice, approval processes, `AD_ERP_GL_Entry__c` |
| **Billing & Collections** dashboard | Open AR, cash collected, in collections, credits & write-offs, AR aging, billed vs collected by month, top accounts | `BD_*` reports |
| **Revenue & Product Mix** dashboard | Revenue by product, product mix by month, usage overage, ARR by account / family, billing forecast | `BD_*` reports |
| **Finance Overview**, **Accounting Close**, **Cash & Planning**, **Channel & Business** dashboards | Finance and close views | `FA_*` and Finance/Channel reports |

Screenshots: `finance-cockpit.png`, `cash-application.png`, `billing-collections-dashboard.png`.

## Prerequisites

### Required Connections
- A Salesforce org connection with **Revenue Cloud Billing** enabled (invoices, payments, billing schedules, credit memos in use).

### Other Requirements
- Revenue Cloud standard objects available: Invoice, InvoiceLine, Payment, PaymentLineInvoice, CreditMemo, CreditMemoInvApplication, DebitMemo, Refund, BillingSchedule, BillingForecast, InvoiceBatchRun, CollectionPlan, UsageBillingPeriodItem, AssetAction, AssetStatePeriod.
- `InvoiceLine.RLM_Charge_Type__c` (standard in QuantumBit / RLM demo orgs). It is used by the report type `BD_Invoices_with_Lines`. If the field is missing, remove that column from the report type before deploying.
- Salesforce CLI authenticated to the target org, Python 3, API 65.0+.
- **Recommended:** RC-01 (seed accounts) and RC-60 (Close Won → Order). Billing data comes from activated orders, then billing schedules, then invoice runs.

### Placeholders
| Placeholder | Meaning | Filled by |
|---|---|---|
| `{{ORG_ALIAS}}` | Target org alias | you |
| `REPLACE_WITH_RUNNING_USER@example.com` | Dashboard running user (6 dashboards) | `deploy.sh` (deploying user, or `--running-user`) |
| `REPLACE_WITH_APPROVER@example.com` | Approver on both invoice approval processes (was the source org's CFO user) | `deploy.sh` (deploying user, or `--approver`) |

## Files in this recipe
| File | Purpose |
|---|---|
| `rc82-billing-source.json` | **The complete deployable project** in one file: 262 files (metadata, scripts, seed data, manifest, snippets), with a SHA-256 checksum |
| `unpack.py.txt` | Rename to `unpack.py`. Rebuilds the project folder and verifies the checksum. Shared with RC-80 (reads both bundle layouts) |
| `deploy.sh.txt` | Readable copy of `scripts/deploy.sh`: dependency-ordered deploy, `--validate` check-only mode, permission sets and job scheduling |
| `seed_billing.py.txt` | Readable copy of `scripts/seed_billing.py` (export / load / enrich / recalc) |
| `package.xml` | Manifest |
| `invoice-page-components.md` | How to add the two invoice record components to the org's Invoice page |
| `AD_FinanceCockpitController.cls`, `AD_CashFlow.cls`, `AD_CashApplicationController.cls`, `AD_InvoiceControlsController.cls` | Readable copies of the main Apex |
| `adFinanceCockpit.js`, `adFinanceCockpit.html` | Readable copy of the cockpit component |
| `BD_Billing_Collections.dashboard-meta.xml` | Readable copy of the Billing & Collections dashboard |
| `*.png` | Screenshots from the source org |

### What the bundle contains
| Area | Components |
|---|---|
| Pages | Tabs and FlexiPages `AD_Finance_Cockpit` (label **Accounting & Finance**) and `AD_Cash_Application`. LWC `adFinanceCockpit`, `adAccountBillingSummary`, `adCashApplication`, `adInvoiceControls`, `adInvoiceJournals` |
| Apex (15) | `AD_FinanceCockpitController`, `AD_InvoiceAnalytics`, `AD_RevenueMetrics`, `AD_CashFlow`, `AD_FinanceSnapshotJob`, `AD_CashApplicationController`, `AD_InvoiceControlsController`, `AD_InvoiceJournalsController`, plus 7 test classes |
| Custom objects (4) | `AD_Finance_Monthly__c`, `AD_Finance_Snapshot__c`, `AD_ERP_GL_Entry__c`, `AD_Bank_Statement_Line__c` (+ 3 tabs) |
| Fields on standard objects (15) | Account `AD_Sales_Channel__c`, `AD_Partner_Account__c`, `AD_Default_Customer_PO__c`. Invoice `AD_Approval_Status__c`, `AD_Approval_Amount__c`, `AD_Customer_PO__c`, `AD_Credit_Amount_Requested__c`, `AD_Credit_Approval_Status__c`, `AD_Credit_Reason__c`. Payment `AD_Payment_Channel__c`, `AD_Deposit_Ref__c`, `AD_Lockbox_Batch__c`, `AD_Remittance_Ref__c`, `AD_Remittance_Invoices__c`, `AD_Bank_Reconciled__c` |
| Invoice controls | Approval processes `Invoice.AD_Invoice_Over_300K` (draft over $300K or negative) and `Invoice.AD_Credit_Memo_Approval` (credit request on a posted invoice). Validation rules `AD_Approval_Required_To_Post`, `AD_PO_Locked_After_Posting`. Flows `AD_Invoice_Approval_Amount`, `AD_Invoice_Default_PO` |
| Reporting | 19 `BD_*` report types. 78 reports in 4 folders: Revenue & Billing Analytics (17), Accounting (Billing & ERP) (18), Finance (ARR, Cash & Receivables) (33), Channel & Business (8). 6 dashboards in 2 folders: Revenue & Billing Dashboards, Finance & Billing Analytics |
| Access | Permission sets `AD_Finance_Analytics`, `AD_Cash_Application`, `AD_Billing_Approvals` |
| Job | `AD Finance Snapshot (monthly)`, 02:00 on the 1st (`AD_FinanceSnapshotJob`) |

## Steps

### Step 1: Pre-flight checks
```bash
# Name collisions (bundle versions overwrite existing ones)
sf data query --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName, Type FROM Folder WHERE DeveloperName IN ('Revenue_Billing_Analytics','BD_Accounting_Reports','BD_Finance_Reports','BD_Channel_Reports','Revenue_Billing_Dashboards','BD_Finance_Analytics_Dashboards')"
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT Name FROM ApexClass WHERE Name LIKE 'AD_%'"
# Billing objects in use
sf data query --target-org {{ORG_ALIAS}} -q "SELECT Status, COUNT(Id) FROM Invoice GROUP BY Status"
# Field the report type needs
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName FROM CustomField WHERE TableEnumOrId='InvoiceLine' AND DeveloperName='RLM_Charge_Type'"
```

### Step 2: Unpack
```bash
mv unpack.py.txt unpack.py
python3 -I unpack.py rc82-billing-source.json ./rc82-billing     # expect "Wrote 262 files" and "Checksum OK"
cd rc82-billing
```

### Step 3: Validate (no changes)
```bash
bash scripts/deploy.sh {{ORG_ALIAS}} --validate
```
This is a check-only deploy of the full bundle that runs the 7 test classes. In the source org it validated successfully, with 15/15 tests passing and 89% coverage across the bundle classes. Per class: CashFlow 97%, FinanceCockpitController 90%, FinanceSnapshotJob 100%, InvoiceAnalytics 100%, RevenueMetrics 100%, InvoiceControlsController 64%, CashApplicationController 84%, InvoiceJournalsController 93%.

### Step 4: Deploy
```bash
bash scripts/deploy.sh {{ORG_ALIAS}} [--approver billing.manager@x.com] [--running-user analyst@x.com]
```
Order of the deploy:
1. objects and fields
2. report types
3. Apex (with tests)
4. LWC
5. flows, approval processes, tabs, pages and permission sets
6. report folders and reports
7. dashboard folders and dashboards

After the deploy, the script assigns the 3 permission sets to the deploying user and schedules the monthly snapshot job.

### Step 5: Seed the demo
```bash
# 1) Tag accounts and load the finance series. The finance series covers legacy-ERP history,
#    budget and prior year, the GL and snapshots. Dates are shifted so the newest captured month is the current month.
python3 scripts/seed_billing.py load {{ORG_ALIAS}} --dry-run
python3 scripts/seed_billing.py load {{ORG_ALIAS}} [--tag-billed]
# 2) After the storyline has produced invoices and payments: fill payment channel, deposit and lockbox refs, and the draft invoice PO
python3 scripts/seed_billing.py enrich {{ORG_ALIAS}}
# 3) Rebuild 12 months of actuals, a 6-month projection and today's snapshot from live data
python3 scripts/seed_billing.py recalc {{ORG_ALIAS}}
```
- **The cockpit only includes accounts with `Account.AD_Sales_Channel__c` set**, and it excludes accounts whose names start with `zz`. `load` tags the 22 captured accounts by name (QuantumBit / RC-01 names). `--tag-billed` also tags every account that has invoices as `Direct`.
- Invoices, payments and billing schedules are **not inserted** by the script. They come from the Revenue Cloud flow: order (RC-60), then billing schedules, then an invoice run (Billing › Invoice Batch Runs, or the on-demand **Generate Invoice** action), then payments applied with the standard **Apply Payments on Invoice** action.
- **Cash Application demo:** leave 2–3 processed payments unapplied and put invoice numbers in `AD_Remittance_Invoices__c` (for example `INV-…-000059, INV-…-000064`). They then appear as receipts with remittance advice that **Auto-match** can apply.
- Capture refresh: `python3 scripts/seed_billing.py export <source-org>` rewrites `data/finance-seed.json`.

### Step 6: Post-deploy
1. Add the **Accounting & Finance** and **Cash Application** tabs to the Billing app (App Manager › Billing › Edit › Navigation Items).
2. Add `adInvoiceControls` and `adInvoiceJournals` to the active Invoice record page (`invoice-page-components.md`).
3. Assign the permission sets to other demo users: `sf org assign permset --name AD_Finance_Analytics --target-org {{ORG_ALIAS}} --on-behalf-of {{USERNAME}}`. Repeat for `AD_Cash_Application` and `AD_Billing_Approvals`.
4. **Refresh all 6 dashboards** after seeding. They show their last refresh time (the source org's had been refreshed 21 days earlier).

## How the numbers are calculated
| Measure | Rule |
|---|---|
| Billed | Posted invoices, `TotalAmount` (net of tax), by invoice date. YoY compares with the same 12 months a year earlier (legacy ERP rows in `AD_Finance_Monthly__c` fill history before go-live) |
| Open AR / Overdue (KPI) | Posted invoices with `Balance > 0`; overdue when `DaysInvoiceOverdue > 0` |
| Aging as of a date | Per invoice: `TotalAmountWithTax` − applied payments − applied credits effective on or before the date (unapplications respected). Buckets are Current, 1-30, 31-60, 61-90, 90+ |
| Ready for the next run / Unbilled | Billing schedules with next billing date ≤ today that have not been invoiced, by invoice group |
| Credits to process | Draft credit invoices, posted credit memos not applied, and negative billing for periods already invoiced |
| Cash projection | Open AR expected at max(due, today) + historical average days late, weighted by collectability per bucket (98 / 95 / 85 / 70 / 40%). Future billing steps each ready billing schedule forward by its term and expects payment at 30 days + average days late, at 97% |
| Monthly series | `AD_CashFlow.captureActuals` upserts `A|<metric>|YYYY-MM` rows (Billings, Cash collected, Bookings, AR month-end). Forecast rows are `F|…`. Budget and legacy rows come from the seed |
| Snapshots | `AD_FinanceSnapshotJob.capture(asOf)` writes revenue (`R`) and AR (`A`) rows keyed `date|kind|id` |
| GL reconciliation | `AD_ERP_GL_Entry__c` Salesforce amount vs ERP amount per document. Variance and sync status drive Close & ERP and the ERP exceptions report |

## Reports and dashboards the cockpit links to (all bundled)
Every drill-through in the components resolves by **report name**, so each of these must exist with exactly this name. All 38 are in the bundle. The 6 dashboards in the **Reports & dashboards** section are resolved by DeveloperName: `BD_Billing_Collections`, `BD_Revenue_Product_Mix`, `FA_Finance_Overview`, `FA_Accounting_Close`, `FA_Cash_Planning`, `FA_Channel_Business`. The dashboards' own components reference 62 report usages, and all of those are bundled as well. The other bundled reports (78 in total) are the folder contents that the cockpit lists under its report-folder links.

| Report name (linked) | Folder/DeveloperName |
|---|---|
| FA AR Aging History (Month-End) | `BD_Finance_Reports/FA_AR_Aging_History_MonthEnd_Kfa` |
| FA AR Aging by Channel | `BD_Finance_Reports/FA_AR_Aging_by_Channel_NTr` |
| FA AR Aging by Invoice Date (Month-End) | `BD_Finance_Reports/FA_AR_Aging_by_Invoice_Date_MonthEnd_juc` |
| FA AR Month-End: Year over Year | `BD_Finance_Reports/FA_AR_MonthEnd_Year_over_Year_89a` |
| FA ARR Movement by Category | `BD_Finance_Reports/FA_ARR_Movement_by_Category_72h` |
| FA Backlog by Month | `BD_Finance_Reports/FA_Backlog_by_Month_N8p` |
| FA Billed vs Collected by Channel | `BD_Finance_Reports/FA_Billed_vs_Collected_by_Channel_I3q` |
| FA Billing Forecast by Account | `BD_Finance_Reports/FA_Billing_Forecast_by_Account_tn7` |
| FA Billing Forecast by Product | `BD_Finance_Reports/FA_Billing_Forecast_by_Product_6jl` |
| FA Billing Forecast by Type | `BD_Finance_Reports/FA_Billing_Forecast_by_Type_cmc` |
| FA Billing Schedules by Invoice Group | `BD_Accounting_Reports/FA_Billing_Schedules_by_Invoice_Group_0Ne` |
| FA Billings by Channel | `BD_Channel_Reports/FA_Billings_by_Channel_6TZ` |
| FA Booked, Not Yet Invoiced | `BD_Finance_Reports/FA_Booked_Not_Yet_Invoiced_71d` |
| FA Bookings by Channel & Type | `BD_Channel_Reports/FA_Bookings_by_Channel_Type_NnV` |
| FA Bookings by Month | `BD_Finance_Reports/FA_Bookings_by_Month_D1E` |
| FA Bookings by Order Action | `BD_Finance_Reports/FA_Bookings_by_Order_Action_VN3` |
| FA Budget vs Actual (FY) | `BD_Finance_Reports/FA_Budget_vs_Actual_FY_l0M` |
| FA Cash Forecast (Next 6 Months) | `BD_Finance_Reports/FA_Cash_Forecast_Next_6_Months_mze` |
| FA Cash: Actual vs Budget | `BD_Finance_Reports/FA_Cash_Actual_vs_Budget_lTE` |
| FA Credit Memo Register | `BD_Accounting_Reports/FA_Credit_Memo_Register_8mA` |
| FA Credits to Process | `BD_Accounting_Reports/FA_Credits_to_Process_brX` |
| FA Current MRR and ARR by Channel | `BD_Finance_Reports/FA_Current_MRR_and_ARR_by_Channel_kik` |
| FA DSO (Last 90 Days) | `BD_Finance_Reports/FA_DSO_Last_90_Days_pUJ` |
| FA Deferred Revenue Waterfall | `BD_Finance_Reports/FA_Deferred_Revenue_Waterfall_nPo` |
| FA Deferred Revenue by Account | `BD_Finance_Reports/FA_Deferred_Revenue_by_Account_MNt` |
| FA ERP Sync Exceptions | `BD_Accounting_Reports/FA_ERP_Sync_Exceptions_qcO` |
| FA GL Reconciliation: Salesforce vs ERP | `BD_Accounting_Reports/FA_GL_Reconciliation_Salesforce_vs_ERP_nC7` |
| FA Invoice Journal | `BD_Accounting_Reports/FA_Invoice_Journal_SdC` |
| FA Missing Billing: Overdue (90 days) | `BD_Finance_Reports/FA_Missing_Billing_Overdue_to_Bill_Mwh` |
| FA Open AR by Partner | `BD_Finance_Reports/FA_Open_AR_by_Partner_ZIr` |
| FA Payments and Applications | `BD_Accounting_Reports/FA_Payments_and_Applications_Dnh` |
| FA Pre-Bill: Draft Invoices | `BD_Finance_Reports/FA_PreBill_Draft_Invoices_QCm` |
| FA Reduction & Cancellation Orders | `BD_Accounting_Reports/FA_Reduction_Cancellation_Orders_R76` |
| FA Revenue by Product and Channel | `BD_Channel_Reports/FA_Revenue_by_Product_and_Channel_MNR` |
| FA Unbilled: Pending Billing Schedules | `BD_Finance_Reports/FA_Unbilled_Pending_Billing_Schedules_1WQ` |
| FA Usage Billed by Month | `BD_Finance_Reports/FA_Usage_Billed_by_Month_r23` |
| FA Usage vs Commitment | `BD_Finance_Reports/FA_Usage_vs_Commitment_vXh` |
| FA Write-offs (Bad Debt) | `BD_Accounting_Reports/FA_Writeoffs_Bad_Debt_T12` |

## Verification
1. **Open AR reconciles.** The cockpit's Open AR KPI (All channels, after the page's refresh button) should equal:
   ```bash
   sf data query --target-org {{ORG_ALIAS}} -q "SELECT COUNT(Id), SUM(Balance) FROM Invoice WHERE Status='Posted' AND Balance > 0 AND BillingAccount.AD_Sales_Channel__c != null AND (NOT BillingAccount.Name LIKE 'zz%')"
   ```
2. **Accounts in scope:** `SELECT COUNT() FROM Account WHERE AD_Sales_Channel__c != null` returns 22 or more after `load`.
3. **Monthly series:** `SELECT Scenario__c, COUNT(Id) FROM AD_Finance_Monthly__c GROUP BY Scenario__c` returns Actual, Budget and Forecast rows. The source org had 479 rows.
4. **Reports & dashboards section** of the cockpit lists 6 dashboards and 4 report folders. If fewer appear, a name was changed (see the notes below).
5. **Approval:** a draft invoice over $300,000 can't be posted until it is approved (validation rule), and **Submit for approval** from `adInvoiceControls` routes to the approver.
6. All three surfaces render. Compare with the screenshots.

## Troubleshooting
| Issue | Fix |
|---|---|
| Cockpit shows zeros | No accounts tagged: run `seed_billing.py load` (or `--tag-billed`). Accounts named `zz…` are always excluded |
| Report type deploy: "Could not find field RLM_Charge_Type__c" | Remove that column from `reportTypes/BD_Invoices_with_Lines.reportType-meta.xml`, then redeploy report types and reports |
| Dashboard deploy: unknown running user | Deploy with `deploy.sh`, or replace `REPLACE_WITH_RUNNING_USER@example.com` yourself |
| Approval process deploy: approver not found | Pass `--approver <active username>` |
| "Nothing to submit" on an invoice | It doesn't meet either approval rule: a draft over $300K or negative, or a posted invoice with a credit request |
| Validate shows "Total: 0" tests | Unchanged classes are skipped in a validate against an org that already has them. Run `sf apex run test --class-names AD_FinanceCockpitControllerTest ... --code-coverage` |
| Dashboards empty right after the deploy | Refresh them. They use organization scope, so the running user needs read access to the billing objects |
| Cash Application empty | No unapplied processed payments. See the Cash Application demo note in Step 5 |

## Notes and limitations
- **Names are a contract:** `getLinks()` looks up the 6 dashboard DeveloperNames and the 4 report folder DeveloperNames, and `getReportIds()` matches reports by names starting with `FA ` / `BD `. Don't rename them.
- The seed's account-level rows map by **account name**. Rows for accounts that don't exist in the target load without an account (totals stay correct, per-account drill-down is thinner).
- The approval processes, validation rules and invoice flows change invoice posting behaviour (approval required over $300K and for credits). Leave them out (`approvalProcesses/`, `objects/Invoice/validationRules/`, `flows/`) if the demo shouldn't gate posting.
- Screenshots show the source org's demo company names and figures.

## Rollback
1. Delete the scheduled job: Setup › Scheduled Jobs › *AD Finance Snapshot (monthly)*.
2. Deactivate both approval processes and the 2 validation rules.
3. Deploy a destructive changes manifest built from `manifest/package.xml`, in this order: dashboards, reports and folders first; then pages, tabs and permission sets; then flows and approval processes; then LWC and Apex; then report types; then fields and objects. Seeded rows go with the custom objects. Account and payment tags go with their fields.

## Related recipes
- **RC-80 Analytics · Revenue Dashboards:** ARR movement and ACV (bookings side). RC-82 is the billing and cash side. Their folders and names don't overlap.
- **RC-81 Analytics · ARR & SKU Insights:** current ARR by SKU.
- **RC-60 Lifecycle · Close Won, Contract & Create Order:** produces the orders that billing schedules and invoices come from.
- **RC-01 Data · Demo Org Seed Data:** account names the finance seed maps to.
