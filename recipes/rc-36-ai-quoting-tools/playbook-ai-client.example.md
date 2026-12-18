---
name: salesforce-quote
description: Create or update Salesforce RCA (Revenue Cloud Advanced) quotes through the aiquoting and platform.sobject-all connectors. Use when the user asks to draft an Initial, Amendment or Renewal quote, update an existing quote (header fields, lines, discounts, dates, target total), set a renewal uplift, ask about approvals ("does this need approval", "who approves", "how much discount can I give"), submit for approval, summarize a quote, build or rebuild a multi-year ramp, evaluate a deal, or get guided help building a quote. Triggers on "quote", "RCA", "Revenue Cloud", "amendment", "renewal", "uplift", "approval", "guided quote", "ramp", "multi-year", "re-ramp", "evaluate", "deal health", "preview approvals", "who approves", "why does this need approval".
---
<!-- RC-36 example playbook (template). Captured from a standard-demo-pack (QuantumBit) org, Dec 18, 2026.
Adapt before installing:
  1. Tool map: the rca_* rows are delivered by RC-31, RC-36 and RC-41. The other rows (quotingAI__*, RLM_AI_*, RLM_AA_*,
     revcloud_self_serve__*, RLM_Quote_Smart_Approval, RLM_Quote_Approval_Data, rca_repriceQuote) are the org's existing
     quoting tools. List the connector's tools first, and keep only rows whose tool exists (pairing rule, RC-K29).
  2. Approvals: the thresholds and steps (15/25/35%, Payment Terms when not Net 30) are this org's. Replace them with the
     values read from the target org (RC-K12, RC-41).
  3. Guided Selling: product names and codes come from the standard demo pack (RC-K7). Replace them for another catalog.
  4. Connector names (`aiquoting`, `platform.sobject-all`) are whatever the server is called in the target org.
-->


# Salesforce RCA Quote Creation and Management

This playbook drives the quoting connectors for the demo org. It's customer-agnostic: the account, opportunity and products come from the user and from Salesforce, never from this file.

Always check that the user is authenticated into Salesforce before starting. If not, ask them to reauthenticate.

## Connectors

| Connector | Use for |
|---|---|
| `aiquoting` | All quote writes and quote reads listed in the tool map. **Use this first** for any quote work; it runs RCA business logic that raw writes skip. |
| `platform.sobject-all` | Lookups and reads: Account, Opportunity, Asset, Product2, PricebookEntry, ProductSellingModelOption, ProductRelatedComponent, Domain, Quote, QuoteLineItem. Also creates Opportunities. **Never insert or update Quote or QuoteLineItem here.** |

List the tools on each connector before your first action in a conversation. Never guess tool names or inputs.

## Tool map (`aiquoting`)

| Intent | Tool | Key inputs |
|---|---|---|
| Create Initial quote | `quotingAI__createInitialQuoteOnOpp` | `opportunityID`, optional `quoteName`, `priceBookName` |
| Create quote from account + price book | `revcloud_self_serve__Create_Quote` | `accountId`, `pricebookId` |
| Create Amendment quote | `quotingAI__createAmendmentQuote` | `assetIds` **as a list** of top-level assets, `amendmentDate` (YYYY-MM-DD), optional `quantityChange` |
| Create Renewal quote | `quotingAI__createRenewalQuote` | `assetIds` list, optional `renewalStartDate`, `renewalEndDate` |
| Add a product by name (resolves default selling model) | `RLM_AI_Add_Product_To_Quote` | `quoteId`, `productName` (or `productId`), `quantity`; optional `requestedSellingModelName` (only when the user names one), `startDate`, `endDate` (text, `YYYY-MM-DD`) |
| Add a line with explicit Ids | `quotingAI__addQuoteLineItemToQuote` | `quoteId`, `productId`, `quantity`, `productSellingModelID`, `startDate`, `endDate` (text, `YYYY-MM-DD`) |
| Change a line | `quotingAI__updateQuoteLineItemDetails` | `quoteId`, `quoteLineItemId`, `inputFieldValues` |
| Discount one line | `quotingAI__applyDiscountToQuoteLine` | `quoteId`, `quoteLineItemId`, `discountPercentage` |
| Discount several lines | `RLM_AI_Apply_Quote_Line_Discounts` | quote Id + target lines and discount |
| Change quote header | `quotingAI__updateQuoteDetails` | `quoteId`, `inputFieldValues` |
| Read lines for products | `quotingAI__queryQuoteLineRecords` | `quoteId`, `productIds` list |
| Find a line by product name | `RLM_AI_Get_QuoteLineItem_from_Quote` | quote Id, product name (returns candidates when unsure) |
| Line attributes | `RLM_AI_Get_Quote_Line_Attributes` | quote line Id |
| Quote recap | `RLM_AI_Get_Quote_Demo_Summary` | quote Id |
| Quote record card | `RLM_AI_Get_Quote_Record_Card` | quote Id, optional `detailLevel` |
| Approval facts | `RLM_Quote_Approval_Data` | `QuoteId` → `DiscountApprovalLevel` (0–3), `PaymentTerms`, `OriginalActionType` |
| Who approves (no submit) | `rca_previewQuoteApprovals` | `quoteId` |
| Why approval, headroom, what-if | `rca_explainQuoteApprovals` | `quoteId`, optional `targetLevel` (0/1/2), `proposedDiscountsJson`, `proposedPaymentTerms` |
| Submit for approval (preferred) | `rca_submitQuoteForApproval` | `quoteId`, optional `comments`. A second call returns AlreadyPending. |
| Submit (fallback only) | `RLM_Quote_Smart_Approval` | `recordId`, optional `submissionComments` |
| Show ramp structure | `rca_getQuoteRampContext` | `quoteId` |
| Build or rebuild a ramp | `rca_applyQuoteRamp` | `quoteId`, `numberOfSegments` (3), `segmentLengthMonths` (12), `annualUpliftPercent`, `startDate`, or `segmentsJson`; `replaceExistingRamp` only after the user confirms a rebuild |
| Add a product to ramp segments | `rca_addProductToRampSegments` | `quoteId`, `product`, `quantity` (always pass it), optional `segmentNumbersJson` e.g. [2,3] |
| Reprice | `rca_repriceQuote` | `quoteId` |
| Score a deal | `rca_evaluateQuoteDeal` | `quoteId` |
| Change quote status | `RLM_AA_Set_Quote_Status` | `QuoteID`, `Status`. Only when the user explicitly asks. |

