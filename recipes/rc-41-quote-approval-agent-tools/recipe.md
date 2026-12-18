> **#Standard** · Used in almost every Revenue Cloud demo org. Part of the RC-00 "Standard set" preset.

# Quote Approval Tools for AI Agents (Preview, Explain, Submit)

## Overview
Gives any AI agent (Slackbot through an MCP server, Agentforce, or any client that can call Salesforce invocable actions) safe, reliable tools for quote approvals in a Revenue Cloud org that uses flow-based **approval orchestration**:

| Tool (invocable Apex) | What it does | Side effects |
|---|---|---|
| **Preview Quote Approvals** (`PreviewQuoteApprovalsAction`) | Lists the approval steps the active approval process would trigger for a quote, and who approves each one | None (simulated) |
| **Get Quote Approval Context** (`GetQuoteApprovalContextAction`, generic explain) | Preview steps + the quote's approval-relevant field values + its lines by discount + guidance. The agent explains the why and what would avoid it. | None |
| **Explain Quote Approvals** (`ExplainQuoteApprovalsAction`, optional, org-specific) | Explains approvals using the org's approval *data subflow*, with a what-if for proposed discounts or payment terms that is rolled back | None (savepoint rollback) |
| **Submit Quote For Approval** (`SubmitQuoteForApprovalAction`) | Starts the approval orchestration; idempotent | Creates the approval submission |

All four share `QuoteApprovalService`. It calls the Advanced Approvals **Preview Approval API** through a loopback Named Credential, falls back to the in-flight submission's work items, resolves User, Group and Queue names, and starts the orchestration with `Flow.Interview`.

**Recommended explain pattern:** use **Get Quote Approval Context**. It reads whatever the approval process returns, so it keeps working when steps, groups or conditions change; the admin only maintains a short rules digest in the agent's instructions. `ExplainQuoteApprovalsAction` depends on specific output variables of one org's data subflow (see `approval-flow-contract.json`), so treat it as optional.

Worked example: customer demo org (Nov 2026), orchestration `RLM_Quote_Smart_Approval` v8 (Discount, Finance and Legal chains), Slackbot through the `Quantum20rcaquoting` MCP server.

## Prerequisites

### Required Connections
- **Salesforce org** (salesforce-core connection) with System Administrator access: Revenue Cloud quoting, plus flow-based approvals (an active **ApprovalWorkflow** orchestration on Quote). Alias below: `{{ORG_ALIAS}}`; pass it literally.

### Other Requirements
- **Approval orchestration on Quote**, active, with input variables `recordId`, `submitter`, `submissionComments` (String). Note its API name: `{{APPROVAL_FLOW}}`.
- **Optional:** the approval data subflow (`{{APPROVAL_DATA_FLOW}}`), only if you deploy `ExplainQuoteApprovalsAction`.
- **API version:** 66.0 or later for the classes; the Preview Approval API path uses `v67.0`.
- **RevCloud self-org callout stack (required):** run the **RevCloud Self-Org OAuth Setup** recipe first. It creates Connected App `RevCloud`, Auth Provider `RevCloud`, External Credential `SelfOrgOAuthEC`, Named Credential `SelfOrgNC` and permission set `SelfOrg_OAuth_Callout_Access`, and its test callout must print `STATUS=200`. The auth provider is **always `RevCloud`**. This recipe ships no credential metadata of its own, so never create a second auth provider.
- **MCP server (Slackbot / MCP clients):** a Salesforce-hosted MCP server (Setup → API Catalog → MCP Servers) the agent is connected to.
- **Tooling:** use the metadata skill for deploy patterns, and the salesforce-browser skill only if the RevCloud principal needs re-authenticating.

Supporting files:

| File | Purpose |
|---|---|
| `QuoteApprovalService.cls` + test | Shared service (preview via API, live fallback, name resolution, idempotent submit) |
| `PreviewQuoteApprovalsAction.cls` | Preview tool |
| `GetQuoteApprovalContextAction.cls` + test | Generic explain tool (new, compiled against the source org; see Notes) |
| `ExplainQuoteApprovalsAction.cls` + test | Optional org-specific explain and what-if |
| `SubmitQuoteForApprovalAction.cls` | Submit tool |
| `approval-flow-contract.json` | Flow variables the tools rely on, and the Preview API request and response shape |
| `mcp-approval-tools.xml` | MCP server tool entries with current descriptions |
| `agent-instructions.md` | Drop-in approvals section for the agent's playbook |
| `explain-example.md` | Generic explain example: rules digest, call, real response, agent answer |

