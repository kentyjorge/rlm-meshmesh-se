# RC-K28 Knowledge · Revenue Cloud Business APIs (field-tested calls)

Release 264, paths relative to `/services/data/v68.0`. This extends RC-K10 (sales transaction patterns) with the calls validated in RC-67/84/24/65/85/66 (Dec 2026).
Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), business APIs and measured recipes, reviewed 05fd64ac, plus our validation runs. Paraphrased.

## General rules
- Resource families include `/connect/rev/…`, `/connect/revenue-management/…`, `/commerce/…`, `/revenue/…` and `/actions/standard/…`. Use each endpoint's own family.
- **Many calls return HTTP 200 on failure.** Always check the body: `errorResponse`, `isSuccess`, `success`, `output.success`, `errors`.
- **Many calls are asynchronous.** Poll the record state (`CalculationStatus`, `Status`) and never trust the immediate response.
- Pricing computes prices. Don't write price book entries or line prices around it.
- Endpoints gone in 264 (they return NOT_FOUND): `/commerce/sales-transactions/actions/place`, `/commerce/quotes/actions/create-order`, `/connect/revenue-management/orders/actions/activate`.

## Quote, order, asset
| Step | Call | Notes |
|---|---|---|
| Create or update a quote | `POST /connect/rev/sales-transaction/actions/place` with `{pricingPref, configurationPref, graph:{graphId, records:[{referenceId, record:{attributes:{type, method:"POST" or "PATCH", id?}, …}}]}}` | `@{refQuote.id}` wires children. Line fields depend on the selling model (RC-67). PATCH with `pricingPref: Force` reprices |
| Clone a quote or round | `POST /connect/rev/sales-transaction/actions/clone` `{salesTransactionId, recordIds:[quoteId]}` | Rename the clone, restore its header fields, align attributes (RC-65) |
| Sync to opportunity | `POST /actions/standard/syncQuoteOpportunity` `{"inputs":[{"quoteId":…}]}` | Never write `SyncedQuoteId` |
| Create order | `POST /actions/standard/createOrdersFromQuote` `{"inputs":[{"quoteId":…}]}` | Asynchronous: poll for the order |
| Activate order | Update `Order.Status` to `Activated` (and `EffectiveDate`) | There's no Connect resource for this. Activation creates assets, billing schedules and DRO plans |
| Amend | `POST /connect/revenue-management/assets/actions/amend` | `amendmentStartDate` is a **dateTime**; there's no price book field |

## Billing
| Step | Call | Notes |
|---|---|---|
| Generate invoices | `POST /commerce/invoicing/invoices/collection/actions/generate` `{"billingScheduleIds":[…],"action":"Draft","invoiceDate":"YYYY-MM-DD","targetDate":"YYYY-MM-DD"}` | Asynchronous. Rejected entirely if any schedule has already been billed past the target |
| Post | `POST /commerce/invoicing/invoices/collection/actions/post` `{"invoiceIds":[…]}` | Retry once on an empty response |
| Preview | `POST /commerce/invoicing/invoices/collection/actions/preview` | No invoice is created |
| Credit | `POST /commerce/invoicing/invoices/{id}/actions/credit` `{"type":"POSTED","taxStrategy":"Calculate",…,"invoiceLines":[{"invoiceLineId","amountToCredit"}]}` | Use `Calculate` for partial credits |
| Void invoice | `POST /commerce/invoicing/invoices/{id}/actions/void` | Most recent first; not for settled invoices |
| Unapply credit | `POST /commerce/invoicing/credit-memo-inv-applications/{id}/actions/unapply` | Required before voiding a credit memo |
| Void credit memo | `POST /commerce/billing/credit-memos/{id}/actions/void` | Creates a balancing debit memo |
| Apply payment | `POST /commerce/billing/payments/{id}/actions/apply` `{"appliedToId", "amount", "effectiveDate":"…T00:00:00.000Z"}` | Invoice or line id depending on the application level |
| Write off | `POST /commerce/invoicing/invoices/actions/write-off` `{"invoices":[{"invoiceId","reasonCode","reason"}]}` | Needs reason-code picklist values |

## Usage
| Step | Call | Notes |
|---|---|---|
| Record usage | The QB build's `RLM_UsageUploaderController.bulkUploadUsage(assetId, entries)` (Apex) | Past periods only; before orchestration (RC-24) |
| Orchestrate | `RLM_UsageOrchestrationController.startOrchestration('RLM_OrchestrateUsageManagement')` | Poll batch-job **status**, not names |

## Fulfillment
- Plans are generated at activation. Advance manual steps by completing their **Tasks** (`Task.Status = Completed`). Milestones can auto-complete (RC-66).

## Read-back habit
After every mutating call: query the record's state, compare it with what you expected, and stop on any unexpected value. That's the "read-back passes" hard rule in RC-00.
