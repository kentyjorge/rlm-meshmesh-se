# Generic "explain approvals" example

This is how an agent (Slackbot, Agentforce or any MCP client) explains approvals **dynamically**, from what the approval process says, without approval rules hard-coded in Apex.

## The idea
1. **Who:** the Preview Approval API tells you which steps the active approval process would trigger and who approves each one (chain, step, condition name, approver).
2. **Facts:** the quote's own values tell you *why*: line discounts, payment terms, checkboxes, term, totals.
3. **Rules digest (optional):** one paragraph in the agent's instructions, written by the admin, saying what each chain or condition means in business terms.
4. **The agent** combines the three into a plain-language explanation and suggests what would avoid each approval. It labels those suggestions as predictions and re-runs the preview after any change.

`GetQuoteApprovalContextAction` returns 1 and 2 in a single call and echoes 3 back in its guidance. When you change the approval process (new steps, groups or conditions), the explanation follows automatically. The rules digest is the only text to keep current.

## Rules digest (worked example; write your own)
```text
Discount: any line at 15% or more goes to the Manager (Ann Wu); 25% or more also needs the Director group after the Manager approves.
Finance: payment terms other than Net 30 go to the Manager group.
Legal: the quote's Auto Renewal Clause or Include Limitation Clause checkbox goes to the Legal group.
All Level 1 approvals run in parallel; any rejection rejects the quote.
```

## Call
```json
{
  "quoteId": "0Q0...",
  "rulesDigest": "<the paragraph above>"
}
```

## Response (real output from the source org, quote 00000292, trimmed)
```json
{
  "success": true,
  "source": "preview",
  "approverCount": 2,
  "approvalsJson": [
    { "chainName": "Discount", "stepLabel": "Quote Approval Level 1", "stepApiName": "Manager_Approver",
      "condition": "Manager Approver", "assigneeName": "Ann Wu", "assigneeType": "User", "status": "Not Submitted" },
    { "chainName": "Legal", "stepLabel": "Quote Approval Level 1", "stepApiName": "Legal_Approval",
      "condition": "Legal", "assigneeName": "Legal", "assigneeType": "Group", "status": "Not Submitted" }
  ],
  "quoteFactsJson": [
    { "field": "Status", "value": "Draft" },
    { "field": "Grand Total", "value": 710450.00 },
    { "field": "Payment Terms", "value": "Net 30" },
    { "field": "Term (Months)", "value": 36 },
    { "field": "Auto Renewal Clause", "value": true },
    { "field": "Include Limitation Clause", "value": false }
  ],
  "linesJson": [
    { "product": "Cyber Assets with Advanced Support, Tier B", "code": "AX-CA-B", "discountPercent": 20.00, "totalPrice": 109200.00 },
    { "product": "Cyber Assets with Advanced Support, Tier B", "code": "AX-CA-B", "discountPercent": 20.00, "totalPrice": 104000.00 },
    { "product": "Cyber Assets with Advanced Support, Tier B", "code": "AX-CA-B", "discountPercent": 20.00, "totalPrice": 109200.00 },
    { "product": "Core Platform", "code": "CORE-WRAP", "discountPercent": 0.00, "totalPrice": 0.00 }
  ],
  "explainGuidance": "Explain the approvals in plain language. For each step ... Approval rules for this org: Discount: any line at 15% or more ..."
}
```

## What the agent says (example, Slack formatting)
```text
*This quote needs 2 approvals*, both at Level 1 and running at the same time:
• *Discount – Ann Wu.* The Tier B subscription is discounted 20% in all three years, which is above the 15% manager threshold. It stays under 25%, so the Director isn't needed.
• *Legal – Legal group.* Auto Renewal Clause is checked on the quote.
Payment terms are Net 30, so Finance isn't involved.

To avoid approvals (predicted): bring Tier B under 15% to drop the Manager step, and uncheck Auto Renewal to drop Legal. Both change the offer, so tell me before I change anything.
Want me to submit it as it is?
```

## How the agent should reason (put this in its instructions)
1. Call the context action. If `approverCount` is 0, say no approval is needed.
2. For each step, name the approver, then point to the fact that triggered it:
   - discount chains point to the highest discounted lines;
   - finance or payment chains point to the payment terms field;
   - legal chains point to the clause checkboxes;
   - for a condition name you don't recognise, quote the condition name and the closest matching facts, and say you're inferring.
3. Use the rules digest for thresholds. Never invent a threshold that isn't in the digest.
4. **What-if:** predict from the digest and say it's a prediction. The preview only evaluates the saved quote, so after the user agrees to a change, apply it, reprice, and call the context action again to confirm.
5. Never submit without an explicit yes. If `source` is `liveSubmission`, an approval is already in progress: report its status instead of offering to submit.
