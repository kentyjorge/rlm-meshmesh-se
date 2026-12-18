# RC-42 Deal Desk · Approval Orchestration (add an approval chain to the QuantumBit quote approval)

> **Status: DRAFT, not yet validated on an org.** It is written from the shipped QuantumBit approval flow and from the upstream rules measured on Release 264. Validate it on the user's validation org before RC-00 marks it Standard. It closes G-07 once validated.
> Source: Salesforce Revenue Cloud Base Foundations (Apache 2.0), advanced approvals and the post-approvals metadata, reviewed 05fd64ac. Paraphrased in our own words.

## Overview
QuantumBit orgs ship one Advanced Approvals workflow on Quote, `RLM_Quote_Smart_Approval` (an `ApprovalWorkflow` flow running on Flow Orchestration). It has two approval dimensions:
- **Discount**: a serial chain Manager → Director → VP, driven by `DiscountApprovalLevel` (1–3).
- **Finance**: one step when `PaymentTerms` isn't "Net 30".

This recipe adds a **third dimension (default: Legal)**, triggered by the RC-40 clause checkboxes. The same steps work for any new dimension, such as a Deal Desk desk review or a margin floor. It **extends the shipped workflow**; it doesn't create a second one.

How the shipped flow is put together (QuantumBit, Release 264):

| Stage | Step | Type | Entry condition | Chain |
|---|---|---|---|---|
| Query Quote for Approval Criteria | QueryApprovalData | background → `RLM_Quote_Approval_Data` | always | n/a |
| Quote Approval Level 1 | Set_Quote_Approval_Status_Pending | background → `RLM_AA_Set_Quote_Status` | always | n/a |
| | Manager_Approver | approval → `RLM_AA_Evaluate_Approval_Request` | `DiscountApprovalLevel > 0` | Discount |
| | Director_Approver | approval | `DiscountApprovalLevel >= 2` AND Manager approved | Discount |
| | VP_Approver | approval | `DiscountApprovalLevel >= 3` AND Director approved | Discount |
| | Payment_Terms | approval | `PaymentTerms != 'Net 30'` | Finance |
| Update Quote Status to Approved / Rejected | Set_to_Approved / Set_to_Rejected | background | stage routing | n/a |

The Level 1 stage closes with one "completed OR not needed" pair per approval step, plus a rejection shortcut:
`((1 OR 2) AND (3 OR 4) AND (5 OR 6) AND (7 OR 8) AND 9) OR 10`.
Approvers are assigned by **public group** name (for example `Manager`).