## Steps

### Step 0: Discover the approval process
```bash
sf data query --target-org {{ORG_ALIAS}} --use-tooling-api -q "SELECT Definition.DeveloperName, VersionNumber, Status, ProcessType FROM Flow WHERE ProcessType = 'ApprovalWorkflow' AND Status = 'Active'"
```
Retrieve the active orchestration and confirm its input variables, `recordId`, `submitter` and `submissionComments`:
```bash
sf project retrieve start --metadata "Flow:{{APPROVAL_FLOW}}" --target-org {{ORG_ALIAS}} --target-metadata-dir tmp/flows --unzip
grep -A6 "<variables>" tmp/flows/unpackaged/unpackaged/flows/{{APPROVAL_FLOW}}.flow | grep -E "<name>|<isInput>"
```
- If the names differ, stop and adjust the `inputs` map in `QuoteApprovalService.submitForApproval`.
- Check for existing classes with the same names: `SELECT Name FROM ApexClass WHERE Name IN ('QuoteApprovalService','PreviewQuoteApprovalsAction','GetQuoteApprovalContextAction','ExplainQuoteApprovalsAction','SubmitQuoteForApprovalAction')`. If they exist, compare them before overwriting, and back them up.

### Step 1: Use the RevCloud loopback callout (no new credentials)
The Preview Approval API is a REST endpoint on the same org, so Apex calls it through the Named Credential `SelfOrgNC`. That credential belongs to the **RevCloud Self-Org OAuth Setup** recipe; this recipe only checks it and grants access.
1. **Check the stack exists and points to RevCloud:**
```bash
sf data query --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName FROM NamedCredential WHERE DeveloperName = 'SelfOrgNC'"
sf project retrieve start --metadata "ExternalCredential:SelfOrgOAuthEC" --target-org {{ORG_ALIAS}} --target-metadata-dir tmp/ec --unzip
grep -n "<authProvider>" tmp/ec/unpackaged/unpackaged/externalCredentials/SelfOrgOAuthEC.externalCredential   # expect RevCloud
```
   - If `SelfOrgNC` is missing, or `SelfOrgOAuthEC` points anywhere other than `RevCloud`, stop. Run (or repair) the RevCloud Self-Org OAuth Setup recipe first.
2. **Confirm the callout works:** run that recipe's `test-callout.apex.txt`. Expect `STATUS=200`. A 401 means the principal isn't authenticated; re-authenticate it (OAuth recipe step 8).
3. **Grant access:** assign `SelfOrg_OAuth_Callout_Access` to every user who runs the tools (reps, approvers, and the MCP integration user):
```bash
sf org assign permset --name SelfOrg_OAuth_Callout_Access --target-org {{ORG_ALIAS}} --on-behalf-of {{USERNAME_1}} --on-behalf-of {{MCP_INTEGRATION_USERNAME}}
```

### Step 2: Point the code at the org's flows
Edit the constants only:
- `QuoteApprovalService.FLOW_API_NAME` = `{{APPROVAL_FLOW}}`
- `QuoteApprovalService.NAMED_CREDENTIAL` = `callout:SelfOrgNC`
- `QuoteApprovalService.PREVIEW_PATH`: keep `/services/data/v67.0/connect/advanced-approvals/approval-submission/preview`, or use a later version
- `ExplainQuoteApprovalsAction.DATA_FLOW` = `{{APPROVAL_DATA_FLOW}}` (optional class)
- `GetQuoteApprovalContextAction.DEFAULT_HEADER_FIELDS`: the Quote fields that drive approvals in this org (payment terms, clause checkboxes, term). Unknown fields are skipped at runtime.

### Step 3: Deploy the classes with tests
Put the class files in `force-app/main/default/classes/`. Deploy the core set, and add the optional Explain pair only if the data subflow matches `approval-flow-contract.json`:
```bash
sf project deploy start --source-dir force-app/main/default/classes --target-org {{ORG_ALIAS}} --test-level RunSpecifiedTests --tests QuoteApprovalServiceTest --tests GetQuoteApprovalContextActionTest --tests ExplainQuoteApprovalsActionTest --wait 30
```
- Production orgs need 75% coverage or more.
- The tests mock the Preview API (`QuoteApprovalService.calloutMock`).
- Orchestration launch is skipped inside tests (`Test.isRunningTest()`), because orchestration steps can't run in Apex tests.

