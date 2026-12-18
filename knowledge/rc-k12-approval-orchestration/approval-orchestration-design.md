# RC-K12 Knowledge · Approval Orchestration Design

**Used by:** A5 (RC-41 approval tools, RC-40 clauses), A4 (storyline S4), A0 (gap G-07 / RC-42).
**Read when:** setting up or explaining quote approvals, writing RC-41's rules digest, or when a quote doesn't route the way the storyline expects.
**Revenue Cloud line:** RLM v68.0.

| Tag | Meaning |
|---|---|
| [doc] | User's *Approval Orchestration* reference (and the catalog doc's approvals section) |
| [org] | Verified read-only in the QuantumBit reference org, Dec 2026 (flow metadata retrieved) |

## 1. The shipped orchestration
`RLM_Quote_Smart_Approval`, label "RLM Quote Smart Approval", `processType` **ApprovalWorkflow**, **Active** (version 1 in the org), API 68.0 [doc][org]. Its description: it uses Smart Approvals and Agentforce for the approval email body [doc][org].

**Input variables** [org]: `recordId`, `submitter`, `submissionComments`, `firstApprover`. These are compatible with RC-41's `QuoteApprovalService.submitForApproval`, which sends the first three.

| Stage | Step (API name) | Entry condition [org] |
|---|---|---|
| Query Quote for Approval Criteria | `QueryApprovalData` → subflow `RLM_Quote_Approval_Data` | always |
| Quote Approval Level 1 | Set Quote Approval Status Pending | always |
| | `Manager_Approver` (Discount) | `DiscountApprovalLevel > 0` |
| | `Director_Approver` | `DiscountApprovalLevel ≥ 2` **and** the Manager approved |
| | `VP_Approver` | `DiscountApprovalLevel ≥ 3` **and** the Director approved |
| | `Payment_Terms` (Finance) | `PaymentTerms ≠ Net 30` (independent of the discount chain) |
| Update Quote Status to Approved / Rejected | via `RLM_AA_Set_Quote_Status` | outcome |

**Answers the doc's open question:** the discount chain is **sequential** (Director waits for the Manager, VP for the Director). The Payment Terms step has no dependency on it, so it can run alongside.

**Data subflow `RLM_Quote_Approval_Data`** [org]:
- **Reads:** `Quote.RLM_Approval_Level__c` (→ DiscountApprovalLevel), `Quote.RLM_Payment_Terms__c` (Net 30/45/60/90) and `OriginalActionType`.
- **Flags:** HasSoftware / HasHardware from the line products' `Family` (Software / Hardware).
- The approval level comes from pricing: the line attribute `RLM_Approval_Level_Calc__c` and `RLM_Approval__c` are on the sales transaction context (RC-K8). The procedure step that computes them wasn't read; check thresholds in the org's pricing procedure before quoting exact percentages in a script.

**Companion flows (all Active)** [org]: `RLM_Quote_Approval_Data`, `RLM_Quote_Approval_Comments`, `RLM_AA_Set_Quote_Status`, `RLM_AA_Evaluate_Approval_Request`. Apex `RLM_AA_Submit_Approval` is also present, and the Quote action `RLM_Submit_for_Approval` exists.

**Notifications** [doc] (`ApprovalAlertContentDef`, loaded by `prepare_approvals`):

| Alert | Step | Template |
|---|---|---|
| RLM Quote Discount Approval Alert | `Manager_Approver` | RLM Quote Discount Approval Template |
| RLM Quote Payment Term Approval Alert | `Payment_Terms` | RLM Quote Payment Terms Approval Template |

Director and VP have no alert rows.

## 2. RC-41 in a QuantumBit org
- `approvals.flowApiName = RLM_Quote_Smart_Approval`, `dataFlowApiName = RLM_Quote_Approval_Data`. The default Explain class expects different subflow outputs, so use Get Quote Approval Context, **or** RC-41 **Variant B** (fixed thresholds, no DML), which fits this flow. Variant B was proven Dec 17, 2026: 7/7 tests, live preview and explain with a what-if.
- `headerFields`: `RLM_Payment_Terms__c`, `RLM_Approval_Level__c`, `RLM_Discount_Percent__c`, `RLM_TermMonths__c`.
- **Rules digest** (paste into the agent instructions):
  > Discount: the quote's approval level (from pricing) above 0 → Manager; 2 or more → Director after the Manager approves; 3 or more → VP after the Director approves. Finance: payment terms other than Net 30 → Payment Terms approval, alongside the discount chain. Any rejection rejects the quote; full approval sets the quote to Approved.
