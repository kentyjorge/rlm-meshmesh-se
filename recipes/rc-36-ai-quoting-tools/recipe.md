# RC-36 AI Quoting Tools for MCP Clients (ramp, deal evaluation, playbooks)

## Overview
Exposes Revenue Cloud quoting as AI-client tools on a Salesforce-hosted MCP server, plus ready-to-adapt playbooks for an AI client and for Slack.

| Tool | Apex action | What it does |
|---|---|---|
| `rca_getQuoteRampContext` | GetQuoteRampContextAction | Read-only: lines and ramp segment groups |
| `rca_applyQuoteRamp` | ApplyQuoteRampAction | Build an N-segment ramp. With `replaceExistingRamp: true` (after the user confirms) it rebuilds an existing ramp |
| `rca_addProductToRampSegments` | AddProductToRampSegmentsAction (+ BundleComponentService) | Add a product to all segments or chosen ones, under the bundle when the bundle allows it |
| `rca_evaluateQuoteDeal` | QuoteDealEvaluationAction (+ QuoteSimilarityFinder, QuoteOutlierDetector) | Read-only: health score 0-100, outlier lines, recommendations, complementary products |
| `rca_repriceQuote` | RepriceQuoteAction (ships with **RC-30**) | Reprice and refresh the stored approval level |

The approval tools (`rca_previewQuoteApprovals`, `rca_explainQuoteApprovals`, `rca_submitQuoteForApproval`, `rca_getQuoteApprovalContext`) are delivered by **RC-41**. Together they make one quoting server. The ramp tools run on the **RC-31** engine (`QuoteRampController` v2.3), the same engine behind the Build Ramp Schedule button.

Proven Dec 17–18, 2026 in the source demo org (standard demo pack catalog), driven end to end from an AI client:
- guided quote, evaluate (score 100);
- discount plus reprice, then preview and explain with a what-if;
- 3-year ramp with 5% uplift, add a product to segments [2,3];
- rebuild to 2 × 18 months, add a one-time product to segment 1 only;
- submit twice (Pending, then AlreadyPending).

Tests: 58/58 for the full 12-17 set, then 41/41 for the ramp classes on 12-18.

## Prerequisites

### Required connections
- Salesforce org with Revenue Cloud quoting (the target demo org).

### Other requirements
- **RC-10** Self-Org OAuth: Named Credential `SelfOrgNC`, an authenticated principal, and a permission set granting it to the running users. The ramp tools call Revenue Connect through `RevConnectCallout`.
- **RC-31** v2.3 deployed: `QuoteRampController` and `RevConnectCallout`. The tools share the controller; the Ramp Lines screen is optional.
- Quote fields `RLM_TermMonths__c` and `RLM_EndDate__c` (RC-31 / RC-61).
- A Salesforce-hosted MCP server (McpServerDefinition) that the AI client connects to, or create one. The RC-41 approval tools usually sit on the same server.
- **RC-30** (optional) deploys `RepriceQuoteAction`, the class behind `rca_repriceQuote`. Without RC-30, leave that entry out and reprice through the org's existing tool or the UI.
- Deal evaluation needs quote history. Only quotes sharing **3 or more products** with the evaluated quote are compared.

## Steps

### Step 1: Pre-check
1. Run `sf org list metadata -m ApexClass -o {{ORG_ALIAS}} --json`. Confirm `QuoteRampController` (v2.3: it contains `rebuildGroupRamp`) and `RevConnectCallout` exist; otherwise deploy RC-31 first.
2. Check whether `RepriceQuoteAction` exists (RC-30 deploys it). Drop the `rca_repriceQuote` entry from the fragment if it doesn't.
3. Retrieve the MCP server definition fresh: `sf project retrieve start -m "McpServerDefinition:<server>" -o {{ORG_ALIAS}}`. Note the existing tool count and names; tool names must stay unique.

### Step 2: Deploy the Apex (dry run first)
1. Copy these 10 classes and their meta files into `force-app/main/default/classes/`:
   - GetQuoteRampContextAction, ApplyQuoteRampAction, AddProductToRampSegmentsAction, BundleComponentService;
   - QuoteDealEvaluationAction, QuoteSimilarityFinder, QuoteOutlierDetector;
   - the tests RampAgentActionsTest, BundleComponentServiceTest, QuoteDealEvaluationActionTest.
2. Dry run: `sf project deploy start -o {{ORG_ALIAS}} -d force-app --dry-run -l RunSpecifiedTests -t RampAgentActionsTest -t BundleComponentServiceTest -t QuoteDealEvaluationActionTest -t QuoteRampControllerTest -w 20`
3. Deploy: run the same command without `--dry-run`.
4. Some trial orgs finish a `RunSpecifiedTests` deploy with 0 tests run. Always run the tests yourself afterwards:
   `sf apex run test -o {{ORG_ALIAS}} -n RampAgentActionsTest -n BundleComponentServiceTest -n QuoteDealEvaluationActionTest -c -r human -w 15`
   - Source-org coverage: AddProductToRampSegmentsAction 88, ApplyQuoteRampAction 73, BundleComponentService 81, GetQuoteRampContextAction 89, QuoteDealEvaluationAction 82, QuoteSimilarityFinder 93, QuoteOutlierDetector 86.