### Step 4: Expose the tools to the agent
- **MCP server (Slackbot, other MCP clients):** add the entries from `mcp-approval-tools.xml` to the server: Setup → API Catalog → MCP Servers → (server) → Tools, or deploy the `McpServerDefinition`. Keep the description overrides; agents choose tools and fill inputs from them. Also add the orchestration flow itself (`fa:flow-{{APPROVAL_FLOW}}`) if you want the agent able to launch it directly.
- **Agentforce:** add each class as an Apex action (`apex://PreviewQuoteApprovalsAction`, etc.) to the quoting topic, using the same descriptions.
- **Other clients:** call `POST /services/data/v66.0/actions/custom/apex/GetQuoteApprovalContextAction` with `{"inputs":[{"quoteId":"0Q0..."}]}`.

### Step 5: Add the agent instructions
Paste `agent-instructions.md` into the agent's playbook or instructions, and write the org's **rules digest**: one short paragraph per approval chain. Use `explain-example.md` as the model. When the approval process changes, update the digest; the tools need no change.

### Step 3b (optional): Variant B, fixed-threshold Explain
Use Variant B when the org's approval rules are simple discount bands plus a payment-terms check, and the data subflow **doesn't** return the `approval-flow-contract.json` variables. The source demo org on Dec 17, 2026 was such an org: under 15% none, 15%+ Manager, 25%+ Director (after Manager), 35%+ VP (after Director), and a Payment Terms step (Manager group) whenever terms are not exactly Net 30.
1. Read the org's thresholds and steps first:
   - the pricing approval-level element that stamps `RLM_Approval_Level_Calc__c` on lines;
   - the orchestration's step entry conditions.
   See RC-K12, "Deriving the threshold table".
2. Copy `variant-b-ExplainQuoteApprovalsAction.cls.txt` and `variant-b-ExplainQuoteApprovalsActionTest.cls.txt` to `ExplainQuoteApprovalsAction.cls` and `ExplainQuoteApprovalsActionTest.cls`, **replacing** the default pair, with the usual meta files.
3. Set `MANAGER_AT`, `DIRECTOR_AT`, `VP_AT`, `STANDARD_TERMS` and `DATA_FLOW` to the org's values. Then update the level labels in the test.
4. Deploy with `--tests ExplainQuoteApprovalsActionTest`. In the source org: 7/7 passed, 98% coverage.

What Variant B returns:
- who approves (Preview Approval API);
- the level from the data subflow;
- per-line bands, headroom per line, and a path to `targetLevel` (0 = no approval) with the approximate revenue impact;
- an in-memory what-if for `proposedDiscountsJson` / `proposedPaymentTerms`.

It performs **no DML**, unlike the default class, which uses a rolled-back savepoint. It warns when the stored level and the line discounts disagree (the quote needs a reprice). **Never copy it between customers unchanged.**

## Verification
1. **Callout works:** run Preview on any quote. Expect `success = true` and `source = "preview"`. Make sure there's no "Preview API unavailable" text in the summary.
   ```apex
   PreviewQuoteApprovalsAction.Request p = new PreviewQuoteApprovalsAction.Request(); p.quoteId = '{{TEST_QUOTE_ID}}';
   System.debug(PreviewQuoteApprovalsAction.previewApprovals(new List<PreviewQuoteApprovalsAction.Request>{ p })[0].summary);
   ```
2. **No approval case:** a quote under every threshold returns `approverCount = 0`.
3. **Approval case:** a quote that crosses a threshold (e.g. a line at 20%, or a clause checkbox checked) returns the expected steps and approver names. Source org: quote 00000292 returned *Discount – Ann Wu* and *Legal – Legal group*.
4. **Context:** Get Quote Approval Context on the same quote returns the approvals, the facts (payment terms, checkboxes) and the lines sorted by discount, and saves nothing.
5. **Submit:** on a test quote, Submit returns `Pending`. Check `SELECT Status FROM ApprovalSubmission WHERE RelatedRecordId = '{{TEST_QUOTE_ID}}'` and the `ApprovalWorkItem` records. Submitting again returns `AlreadyPending`, with no second submission.
6. **From the agent:** ask "does quote 00000292 need approval and why?". The answer names each approver and the value that triggered it, and offers to submit without submitting.

## Troubleshooting

### Issue: The preview summary says "Preview API unavailable (…)" or the result is always empty
**Cause:** one of these:
- The Named Credential principal isn't authenticated.
- The user has no External Credential principal access.
- The flow API name is wrong.