## Rules (upstream, Release 264)
1. **Reduce every condition to one value of a supported type before the approval stage.** Number or Text is the documented-safe type. Line values can't be tested directly, so roll them up into a quote-level number or text in the data subflow. **Smart Approvals have no NOT operator**; express "not triggered" as the inverse comparison (e.g. `LegalReviewRequired < 1`).
2. **One serial chain per dimension, each with a unique chain name.** Independent chains (Discount, Finance, Legal) sit in the same stage and run in parallel.
3. **Every new step needs its stage-exit pair**, `(Step.Status = Completed OR not triggered)`. Without it, the stage either never closes, or exits before the step runs and the new steps show `Withdrawn`.
4. **Add the new trigger to the "requires approval" decision**, or a quote that triggers only the new dimension goes straight to Approved.
5. **Add the step to the rejection formula** (`rejectedQuote`) so a rejection there routes to Rejected.
6. **Activate a new version; never edit the active one.** A new active version ends Smart Approval eligibility for resubmissions of earlier submissions. Recall stale test submissions.
7. **Reprice before submitting.** Approval levels are written by pricing, and there's no staleness guard.
8. **Verify with a real submission.** Preview doesn't show steps that depend on the background data step, and doesn't tell AND from OR.
9. Submit by starting the approval flow (invocable `RLM_AA_Submit_Approval` or the quote's Submit for Approval action). There is no "submit" approval invocable action.

## Prerequisites
- A QuantumBit org with `RLM_Quote_Smart_Approval` active (check below).
- RC-40 installed if Legal is driven by clauses (`Quote.Include_Limitation_Clause__c`, `Quote.Auto_Renewal_Clause__c`).
- A public group for the new approvers (default `Legal`), with at least one member.
- RC-41 (optional): approval tools for agents read the new step automatically once it's live.

## Steps

### Step 0: Pre-check (read-only)
```bash
sf data query -o {{ORG_ALIAS}} --use-tooling-api -q "SELECT DeveloperName, ActiveVersionId, LatestVersionId FROM FlowDefinition WHERE DeveloperName IN ('RLM_Quote_Smart_Approval','RLM_Quote_Approval_Data','RLM_AA_Evaluate_Approval_Request','RLM_AA_Set_Quote_Status')"
sf data query -o {{ORG_ALIAS}} -q "SELECT Id, DeveloperName FROM Group WHERE Type = 'Regular' AND DeveloperName IN ('Manager','{{APPROVER_GROUP}}')"
sf data query -o {{ORG_ALIAS}} -q "SELECT COUNT() FROM ApprovalSubmission WHERE Status = 'Pending'"
```
- All four flows must be active. If `RLM_Quote_Smart_Approval` is missing, stop: this recipe extends it. A custom org needs the full flow, which is out of scope here.
- Retrieve and **back up** the active versions of `RLM_Quote_Smart_Approval` and `RLM_Quote_Approval_Data` before editing.

### Step 1: Add the approval fact to the data subflow
In `RLM_Quote_Approval_Data`, add a **Number** output `LegalReviewRequired`:
- 1 when `Include_Limitation_Clause__c` or `Auto_Renewal_Clause__c` is true;
- 0 otherwise.

Add both fields to the Get Records step and an assignment that sets the value. Deploy it as a new version. Number (not Boolean) keeps it inside the safe Smart Approval types.

### Step 2: Declare the output on the background step
In `RLM_Quote_Smart_Approval`, add `LegalReviewRequired` to `QueryApprovalData`'s `outputConfigParams`. Conditions can then read `QueryApprovalData.Outputs.LegalReviewRequired`.

### Step 3: Add the approval step
Add one `stageSteps` entry in stage `Quote_Approval_Level_1`, modelled on `Payment_Terms`:
- `name` `Legal_Approver`, `label` "Legal Review", `actionType` `stepApproval`, `actionName` `RLM_AA_Evaluate_Approval_Request`.
- `assignees`: `assigneeType` Group, value `{{APPROVER_GROUP}}`.
- `entryConditions`: `QueryApprovalData.Outputs.LegalReviewRequired GreaterThan 0`. Use an explicit entry condition, not a stage-start rule.
- Inputs: the same as `Payment_Terms`, except `ActionInput__ApprovalChainName = Legal`, which must be unique, and `ActionInput__CanUseSmartApproval = true`.

### Step 4: Stage exit, decision and rejection
- Add two exit conditions to `Quote_Approval_Level_1`: `Legal_Approver.Status EqualTo Completed` and `QueryApprovalData.Outputs.LegalReviewRequired LessThan 1`.
- Rewrite `exitConditionLogic` so the new pair sits inside the AND group. With the new conditions numbered 11 and 12:
  `((1 OR 2) AND (3 OR 4) AND (5 OR 6) AND (7 OR 8) AND (11 OR 12) AND 9) OR 10`.
  Renumber to match the actual order in the file.
- Add `LegalReviewRequired > 0` as an OR condition on the **requires-approval** decision.
- Add `Legal_Approver` to the `rejectedQuote` formula.

### Step 5: Notification
Create an `ApprovalAlertContentDef` row for the Legal step, with an email template, so the group is emailed. Without it, only the in-app work item appears.

### Step 6: Deploy as a new version and activate
Deploy both flows at **API 68.0** as new versions, then activate. If activation needs it, switch versions through Tooling `FlowDefinition` `activeVersionNumber`, and verify by query (below).

## Verification (org read-back)
1. **Versions:** the Step 0 FlowDefinition query shows `ActiveVersionId` = the new version for both flows.
2. **No-approval path:** a quote at level 0, Net 30, with no clauses → submit → status Approved, and no `ApprovalWorkItem` rows.
3. **Legal only:** check `Include_Limitation_Clause__c`, reprice, then submit. Expect exactly one pending work item for the Legal group. Approve it; the quote becomes Approved.
4. **Parallel:** level 2 + Net 60 + a clause → Manager, Finance and Legal start together and Director starts after Manager. Reject Legal → the quote becomes Rejected.
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Id, Status, ApprovalChainName, AssignedTo.Name, CreatedDate FROM ApprovalWorkItem WHERE RelatedRecordId = '<QUOTE_ID>' ORDER BY CreatedDate"
sf data query -o {{ORG_ALIAS}} -q "SELECT Id, Status, RLM_Approval_Status__c FROM Quote WHERE Id = '<QUOTE_ID>'"
```
Field names on `ApprovalWorkItem` can differ by release. Describe the object on the validation org and fix the query before you mark this validated.

## Rollback
Reactivate the backed-up versions of both flows (Tooling `FlowDefinition` `activeVersionNumber`), then recall any pending test submissions.

## Notes
- Keep thresholds in one place. Upstream notes that policy is hardcoded in the flow conditions and recommends externalising thresholds before adding a third dimension beyond Discount and Finance. For a demo, inline is fine; for a customer build, use a custom metadata or decision table.
- RC-K12 §4 has the general pattern, and RC-K13 the platform reference.