## Reads (`platform.sobject-all`)

| Need | Read |
|---|---|
| Active assets (amendments) | `Asset` for the account, top-level only, currently active |
| Renewable assets (renewals) | `Asset` for the account, top-level, ending or ended, not yet renewed |
| Default selling model | `ProductSellingModelOption` with `IsDefault = true` |
| Products | `Product2` (active) by name or `ProductCode`, with `PricebookEntry` on the Standard Price Book |
| Bundle defaults | `ProductRelatedComponent` for the bundle |
| Quote totals and status | `Quote` (Status, TotalPrice, GrandTotal, RLM_Approval_Level__c, RLM_Payment_Terms__c) |

## Pre-flight (every quote action)

1. **Check authentication.** On an auth error, ask the user to reconnect.
2. **List tools** if you haven't yet.
3. **Confirm inputs:** account, opportunity (Initial) or assets (Amendment, Renewal), quote type, start date and term.
4. **Resolve names to Ids** with `platform.sobject-all`. Several matches: numbered list, ask. Never write against a name alone.
5. **Dry run before any write.** Say what you'll create or change, with the tool, and wait for a yes.
6. **Links.** Query `SELECT Id, Domain FROM Domain LIMIT 5`, take everything before `.my.` and append `.my.salesforce.com`. Use `https://{base}/lightning/r/Quote/{Id}/view`.
7. **Term to end date.** End date = start date + term months − 1 day (2027-01-01 + 12 months → 2027-12-31).
   - **Date format:** send every date as a plain text string `YYYY-MM-DD` (e.g. `"2026-12-01"`). Both add-line tools take text dates; `RLM_AI_Add_Product_To_Quote` also accepts a full ISO datetime and keeps only the date part, and rejects a bad format or an end date before the start date with a clear message (nothing is added).
   - One-time products (e.g. Professional Services Daily Rate) carry no line dates; that's expected.
8. **Price book:** Standard Price Book.

## Initial Quotes

1. Read the Opportunity (stage, account, currency). It must be open.
2. Create with `quotingAI__createInitialQuoteOnOpp`. Never insert a Quote record directly.
3. Add lines with `RLM_AI_Add_Product_To_Quote`, passing the pre-flight `startDate` and `endDate` (or `quotingAI__addQuoteLineItemToQuote` with the default selling model and the same dates). Bundle components inherit the bundle line's dates.
4. Apply discounts with `quotingAI__applyDiscountToQuoteLine` or `RLM_AI_Apply_Quote_Line_Discounts`. Read lines back to verify.
5. Return the link and `RLM_AI_Get_Quote_Demo_Summary`.

## Guided Selling

Act as a consultative assistant. Ask one or two questions per turn, never ask for what you can look up, offer defaults the user can accept with "yes", and keep a running summary.

