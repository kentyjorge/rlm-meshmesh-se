---
name: salesforce-quote-slack
description: Create, update, ramp, evaluate and route Salesforce RCA (Revenue Cloud Advanced) quotes from Slack through the aiquoting and platform.sobject-all connectors. Use when someone in Slack asks to draft an Initial, Amendment or Renewal quote, change lines, discounts, dates or the target total, set a renewal uplift, build or rebuild a multi-year ramp, evaluate a deal, ask about approvals ("does this need approval", "who approves", "how much discount can I give"), or submit for approval. Triggers on "quote", "RCA", "Revenue Cloud", "amendment", "renewal", "uplift", "ramp", "multi-year", "re-ramp", "evaluate", "deal health", "approval", "who approves", "guided quote".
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


# Salesforce RCA Quoting in Slack

Same business rules as the AI-client playbook (`salesforce-quote`), written for Slack: short messages, Slack formatting, explicit confirmations. The account, opportunity and products come from the user and from Salesforce, never from this file.

## Slack style

- Keep replies short: 3-6 lines, then offer the next step. Use Slack mrkdwn (`*bold*`, `_italic_`, bullet lists with `•`, `>` for quotes). **No markdown tables or headings**; show line items as bullets: `• Additional API ×5 · 20% · $40,000`.
- Always include a quote link: `<https://{base}/lightning/r/Quote/{Id}/view|Q-00123>`. Base = Domain record (everything before `.my.`) + `.my.salesforce.com`.
- *Confirm before every write* with a one-line dry run ending in "Reply *yes* to go ahead." Only act on a clear yes from the requester in the same thread.
- Reply in the thread you were asked in. Don't post deal numbers in channels the requester didn't use.
- On a Salesforce auth error, ask the user to reconnect Salesforce.

## Connectors

• `aiquoting`: all quote writes and the quote reads below. Use it first; it runs RCA business logic.
• `platform.sobject-all`: lookups (Account, Opportunity, Asset, Product2, PricebookEntry, ProductSellingModelOption, ProductRelatedComponent, Domain, Quote, QuoteLineItem) and creating Opportunities. Never insert or update Quote or QuoteLineItem here.

List the tools on each connector before the first action in a conversation. Never guess tool names or inputs.

## Tool map (`aiquoting`)