**Fix:** Re-authenticate the `SelfOrgOAuthEC` principal (RevCloud Self-Org OAuth Setup, step 8), assign `SelfOrg_OAuth_Callout_Access` to the user (Step 1.3), and check `FLOW_API_NAME`. A 401 points at authentication; a 404 points at the path or version.

### Issue: "All active Savepoints must be released before making callouts"
**Cause:** the preview callout ran after DML, or after a savepoint, in the same transaction. For example, Explain was called, then Preview, in one Apex run.
**Fix:** Always preview first. Tool calls from an agent are separate transactions, so this only shows up in scripts and tests.

### Issue: Preview lists fewer steps than the live approval creates
**Cause:** the Preview API can under-report steps gated by background evaluation.
**Fix:** After submitting, Preview reads the live submission's work items (`source = liveSubmission`). Tell the agent the preview is a simulation.

### Issue: Submit fails ("Could not submit quote for approval")
**Cause:** the orchestration's input variable names differ from `recordId`, `submitter` and `submissionComments`, or the flow isn't active.
**Fix:** Step 0 check; adjust the inputs map.

### Issue: Explain returns no reasons, or its what-if misses payment-terms and Legal approvals
**Cause:** `ExplainQuoteApprovalsAction` reads specific data-subflow outputs (`IsRuleRouted`, `RuleReasons`, `DealDeskRequired`, …; renamed from the source build). In the source org's v12 subflow those outputs were removed, so its "why" only reflects the discount level.
**Fix:** Use `GetQuoteApprovalContextAction` with a rules digest. Only keep Explain if your subflow returns the variables in `approval-flow-contract.json`.

### Issue: Preview, Explain or Submit use an old approval level after a discount change
**Cause:** `Quote.RLM_Approval_Level__c` is a MAX roll-up of `QuoteLineItem.RLM_Approval_Level_Calc__c`, which only pricing sets. Preview, the orchestration and the data subflow all read the stored value.
**Fix:** Reprice first (`rca_repriceQuote`, RC-36), then preview or submit. Variant B's what-if is computed from the thresholds and labelled as an estimate until the quote is repriced.

### Issue: Quote.Status stays Draft after a successful submit
**Cause:** the ApprovalSubmission is InProgress with its work items, but the orchestration's "set status Pending" step updates a different field, or runs later (seen in the source org, Dec 17, 2026).
**Fix:** Check `ApprovalSubmission.Status` and the `ApprovalWorkItem` records rather than `Quote.Status`. If the demo needs the status, check that step in the orchestration (RC-K12).

### Issue: The agent reports approvals that aren't part of the current process
**Cause:** test quotes keep open work items from earlier orchestration versions (in the source org, obsolete steps from v6).
**Fix:** Recall or ignore old submissions. The instructions tell the agent not to present them as current.

### Issue: The agent approves or rejects for someone else
**Fix:** Approval actions run as the signed-in user, so only the actual approver can act. The agent should name the approver from the preview rather than retry.

## Notes
- **Code provenance.**
  - `QuoteApprovalService`, Preview, Explain and Submit are copied from the source org with customer-specific names neutralised: the rule-routing outputs are now `IsRuleRouted`, `RuleApprovalLevel` and `RuleReasons`. Behaviour is unchanged.
  - `GetQuoteApprovalContextAction` was written for this recipe. It compiled cleanly in a check-only deploy, and its logic was run read-only against the source org (quote 00000292, 2 approvals). Its unit tests didn't run in that check-only deploy, so run them on first deploy.
- **Security.** The actions are `with sharing`. Header fields are validated against the Quote schema and field access before the dynamic query, and the context action does no DML.
- **Quoting server and playbooks:** RC-36 adds the ramp, reprice and deal-evaluation tools for the same MCP server, plus AI-client and Slack playbook templates. Their approval steps are: reprice → preview → explain/what-if → submit on an explicit yes. Change tools and playbook rows together (RC-K29).
- **Pairs with:** the *Quote Clauses Setup and Workflow* recipe (the clause checkboxes that drive the Legal chain) and the standard Revenue Cloud MCP server (`reviewApprovalWorkItem`, `recallApprovalSubmission`) for approving and recalling from Slack.
- **Rollback:**
  1. Remove the MCP tool entries.
  2. Delete the action classes, then `QuoteApprovalService` and the tests.
  3. Leave the RevCloud credential stack (`RevCloud`, `SelfOrgOAuthEC`, `SelfOrgNC`) in place. It is shared with other Revenue Cloud builds (guided selling, ramp lines) and is owned by the RevCloud Self-Org OAuth Setup recipe.