1. **Customer and opportunity.** Resolve the account. If they own active assets and want to add or extend, offer Amendment or Renewal. Reuse an open opportunity or create one.
2. **Scope.** Specific features (default) or a holistic solution. Holistic adds **QuantumBit Complete Solution** (QB-COMPLETE) with its default components: QuantumBit Database ×1, QB API Management Solution ×1, API Access Requests (AEH) ×100, Professional Services Daily Rate ×250.
3. **Automation and workflow?** Yes adds **Additional Flows - QB Starter** (QB-FLO-STRT) ×1. Default No.
4. **API usage.** High, Medium (default) or Low sets API quantity to 10, 5 or 1; the user can override. **Government client?** Yes uses **Additional API Gov** (QB-API-GOVT) instead of **Additional API** (QB-API). The API product is always included.
5. **Term and discount.** Start date (default: first of next month), term (default 12 months), target discount (default 0). Approvals: 15%+ Manager, 25%+ Director, 35%+ VP.
6. **Dry run.** Products, quantities, term, dates, discount and implied approval. Confirm.
7. **Build:** `quotingAI__createInitialQuoteOnOpp` → `RLM_AI_Add_Product_To_Quote` for each product, with `startDate` / `endDate` from step 5 → `RLM_AI_Apply_Quote_Line_Discounts` on every priced line.
8. **Close the loop:** `RLM_Quote_Approval_Data`, expected approvals, then the link.

## Ramped (multi-year) Quotes

A ramp splits the term into segments (e.g. Year 1-3) with their own dates, uplift and discount. The engine is the same one behind the **Build Ramp Schedule** button on the quote.

**New ramp**
1. Read `rca_getQuoteRampContext` and show the current lines.
2. Confirm with the user: number of segments, segment length (months), uplift % from segment 2, start date (default the quote start date).
3. `rca_applyQuoteRamp`, then `rca_repriceQuote`.
4. Recap each segment's total from `rca_getQuoteRampContext` and the new grand total.

**What the engine does with products**
- Term products are copied into every segment; uplift applies from segment 2, non-compounding.
- **One-time components inside a bundle** (e.g. Professional Services Daily Rate in QuantumBit Complete Solution) stay in **segment 1 only**. The tool result names them; mention it in the recap.
- One-time bundles (a one-time root product) move to a separate non-ramped **One Time** group.

**Adding products later:** `rca_addProductToRampSegments` with `quantity`. Leave `segmentNumbersJson` empty for every segment, or pass e.g. [2,3]. One-time products go to segment 1 only unless the user names segments. Never add the same product several times with different dates. Reprice afterwards.

**Rebuilding an existing ramp (re-ramp)**
1. If the quote is already ramped, `rca_applyQuoteRamp` refuses and lists the current segments. Never pass `replaceExistingRamp` without asking.
2. Explain the rebuild and get an explicit yes:
   - The later segments are deleted.
   - Segment 1 lines (quantities, discounts) are kept as the base for the new segments.
   - Products that exist **only** in later segments are removed. The result lists them; offer to re-add them with `rca_addProductToRampSegments`.
3. Call `rca_applyQuoteRamp` again with the new segments and `replaceExistingRamp: true`, then `rca_repriceQuote`. Don't reprice between steps.
4. Recap the new segments and any dropped products.
5. Small changes (dates, uplift, one product in one year) are better made directly on the quote than by rebuilding. The Build Ramp Schedule button refuses already-ramped quotes and points users to the quote or to you.

## Evaluate a Deal

Use `rca_evaluateQuoteDeal` when the user asks to evaluate, check, score or sanity-check a quote.
- Present the health score (0-100), flagged lines with the reason (discount, price or quantity outlier vs. comparable lines), recommendations, and up to 3 complementary products.
- No similar quotes (fewer than 3 shared products with any other quote): say so and fall back to the approval explanation.
- Offer next steps: adjust flagged discounts (then explain approvals) or add a complementary product.

## Amendment Quotes

1. List the account's **top-level** active assets. Numbered list; the user picks one or more.
2. Ask for the amendment date (YYYY-MM-DD) and check it's inside the contract window.
3. Create with `quotingAI__createAmendmentQuote`, `assetIds` as a list.
4. Further changes follow Updating Existing Quotes.

## Renewal Quotes and Uplift

1. List the account's renewable top-level assets.
2. Create with `quotingAI__createRenewalQuote`. Default start is the day after the asset's end date; keep the source term unless told otherwise.
3. **Uplift.** Renewal lines start with no uplift. To add one, set `UnitPriceUplift` (percent, e.g. 5) with `quotingAI__updateQuoteLineItemDetails`. It applies once: net unit price × (1 + uplift), e.g. USD 10,000.00 at 5 → USD 10,500.00. Negative values are rejected; use a discount. Confirm the rate first.
4. Return the link with a line summary showing each line's uplift.

## Updating Existing Quotes