### Step 3: Add the tools to the MCP server
1. Paste the `<tools>` entries from `mcp-quoting-tools.xml` into the retrieved McpServerDefinition. Keep every existing entry.
2. Deploy the server definition **after** the classes exist, so the `aa:apex-<Class>` API Catalog entries resolve.
3. If an older `RLM_Quote_Smart_Approval` submit tool exists, change its description to "Fallback submit only; prefer rca_submitQuoteForApproval" (RC-41).

### Step 4: Install a playbook
1. Start from `playbook-ai-client.example.md` (AI client project or skill instructions) or `playbook-slack.example.md` (Slack agent: short threaded replies, mrkdwn bullets, "Reply *yes*" before every write).
2. Follow the template header:
   - keep only tool-map rows whose tool is on the server;
   - replace the approval thresholds with the org's (RC-41 / RC-K12);
   - replace the guided-selling catalog if it isn't the standard demo pack.
3. Pairing rule (RC-K29): every tool on the server appears in the playbook's tool map, and every tool-map row names a tool that exists.

### Step 5: Verify end to end (from the AI client)
1. Reconnect the connector in the AI client and list its tools. Expect the previous count plus the entries you added. A stale connection doesn't show new inputs such as `replaceExistingRamp`.
2. On a Draft quote with a term bundle containing a one-time component:
   - `rca_applyQuoteRamp` (3 × 12 months, 5% uplift), then `rca_repriceQuote`;
   - check that the one-time component exists in segment 1 only, and that the message names it.
3. Call `rca_applyQuoteRamp` again **without** the flag: refused, lists the segments.
4. With `replaceExistingRamp: true` and 2 × 18 months:
   - 2 segments under the same Ramp Schedule;
   - discounts kept;
   - segment 1 uplift empty;
   - quote term 36 months;
   - reprice OK.
5. `rca_addProductToRampSegments` with a one-time product and no segments: lands in segment 1 only.
6. `rca_evaluateQuoteDeal`: a score, comparables (or a clear "no comparables"), and complementary products.
7. The Build Ramp Schedule button on the ramped quote: "already ramped" toast, no change.

## Troubleshooting

### Issue: The client still shows the old tool list or old inputs
**Fix:** Reconnect the connector and list the tools again. Server definition changes don't reach an open connection.

### Issue: Server definition deploy fails on an `aa:apex-...` identifier
**Cause:** the class isn't deployed yet, or it has no `@InvocableMethod`.
**Fix:** Deploy the classes first (Step 2), then the server definition.

### Issue: `rca_applyQuoteRamp` says the quote is already ramped
**Fix:** Expected. Confirm the rebuild with the user, naming the products that will be removed, then pass `replaceExistingRamp: true`. For small changes (dates, uplift, one product in one year), edit the quote directly.

### Issue: An added ramp product has an unexpected quantity (e.g. 5)
**Cause:** `quantity` wasn't passed, so the bundle component's catalog quantity was used.
**Fix:** Always pass `quantity`.

### Issue: "Group ramping is not allowed for One-Time/Evergreen child with Proportional QSM : <product>"
**Cause:** a one-time or evergreen bundle child carries Proportional quantity scaling. Every Revenue Cloud update on that quote then fails.
**Fix:**
- `BundleComponentService` (this recipe) leaves scaling off for such children on ramp adds.
- If the line came from the native configurator, delete it directly, re-add it without scaling, then ramp.
- See RC-31 Troubleshooting.

### Issue: Preview or explain shows approvers that don't match the discounts
**Cause:** the stored approval level only refreshes on reprice (RC-K12).
**Fix:** Call `rca_repriceQuote`, then preview again.

### Issue: Deal evaluation returns no comparables
**Cause:** no other quote shares 3 or more products with this one.
**Fix:** Say so and use `rca_explainQuoteApprovals` instead. With a thin history, seed more quotes (RC-67).

### Issue: Test data errors in a stricter org
- Components under a static bundle must be default components. The tests use `ConfigureDuringSale = 'Allowed'` plus a ProductComponentGroup.
- Updating a QuoteLineItem that still carries `IsPrimarySegment` or `DoesAutomaticallyRenew` fails with "fields being inaccessible". Set the discount on insert, or update a fresh sObject with only Id and the changed field.
- `System.assertEquals(x, y, null)` throws "Argument 3 cannot be null". Always pass a message.

## Notes
- **Write tools ask first.**
  - `rca_applyQuoteRamp` needs an explicit confirm input to rebuild.
  - `rca_addProductToRampSegments` writes immediately, so the playbook does a dry run before calling it.
  - `rca_getQuoteRampContext` and `rca_evaluateQuoteDeal` never write.
- **Reprice after every ramp or product change.** The ramp tools end their message with "Reprice the quote next."
- **Not ported yet (candidates).** These are compare quotes, search quoteable products, add product to bundle (BundleComponentService is already here), product attributes, guided quote build (`rca_buildGuidedQuote`, registered as a **planned tool**: RC-30's builder exists, but no tool entry is shipped or tested yet), and generate quote document. Follow RC-K29 when adding one.
- **Rollback.** Remove the entries from the server definition and redeploy it, then delete the 10 classes. RC-31 stays.
- **Related:** RC-31 (engine), RC-41 (approval tools), RC-43 (approve in Slack), RC-K10 (ramp action rules), RC-K12 (approval level and reprice), RC-K29 (tool and playbook design).