- **Legal chain:** the QuantumBit flow has **no** Legal or clause step. If the demo wants a clause-driven Legal approval (RC-40 checkboxes), that is a flow change. Capture it as RC-42 (G-07); don't edit the shipped flow in place.
- **Preview API:** `POST /services/data/v68.0/connect/advanced-approvals/approval-submission/preview`.
  - Body: `flowApiName`, `objectApiName` = Quote, `recordId`; `inputParameters` from 67.0.
  - Returns levels, chains, approvers and conditions without submitting [doc].
  - RC-41 calls it through `SelfOrgNC` (RC-10, auth provider **RevCloud**).
- `ApprovalSubmission` and `ApprovalWorkItem` are platform-owned. Standard-field DML on them fails [doc].

## 2b. Where approvals show up in the demo (v2.2)
- **RC-30 Guided Quote** Confirm screen: 15%+ Manager; 25%+ Manager → Director; 35%+ Manager → Director → VP; plus Finance when terms aren't Net 30. These are the discount percentages the reference org's pricing maps to approval levels 1–3; re-check against the org's procedure.
- **RC-43 Approve in Slack:** Slack record layouts for `ApprovalWorkItem` (chain, condition, submission, assigned to, comments, parent work item, status, related record) and `Quote`. Work item fields are platform-locked read-only; the decision comes from the approval card. Needs the Slack workspace connected and approvers' Slack accounts linked.
- **RC-60 v3 has no approval gate** by default: approve the quote before Close Won & Create Order (optional gate: generator `APPROVAL_FIELD`).

## 2c. Approval level freshness, status, and deriving thresholds (Dec 17, 2026)
- **The level only refreshes on reprice.**
  - `Quote.RLM_Approval_Level__c` is a MAX roll-up of `QuoteLineItem.RLM_Approval_Level_Calc__c`.
  - Only pricing stamps the line field; no flow sets it.
  - Preview, the orchestration and `RLM_Quote_Approval_Data` all read the stored value.
  - After any discount or terms change: **reprice → preview → explain/what-if → submit**. The RC-36 playbooks follow this order.
- **Quote.Status can stay Draft after submit.** The ApprovalSubmission is InProgress with its work items (e.g. two Manager items: Discount and Payment Terms), but the status was still Draft a minute later. Read `ApprovalSubmission` / `ApprovalWorkItem` for the real state. If the demo shows Status, check which field the orchestration's "set Pending" step writes.
- **Deriving the threshold table for a new org** (needed for RC-41 Variant B, RC-30's confirm screen and the playbook's approval section):
  1. Read the pricing procedure element that sets `RLM_Approval_Level_Calc__c` (the discount → level bands).
  2. Read each orchestration step's entry condition (level ≥ n, payment terms ≠ standard, clause flags).
  3. Read the step order and the approver groups.
  4. Write one table: band → level → step → approver group. Use it in Variant B's constants, the playbook and the RC-30 confirm text, all in the same change.
  - Never copy a threshold table, or an Explain class, from another customer.
- **Example (standard demo pack org, Dec 2026):**

| Condition | Level | Step | Approver group |
|---|---|---|---|
| any line ≥15% | 1 | Manager | Manager group |
| any line ≥25% | 2 | Director (after Manager) | Director group |
| any line ≥35% | 3 | VP (after Director) | VP group |
| payment terms ≠ Net 30 | n/a | Payment Terms | Manager group |

## 3. Clauses (RC-40)

| Item | Doc (repo CLM plan) | QuantumBit org |
|---|---|---|
| Clause categories | Contract (`ContractClauseCategory`), Retail (`DisclosureCategory`) | **`QBD_Commercial_Terms`** (`ContractClauseCategory`) only |
| Clause sets | 20 (16 Active, e.g. SCOPE OF SERVICES, LIMITATION OF LIABILITY, PRICE AND PAYMENT TERMS, TERMINATION; 4 Draft) | **0** |
| CLM state machine | 2 definitions, 11 actions, 24 values, 47 transitions, 41 transition actions | not checked |

**RC-40 in standard mode:** build the clause set in `QBD_Commercial_Terms`. The doc's active clause names make a good default set. Payment terms already live on `RLM_Payment_Terms__c`; the clause checkboxes are new (A5).

## 4. Designing a new orchestration (G-07 → RC-42), house pattern
1. Build an **ApprovalWorkflow** flow on Quote. Its inputs must include `recordId`, `submitter`, `submissionComments` (RC-41 contract).
2. First stage: an autolaunched **data subflow** that returns every criterion (levels, terms, clause flags), so entry conditions stay simple.
3. One stage per approval level. Put independent chains (Discount, Finance, Legal) in the same stage, and gate sequential steps on the previous step's `approvalDecision = Approve`.
4. Final stages set the quote status through a small autolaunched flow, like `RLM_AA_Set_Quote_Status`.
5. Add `ApprovalAlertContentDef` rows for every step that should email.
6. Activate a new version; don't edit the active one. Recall stale submissions on test quotes.