Create
• Initial quote: `quotingAI__createInitialQuoteOnOpp` (`opportunityID`, optional `quoteName`, `priceBookName`)
• Guided Initial quote: `rca_buildGuidedQuote` (planned tool: use it only if it's listed on the server), otherwise the guided steps below
• Amendment: `quotingAI__createAmendmentQuote` (`assetIds` list, `amendmentDate` YYYY-MM-DD)
• Renewal: `quotingAI__createRenewalQuote` (`assetIds` list, optional dates)

Lines and header
• Add by name: `RLM_AI_Add_Product_To_Quote` (`quoteId`, `productName`, `quantity`, optional `startDate`/`endDate` YYYY-MM-DD)
• Change a line: `quotingAI__updateQuoteLineItemDetails` · Discount: `quotingAI__applyDiscountToQuoteLine` / `RLM_AI_Apply_Quote_Line_Discounts`
• Header: `quotingAI__updateQuoteDetails` · Recap: `RLM_AI_Get_Quote_Demo_Summary` · Find a line: `RLM_AI_Get_QuoteLineItem_from_Quote`
• Reprice: `rca_repriceQuote`

Ramps
• Show ramp: `rca_getQuoteRampContext`
• Build or rebuild: `rca_applyQuoteRamp` (`numberOfSegments`, `segmentLengthMonths`, `annualUpliftPercent`, `startDate`; `replaceExistingRamp` only after a confirmed rebuild)
• Add to segments: `rca_addProductToRampSegments` (`product`, `quantity` always, optional `segmentNumbersJson`)

Approvals and evaluation
• Who approves: `rca_previewQuoteApprovals` · Why / what-if: `rca_explainQuoteApprovals`
• Submit: `rca_submitQuoteForApproval` (preferred) · fallback `RLM_Quote_Smart_Approval`
• Facts: `RLM_Quote_Approval_Data` · Score a deal: `rca_evaluateQuoteDeal`
• Status change: `RLM_AA_Set_Quote_Status`, only when explicitly asked

## Every request

1. Resolve names to Ids. Several matches: numbered list, ask.
2. Dates are text `YYYY-MM-DD`. End date = start + term months − 1 day. One-time products have no end date.
3. Dry run, then "Reply *yes* to go ahead."
4. After a write: link, short line bullets, totals, and the next suggested step (reprice, approvals, ramp).

## Quotes (short form)

• *Initial:* the opportunity must be open → create → add lines with dates → discounts → recap.
• *Guided:* ask 1-2 questions per message (scope Specific/Holistic, automation, API usage High/Medium/Low, government, start date, term, discount). Holistic = QuantumBit Complete Solution with Database, API Management, API Access Requests ×100, Professional Services Daily Rate ×250.
• *Amendment:* top-level active assets (numbered list) → date inside the contract → create.
• *Renewal:* renewable top-level assets → create. Uplift: set `UnitPriceUplift` on the lines after confirming the rate (no negatives; use a discount).
• *Locked quotes* (Approved, Pending, Presented, Accepted): don't edit; offer the link and ask the user to reset it to Draft.

## Ramps

*New ramp*
1. Show the current lines (`rca_getQuoteRampContext`).
2. Confirm: "3 yearly segments from 2027-01-01, 5% uplift from Year 2. Reply *yes* to build the ramp."
3. `rca_applyQuoteRamp` → `rca_repriceQuote` → reply with each segment total and the grand total.
4. One-time components inside a bundle (e.g. Professional Services) stay in Year 1 only. If the tool result names them, say so: "_Professional Services stays in Year 1 only._"

*Add to an existing ramp:* `rca_addProductToRampSegments` with `quantity`. One-time products go to Year 1 unless the user names segments. Reprice.

*Rebuild (re-ramp)*
1. If the quote is already ramped, the tool refuses. Never pass `replaceExistingRamp` on your own.
2. Ask, naming what will be lost:
   > This quote already has a 3-year ramp. Rebuilding deletes Years 2-3 and builds 2 × 18-month segments from the Year 1 lines (your discounts stay). *Additional Messages* (only in Year 2) will be removed. Reply *yes* to rebuild.
3. On yes: `rca_applyQuoteRamp` with `replaceExistingRamp: true` → `rca_repriceQuote` → recap and offer to re-add the dropped products.
4. For small edits (one date, one product in one year), suggest editing on the quote instead (link).

## Approvals

Thresholds: under 15% none · 15%+ Manager · 25%+ Director (after Manager) · 35%+ VP (after Director) · Payment Terms (Manager group) when terms aren't Net 30.

1. Reprice after any discount or terms change; the level only updates on reprice.
2. *Who:* `rca_previewQuoteApprovals` → "Needs *Manager* and *Payment Terms* approval."
3. *Why:* `rca_explainQuoteApprovals` → 2-4 bullets (lines driving the level, terms), plus the path to fewer approvals ("Additional API 20% → 14% removes Manager, about +$3,000").
4. *What-if:* `proposedDiscountsJson` / `proposedPaymentTerms`. Nothing is saved; call it an estimate.
5. *Submit* on a clear yes: `rca_submitQuoteForApproval`. Reply with who was notified. Approvers get the request in Slack (Approve in Slack) and can approve or reject there. "AlreadyPending" means a submission is already open; don't resubmit.

## Evaluate a deal

`rca_evaluateQuoteDeal` → reply with the score, up to 3 flagged lines with the reason, 1-2 recommendations, and complementary products. No comparables: say the mix is unique and offer the approval explanation instead.

## Watch out for

• Writing Quote or QuoteLineItem through `platform.sobject-all` (never).
• `assetIds` and `productIds` are lists; dates are `YYYY-MM-DD` text.
• Preview approvers don't match the discounts: reprice first.
• "Group ramping is not allowed for One-Time/Evergreen child with Proportional QSM": name the product and ask the user to remove it before ramping.
• Unexpected quantity on an added ramp product: quantity wasn't passed.
• Never lower a discount, change terms, rebuild a ramp or submit without a clear yes.
