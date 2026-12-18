# S17 · `rc-approval-orchestration`

**Tier 3** · score 7/12 (recurrence 2, variability 2, risk 2, tooling ready 1) · size M · status: proposed

## Description (front matter)

> Use when reading or changing a Revenue Cloud quote approval orchestration (ApprovalWorkflow flow): write the rules digest for agents, add a step with the right stage exit logic, or switch the active flow version.

## Use when

- Approval agent tools need a rules digest
- New approval level or Legal step

## Do not use for

- Slack layouts (RC-43 recipe)

## Inputs

- approval flow API name, data subflow, step definition

## Operations

1. **Discover**
   - Active ApprovalWorkflow flow and its inputs (recordId, submitter, submissionComments)
2. **Digest**
   - Summarise rules into the agent playbook slot
3. **Change**
   - New version with the step + "Completed OR not needed" exit pair; switch activeVersionNumber via Tooling
- **Derive the threshold table** before writing explain logic, playbook text or the RC-30 confirm text (RC-K12 §2c):
-   - pricing element that sets `RLM_Approval_Level_Calc__c` → discount bands;
-   - orchestration step entry conditions → steps;
-   - step order and approver groups.
-   - Write one table and use it everywhere in the same change.

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-41-quote-approval-agent-tools/recipe.md` | flow contract and digest steps |

## Guardrails (known errors and fixes)

- New steps show Withdrawn immediately: missing exit-logic pair
- Re-price before checking the approval level
- Standard-field DML on ApprovalSubmission / ApprovalWorkItem fails
- Recall submissions before deleting versions
- The stored approval level (MAX roll-up of `RLM_Approval_Level_Calc__c`) only refreshes on reprice: always **reprice → preview → explain/what-if → submit**.
- `Quote.Status` can stay Draft after a successful submit: read `ApprovalSubmission` / `ApprovalWorkItem` for the real state.
- Fixed-threshold Explain (RC-41 Variant B) is org-specific and does no DML. Never copy it between customers unchanged.

## Verification (read-only)

- Preview returns expected steps; submit Pending then AlreadyPending

## Reference material

- `knowledge/rc-k12-approval-orchestration`
- `knowledge/rc-k13-advanced-approvals`

## Recipes that will call it

RC-41, RC-43, future RC-42

## Proposed package layout

```
skills/rc-approval-orchestration/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
