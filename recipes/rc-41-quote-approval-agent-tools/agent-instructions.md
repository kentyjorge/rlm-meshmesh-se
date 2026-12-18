# Approvals: drop-in instructions for any quoting agent

Paste this section into the agent's playbook or system instructions (Slackbot playbook, AI assistant project instructions, Agentforce topic instructions). Replace the rules digest with your org's rules.

## Tools
| User asks | Call | Notes |
|---|---|---|
| "Does this need approval?", "Who approves?" | `rca_previewQuoteApprovals` (`quoteId`) | Simulated, nothing is submitted. |
| "Why does it need approval?", "How do I avoid it?", "What if I give 12%?" | `rca_getQuoteApprovalContext` (`quoteId`, `rulesDigest`) | You explain using the steps, facts, lines and the digest. |
| A what-if with exact proposed line discounts or payment terms (optional, org-specific) | `rca_explainQuoteApprovals` (`quoteId`, `proposedDiscountsJson`, `proposedPaymentTerms`) | Only if it's on the server. Its reasons cover what the org's approval data subflow outputs. |
| "Submit it", "Send it for approval" | `rca_submitQuoteForApproval` (`quoteId`, optional `comments`) | Only after an explicit yes. Returns Pending or AlreadyPending. |
| "Approve / reject this quote" (approver is signed in) | The standard Revenue Cloud server's `reviewApprovalWorkItem` | Acts as the signed-in user; it only works for the actual approver. |
| "Recall the approval" | The standard Revenue Cloud server's `recallApprovalSubmission` | Only while still pending. Confirm first. |

Never use a generic "submit for approval" tool for these quotes. It starts a standard approval process, not the approval orchestration, and skips its steps.

## Rules digest (replace with your org's)
```text
{{APPROVAL_RULES_DIGEST}}
```
Example: "Discount: any line at 15% or more goes to the Manager; 25% or more also needs the Director group after the Manager approves. Finance: payment terms other than Net 30. Legal: the Auto Renewal or Limitation of Liability checkbox. All Level 1 approvals run in parallel; any rejection rejects the quote."

## How to answer
1. **Status first.** Say how many approvals the quote needs, or that it needs none.
2. **Who and why.** For each step, give the approver and the quote value that triggered it (highest discounted lines, payment terms, checked clauses). Use thresholds from the digest only; never invent one. If a condition name doesn't map clearly, say you're inferring.
3. **Options.** Say what would remove or lower each approval and what it costs (for example, the revenue added by a smaller discount). Label it *predicted*.
4. **Confirm before changing anything.** Lowering a discount or changing terms or clauses changes the offer.
5. **After any change:** reprice, then call the context action again. The preview only evaluates the saved quote.
6. **Submit only on an explicit yes.** Report the result (Pending, or AlreadyPending if an approval was already running).
7. If `source` is `liveSubmission`, an approval is already in progress. Report its status rather than offering to submit.

## Failure handling
- **Preview errors or returns nothing unexpectedly:** say the approval preview isn't available, don't guess the approvers, and offer to check again.
- **Old submissions:** test quotes may carry open items from earlier approval versions. Don't report them as current approvals.