- **Adding a dimension to the shipped flow (Release 264, upstream checklist):**
  1. Add the fact to `RLM_Quote_Approval_Data`.
  2. Declare it in `QueryApprovalData` `outputConfigParams`.
  3. Add the trigger as an OR on the requires-approval decision.
  4. Add one approval step with a unique chain name and an explicit entry condition.
  5. Add two stage-exit conditions (Completed, and the inverse trigger) plus one `(completed OR not triggered)` group in the exit logic.
  6. Add the step to the `rejectedQuote` formula.
  7. Add one alert row and one email template.

  Don't change the submit action, comments flow, submit Apex, evaluate screen or set/reset status flows. Worked example: RC-42 (Legal chain from RC-40 clause flags). Source: Revenue Cloud Base Foundations (Apache 2.0), reviewed 05fd64ac.

## 4b. Changing an existing orchestration (field lessons, Dec 2026)
- **Stage exit conditions.** A stage closes when its own exit rule is met. In `RLM_Quote_Smart_Approval`, stage "Quote Approval Level 1" uses pairs of "step Completed OR step not needed", e.g. `((1 OR 2) AND (3 OR 4) AND (5 OR 6) AND (7 OR 8) AND 9) OR 10`. **When you add a step, add its pair to the exit logic.** Otherwise the new work items are created and instantly set to `Withdrawn`, and the submission shows Approved with nobody approving.
- **Versions.** Retrieve and back up the active version, patch the retrieved file, and deploy it as a new version. To switch back, Tooling `PATCH /tooling/sobjects/FlowDefinition/<id>` with `{"Metadata":{"activeVersionNumber":1}}`, then confirm with `SELECT ActiveVersion.VersionNumber FROM FlowDefinition` (the CLI only prints a warning). Recall in-progress submissions on demo quotes before deleting versions; never force-delete an active version.

## 4c. Pricing procedure versions (same lessons apply to RC-K2 work)
- Deploy retrieved procedures at **API 68.0** (`sourceApiVersion` 68.0, `--api-version 68.0`). At 66.0 the deploy fails with "Property 'dataType' not valid".
- Never redeploy an **active** version; changes go into a new version.
- Switch versions with **deactivate → poll until false → activate → poll until true**, in separate runs. Version DML can return `UNKNOWN_EXCEPTION` and still take effect, so verify by query. Never leave the procedure with no active version.
- `LatestVersionSnapshotId not found …` is intermittent. The sequence that worked (the source demo org, Dec 15): deploy V1 Active / V2 Draft → **keep** the Draft V2 → deactivate V1 by record update, poll until false → immediately deploy V1 Inactive / V2 Active (V1 backup as fallback). Deleting the Draft V2 first did **not** help there.
- **Activate by deploy, never by record update:** a version activated by updating `ExpressionSetVersion.IsActive` reads true but isn't used at runtime.
- **Leftover runtime versions:** an enabled `CalculationProcedureVersion` with no matching `ExpressionSetVersion` (left by a deleted design-time version) blocks a new version with `duplicate value found: CalculationProcedureId`. Compare the two lists; back up, then delete the extra with Apex DML (allowed), with the user's OK. After undoing a V2, confirm its runtime version is gone too.
- **Status sources can disagree:** the retrieved `<status>`, Tooling `ExpressionSetDefinitionVersion.Status` and runtime `ExpressionSetVersion.IsActive`. Check all three before building.
- After any pricing data sync, wait 60–70 seconds before testing prices; the sync is asynchronous.

## 5. Symptoms → fix

| Symptom | Likely cause | Fix |
|---|---|---|
| Quote with a discount never routes | `RLM_Approval_Level__c` empty: pricing didn't compute the level, or the quote wasn't re-priced | Re-price (place with Force), then check the field |
| Only the Manager is notified for Director/VP | No alert rows for those steps | Add `ApprovalAlertContentDef` rows, or tell the presenter |
| Net 30 quote still needs Finance | Payment terms field blank or a different value | Set `RLM_Payment_Terms__c` = Net 30 |
| Preview shows fewer steps than live | Preview under-reports background-gated steps | After submit, RC-41 reads live work items |
| Submit fails | Flow inactive, or input names differ | Check §1 inputs and active status |
| Legal approval expected but absent | The QB flow has no Legal step | RC-42 / G-07 |
| Preview or submit uses an old level after a discount change | The level only refreshes on reprice | Reprice first (§2c) |
| Quote.Status still Draft after submit | The orchestration's status step writes elsewhere or runs later | Check ApprovalSubmission and work items (§2c) |
| New steps show `Withdrawn` right after submit | The stage's exit conditions don't include the new steps | Add "Completed OR not needed" pairs for each new step (§4b) |
