# RC-K27 Knowledge · Troubleshooting Triage

Release 264 (API 68.0). This is a symptom → cause → fix table across the library. Each row points to the recipe or article with the detail.
Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), troubleshooting, plus failures met while validating RC-67/84/24/65/85/66 (Dec 2026). Paraphrased.

## Quoting and orders
| Symptom | Likely cause | Fix |
|---|---|---|
| Place Sales Transaction returns HTTP 200 but the quote has no lines | Per-record errors come back in `errorResponse`, and the quote is still created | Check `errorResponse`/`isSuccess`; confirm the quote has lines (RC-67) |
| `createOrdersFromQuote`: "calculation status of the quote is invalid" | Ordered while pricing was still running | Wait for `Quote.CalculationStatus` to be *CompletedWithPricing/Tax* |
| `createOrdersFromQuote`: "currently syncing … uncommitted changes" | `Opportunity.SyncedQuoteId` was written directly, or the quote was edited after sync | Use the `syncQuoteOpportunity` action; edit, then sync, then order; retry after about 15 s (RC-65, RC-K23) |
| Create Order: "currently syncing … uncommitted changes" right after creating a contract | `createContract` touched the synced quote; waiting doesn't clear it | Call `syncQuoteOpportunity` again, then create the order (*verified*, RC-K26) |
| Create Order: "prices aren't updated… Reprice All" right after creating a contract | A contract pricing option that writes item prices set `ValidationResult = TransactionIncomplete` | One Force reprice before ordering (RC-K26) |
| Order activation `FAILED_ACTIVATION` "Enter the shipping address and bill to contact" | The account has no shipping address or contact (QB reseller accounts) | Use accounts with both, or add them (RC-67) |
| A cloned round prices differently from its source | The clone added a default attribute row, and attribute-based pricing applied | Align attributes with the source before repricing (RC-65) |
| A non-admin's first quote with configuration rules fails `UNKNOWN_EXCEPTION`; it works after an admin quotes | Constraint-solver cache empty on a template-spun org, or models activated by an `IsActive` update | Run one admin configure, or cycle the model through the constraint-version resource (RC-K4) |
| Place on an Order fails "couldn't fetch the data for … context definition" with System/Force pricing | A pricing-procedure tag has no Order-lens mapping | Bisect the procedure's declared tags on the Order lens; add the missing row (RC-K8) |
| Line-editor edits to a custom column don't save | The field isn't mapped in the sales transaction context definition | Extend the context and map it (RC-K8) |

## Pricing and rating
| Symptom | Likely cause | Fix |
|---|---|---|
| Data is right but the runtime price is wrong; a new SKU prices as if missing | Decision table not refreshed (a materialised cache with no invalidation) | Refresh and wait for completion (RC-K2 wait rule) |
| Volume or cost lookups are empty right after a refresh, with no error | Priced while the refresh was still running | Poll `RefreshStatus` plus the sync stamp, twice, about 30 s apart |
| Rated usage reads 0 and journals stay *Pending* | The period was orchestrated (daily run) before usage was recorded | Unrecoverable for that period: rebuild on a fresh account (RC-24, RC-K20) |
| A commitment has no effect on rates | No `UsageCmtAssetRelatedObj` link, or its rate table isn't refreshed | Link it, then refresh (RC-K20) |
| `OverageAmount` 0 while the rated summary is non-zero | Liable-summary procedure issue in some builds | Patch the procedure, or flag it in the demo (RC-K20) |
| Renewal or cancel totals become 0 | Repriced after the order was activated | Never reprice after activation; read values before (RC-K21) |

## Billing and collections
| Symptom | Likely cause | Fix |
|---|---|---|
| Credit fails "Adjust the credit and tax amounts…" | A credit after payment exceeds the open balance | Credit before payment (RC-84) |
| Partial credit memo far larger than asked | `taxStrategy: CopyFromInvoiceLine` copies the whole line's tax | Use `Calculate`; to reverse, unapply then void (RC-84, RC-K19) |
| Payment apply: "Specify an InvoiceId / InvoiceLineId…" | The org's application level differs | Apply at the level named in the error (RC-84) |
| Payment apply: "not a valid value for xsd:dateTime" | `effectiveDate` sent as a date | Send `YYYY-MM-DDT00:00:00.000Z` |
| Credit memo void refused "already applied" | The memo is still applied | Unapply it first (`…/credit-memo-inv-applications/{id}/actions/unapply`) |
| Write-off fails `INVALID_API_INPUT` | Credit/Debit Memo `ReasonCode` picklists empty | Add reason values first (RC-85) |
| Collection plan won't save with the account as Billing Account | `CollectionPlan.BillingAccountId` isn't an Account lookup | Use `AccountId` (RC-85) |
| Active billing records can't be deleted | Platform constraint | Void or credit instead |

## Fulfillment, approvals, documents
| Symptom | Likely cause | Fix |
|---|---|---|
| Fulfillment order stays Draft after the plan completes | Expected: progress lives on plan and steps | Read `FulfillmentPlan`/`FulfillmentStep` (RC-66) |
| A failing DRO step falls out with no retry | Fallout and jeopardy decision tables were never created | Run the Setup action (RC-K24) |
| New approval steps show *Withdrawn* right after submit | Stage exit logic lacks the new step's "completed OR not triggered" pair | Add the pair (RC-42, RC-K12) |
| A quote with only the new approval dimension goes straight to Approved | The new trigger is missing from the requires-approval decision | Add it as an OR (RC-42) |
| Document generation returns empty output | Null `OutputObjectName`, dot notation in Extract inputs, or duplicate query items | See RC-K5 / RC-50 gotchas |

## Access and environment
| Symptom | Likely cause | Fix |
|---|---|---|
| Permission set group stuck *Outdated* | Needs recalculation after a licence change or deploy | Touch the group and poll; recalculate in Setup |
| A field is on the layout but missing from the form, describe and SOQL | No field permission for the user | Grant it through a permission set |
| A Salesforce CLI call errors after a long session | Org credential expired | Reconnect the org and resume from the last verified step |