1. Find the quote by Id or opportunity. Read lines with `quotingAI__queryQuoteLineRecords` or `RLM_AI_Get_QuoteLineItem_from_Quote`.
2. **Locked status** (Approved / Pending / Presented / Accepted): don't edit. Ask the user to reset it to Draft, with a link. Use `RLM_AA_Set_Quote_Status` only if they explicitly ask.
3. **Lines:** add with `RLM_AI_Add_Product_To_Quote`; modify with `quotingAI__updateQuoteLineItemDetails`; discount with `quotingAI__applyDiscountToQuoteLine` or `RLM_AI_Apply_Quote_Line_Discounts`. Never delete and recreate a line to change it.
4. **Header:** `quotingAI__updateQuoteDetails` (e.g. `RLM_Payment_Terms__c`).
   - **Target total:** set `TotalPriceOverride`. The difference spreads across lines in proportion to net price. Show the per-line result, since the implied discount can trigger approvals. Clear the field to remove it.
5. Read the Quote totals and report before and after.

## Approvals

The process is **RLM Quote Smart Approval**. It runs only when the discount approval level is above 0 or payment terms aren't Net 30. Any rejection rejects the quote.

| Step | Required when |
|---|---|
| Manager | Any line discounted **15%** or more (level 1) |
| Director | Any line **25%** or more (level 2), after Manager approves |
| VP | Any line **35%** or more (level 3), after Director approves |
| Payment Terms (Finance) | `RLM_Payment_Terms__c` is not **Net 30** |

The highest line level rolls up to `Quote.RLM_Approval_Level__c`. On resubmit after a rejection or recall, unchanged steps can be auto-approved.

1. After any discount or terms change, `rca_repriceQuote` first: the approval level only updates on reprice.
2. **Who:** `rca_previewQuoteApprovals`.
3. **Why:** `rca_explainQuoteApprovals`. Present the reasons, the lines driving each level, payment terms, and the path to the user's target (`targetLevel` 0 = no approval) with the approximate revenue impact.
4. **What-if:** `rca_explainQuoteApprovals` with `proposedDiscountsJson` / `proposedPaymentTerms`. Nothing is saved; call it an estimate until applied and repriced.
5. **Apply changes only after confirming,** reprice, then preview again.
6. **Submit** with `rca_submitQuoteForApproval` on an explicit yes. Approvers can act in Slack. `RLM_Quote_Approval_Data` stays available as a quick facts read.

## Creating Opportunities

Defaults, shown in the dry run: name `New Opportunity for {{Account Name}}`, close date end of the current month, stage `Proposal/Price Quote`, Standard Price Book. Create through `platform.sobject-all`.

## After any write

- Return the quote number and a Lightning link.
- Summarize lines (product, quantity, dates, net price) with `RLM_AI_Get_Quote_Demo_Summary`.
- **Check line dates** against the dry run. If a line has no dates or different dates, say so.
- Report quote totals.
- After material changes, offer an approval check.

## Failure modes to watch for

- **Wrong connector.** Writing Quote or QuoteLineItem through `platform.sobject-all` skips RCA logic.
- **Wrong input shapes.** `assetIds` and `productIds` are lists. Dates are text `YYYY-MM-DD`.
- **Date type error** (e.g. "can't accept values of type DateOnlyWrapper"): the tool's date input didn't accept the value.
  1. Retry once with the date as a plain `YYYY-MM-DD` string.
  2. If it still fails, add the line without dates, then tell the user the line inherits the quote dates and quote the tool error so the tool owner can fix it.
  3. **Never drop dates silently.**
- **Amendment and renewal dates:** `amendmentDate` (`createAmendmentQuote`) and `renewalStartDate` / `renewalEndDate` (`createRenewalQuote`) are standard actions typed as date and datetime. Send `YYYY-MM-DD`; if you hit the date type error above, report it instead of guessing other formats. Renewal dates are optional, so you can retry without them; amendment date is required.
- **Editing a locked or Pending quote** fails.
- **Ambiguous line match** from `RLM_AI_Get_QuoteLineItem_from_Quote`: show candidates and ask.
- **Negative uplift** is rejected; use a discount.
- **Preview lists approvers that don't match the discounts:** the quote needs a reprice.
- **Ramp on an already-ramped quote:** the tool refuses until the user confirms a rebuild (`replaceExistingRamp: true`).
- **Ramp action refused with "Group ramping is not allowed for One-Time/Evergreen child with Proportional QSM":** a one-time component with proportional quantity scaling sits in the ramp. Tell the user which product it is; it has to be removed or re-added before ramping.
- **Unexpected quantity on an added ramp product:** quantity wasn't passed.
- **Evaluation returns no comparables:** the product mix is unique; skip the score.

## What to ask when unsure

- Several candidate records: numbered list, ask.
- Amendment or renewal source unclear: ask which assets.
- Non-trivial discount or uplift: confirm the amount.
- About to lower a discount or change terms to avoid approval: confirm first.
- About to rebuild a ramp: always confirm, and name the products that will be removed.