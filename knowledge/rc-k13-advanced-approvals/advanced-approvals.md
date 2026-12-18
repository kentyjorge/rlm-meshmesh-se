# Advanced Approvals

Reference for MeshMesh. Revenue Management (formerly Revenue Cloud) v68.0 (Winter '27 / Release 264).
Covers the platform approval feature (Flow Approval Processes), not the Salesforce CPQ / Advanced Approvals managed package.

## Core idea

An approval is a Flow of type **Flow Approval Process**, run by Flow Orchestration. The same limits and practices that apply to orchestration apply here.

A submission is one `ApprovalSubmission` for a related record (a quote, an order, or another supported object). Each reviewer assignment is an `ApprovalWorkItem`. The flow decides which steps run, in what order, and who is assigned. The platform writes the submission, work items, and audit rows. Do not insert or update those standard fields yourself.

A record is approvable only when all of these exist:

1. Approval Settings has **Use Flow Approval Process** and **Use Advanced Approvals** on.
2. An active Flow Approval Process whose API name the submit action calls.
3. The submitter can run flows and read `ApprovalSubmission`.
4. Each reviewer is a user, group, or queue, and can read `ApprovalSubmission`.

## Turn it on

Setup → Approval Settings. Permission: Customize Application.

| Setting | What it does |
|---|---|
| Use Flow Approval Process | Enables the flow type |
| Use Advanced Approvals | Enables the Approvals app, objects, and components |
| Send Approval Work Item Assignment Emails to Approvers | Emails the assignee when a work item is created |
| Send Approval Submission Status Email Notifications to Submitters | Emails the submitter on status changes |
| Send approval work item emails only to queue members | Stops queue emails from also going up the role hierarchy. Queue email is capped at 1,000 recipients |
| Use Advanced Approval Delegation | Reviewers delegate with `ApprovalDelegation` records |
| Use Dynamic Approval Notifications | Puts a generative-AI summary in assignment emails and Slack direct messages |

Email approve/reject is a second switch: Setup → Process Automation Settings → **Enable email approval response**. The reply keyword (`Approve`, `Reject`) must be the first line. A comment on that same line is dropped; put the comment on the second line. Also leave **Don't send approver notifications** unchecked on the approval step, or the assignment email never goes out.

After a sandbox refresh or a release, run **Match Production Licenses**. Sandbox users do not pick up the production approval licenses on their own.

## Personas

| Persona | Does | Permissions |
|---|---|---|
| Approval Designer | Builds and activates the flow | Manage Flow, Approval Designer, Read on Approval Submission |
| Approval Submitter | Submits and recalls | Run Flows, Read on Approval Submission |
| Approval Reviewer | Acts on assigned work items. A reviewer is a user, a group, or a queue | Run Flows, Read on Approval Submission |
| Approval Delegate | Acts for a reviewer during an active delegation | Run Flows, Read on Approval Submission |
| Approval Administrator | Org settings; can recall, cancel, reassign, and override any work item. Sees work-item conditions and criteria | Run Flows, Approval Admin, Read on Approval Submission |

Without Read on `ApprovalSubmission`, the Approvals home page does not load.

The Approvals app list actions are **Manage My Approval Submissions** (submitter), **Review My Approval Work Items** (reviewer), and **Manage All Pending Approval Submissions** (admin). A reviewer can also open the work item's Related Record and act from the record page.

## Objects

| Object | Purpose |
|---|---|
| `ApprovalSubmission` | The request. Overall status and the related record |
| `ApprovalWorkItem` | One step assigned to one user, group, or queue. Holds the decision (Approved, Rejected) |
| `ApprovalSubmissionDetail` | Audit row for a change on the submission or a work item |
| `ApprovalWorkItemCriteria` | The entry and exit logic configured for a step |
| `ApprovalWorkItemCondition` | The evaluated result of that logic for a step |
| `ApprovalDelegation` | A reviewer hands work to a user, group, or queue for a date range or indefinitely. New in 264 |

Standard fields on these objects cannot be created, updated, or deleted through the sObject API or through Apex triggers. That DML fails. Change status with the approval invocable actions (including **Override Approval Work Item** for an admin override). Custom fields on the same objects can be updated from API or Apex.

### Sharing

Access to a submission includes every work item under it, until you change that.

Set the `ApprovalWorkItem` org-wide default to **Private** so a reviewer at one step cannot see another step's work items. They then see only items assigned or delegated to them. The submission owner and the submitter can still see the work items and still cannot review or reassign them. Widen work-item access with criteria-based sharing rules.

`ApprovalSubmission` itself defaults to Private. If the **related record** (the quote) is Public Read Only, everyone who can see that record can see its submissions. If the related record is Private, grant the reviewer temporary access with an Apex trigger and take it back when the work item is done.

### List views

Submissions: All, My, Pending. Work items: All, Assigned (includes group, queue, and delegation), Delegated. Submission details: All. Delegations: Approval Delegations from Me, for Me, and All.

## How a workflow is built

Create the flow as **Autolaunched Flow Approval Process (No Trigger)**, or as a record-triggered flow approval process. The autolaunched type ships three input variables. If they are missing, the flow type is wrong.

| Variable | Meaning |
|---|---|
| `recordId` | Id of the record submitted |
| `submitter` | User who submitted |
| `submitterComments` | Comments from the submit screen |

The Help sample that starts a quote approval from Apex passes `submissionComments`, not `submitterComments`. Match the name to the variable on the flow you actually invoke.

The canvas is stages, and stages contain steps.

- A **background step** runs another autolaunched flow. Use one first to load the quote (Get Records on `Quote` where Id = `recordId`) into a record output variable. Decisions then read that variable.
- A **Decision** routes on field values. The discount example reads `Quote.Discount`: no approval at or under 25, one approver over 25, a second approver over 50. That example's decision is on the quote header. A line-item discount does not satisfy it unless something has already rolled the line discount onto `Quote.Discount`.
- An **approval step** runs **Evaluate Approval Requests**. Set the approver type (User, Group, or Queue), the record (`recordId`), and an **approval chain name**. The chain name is the label that groups and orders the approvers. The same chain can be serial inside a stage.

Save the flow under the API name the submit button calls, then activate it. Activation is blocked while the Error tab has anything on it. An Approval Workflow preview component fails when its configured API name does not match this flow.

### Submit button

A quick action that launches the flow sees `$User` as the Automated Process user, not the person who clicked. Pass `submitter` in yourself: a Visualforce page on the record's standard controller, an Apex extension that reads `UserInfo.getUserId()`, and `Flow.Interview.createInterview` with `recordId`, `submitter`, and the comments variable. Put that page on a custom action and add the action to the Lightning page layout. Give the sales profiles access to the page.

A packaged orchestration cannot hard-code a User, Group, or Queue id as the assignee.

### Serial and parallel

| Pattern | How the steps start | When it finishes |
|---|---|---|
| Serial | First step: **When the stage starts, the step starts**. Each later step: **When another step is marked Completed**, watching the previous step's Approved or Rejected status | The request does not reach the next person until the previous one finishes |
| Parallel, same stage | Several steps all set to **When the stage starts, the step starts** | **First response** completes the chain on the first decision, or **all must approve** waits for every assignee |

Put one level of parallel work in one Stage so the flow does not move on until that level is done. A chain can still be serial inside that stage.

Two people in the same group or queue can open the same work item. The first completion wins. The second gets an already-completed error. That is expected.

### Stage exit (the deadlock)

**When all steps have been marked Completed** waits for every step in the stage, including steps whose entry condition never became true. A 15% discount that only starts the "over 10%" step leaves the "over 20%" step unstarted, and the stage waits forever.

Use **When the specified requirements are met, the stage is marked Complete**, and cover every path: no step required, only the first step required and approved, both required and complete, and the first step rejected so the second never runs.

## Resubmission: Smart Approvals and rule-based auto-approval

Both skip a manual review on **resubmit only**. The previous submission must be Rejected or Recalled, must have reached at least two steps, and at least one of those steps must have been approved. A fully approved submission cannot be recalled. The next submit is a new request and is not eligible.

| | Smart Approvals | Rule-based auto-approvals |
|---|---|---|
| Where | Approval step → **Use Smart Approval** | Approval step → **Set custom logic for auto-approvals**, then a boolean in **Approve Step** |
| Decision | Re-checks that step's entry conditions against the previous submission. Unchanged, still-in-range values skip the reviewer | Any logic you write. Optional standard action `getPreviousRelaRecDetails` loads the prior related record. Inputs: `flowOrchestrationInstanceId`, `stepApiNamesList`. Output: `previousRelatedRecordDetails`, in the same order as the step names |
| Typical use | Discount still inside the same approver's band | The change between submissions is under a delta you define |

Smart Approval constraints that make the step, or the whole flow, ineligible:

- Entry condition **When the specified evaluation flow returns True**. An evaluation flow used as an entry or exit condition makes the **entire flow** ineligible. Put the condition on the step instead.
- **When the stage starts, the step starts** when a Decision sits in front of that stage. Fold the decision criteria into the step's own entry conditions.
- More than 30 conditions, a `NOT` operator, or a data type other than Number or Text. Apex and Record types are not evaluated. Skip specific condition numbers (comma-separated) in **Smart Approval Skip Conditions**; a resource or an invalid number means nothing is skipped.
- The active flow version changed between the original submit and the resubmit.
- A work item was reassigned during the original run.

## What the user sees on the record

Add these in Lightning App Builder (Customize Application). For **Approval Workflow**, set the autolaunched flow's API name or the preview errors.

| Component | Shows |
|---|---|
| Approval Workflow | Preview of chains, conditions, and assignees. Sorts by chain name, then sequence. Creates and updates nothing |
| Approval Trace | Work items already associated with the record |
| Orchestration Work Guide | Pending work items for the assigned user |
| Chatter | Record feed |

Preview needs Run Flows. Open the record and click Preview.

## Delegation

Turn on **Use Advanced Approval Delegation** before creating records. After it is on, delegations stored on the user record no longer apply. Reviewers must create `ApprovalDelegation` rows.

A delegate must be an active user. A group or queue needs at least one member. A reviewer cannot delegate to themselves. Date ranges for the same approver cannot overlap. The record cannot be deleted; end it early by setting the end date. Delegates get assignment and reassignment email. They do not get Slack notifications.

## Email templates

One template per flow + step + notification reason. The template's related entity must be the workflow's target object, and the template must be Available for Use. A template with no step applies to every step that has no template of its own. An approval-alert content definition overrides the template set on the step. If the template uses an Apex controller, the Automated Process user needs access to that class or the custom template is skipped. Reassignment emails can contain the literal word "null" in the body.

## Execution failures

A failed interview is usually two steps locking the same record, or the work-item screen failing to render. Look in Setup → Paused and Failed Flow Interviews, and in the error email to the admin. An invalid flow name, or a fault with no fault path, is the same class of failure as any other orchestration.

## Quote path (minimum)

1. Designer activates a Flow Approval Process (the Help walkthrough names it Discount Threshold Approval) whose decisions read the quote fields you actually populate.
2. Add the Visualforce submit action to the quote layout, pointed at that flow's API name.
3. Rep builds the quote, saves pricing, clicks the submit action, enters comments.
4. Reviewers act from the Approvals app, the work item, the quote's Approvals area, email, or Slack.
5. An admin can override a work item the assignee has not completed.

## Not verified here

Which objects can be the related record, beyond quotes and orders, is an org capability. Help says an approval can be triggered only from supported objects. Confirm on the target org before designing a flow for anything other than Quote.
Field-level requirements on `ApprovalSubmission` and `ApprovalWorkItem` are not listed here. Describe them in the org before writing queries or custom fields.

## Sources

- `docs/salesforce/264/help/articles/ind.approvals_advanced_approvals.htm.md` and the `ind.approvals_*` articles under it
- `docs/salesforce/264/release-notes/articles/release-notes.rn_advanced_approvals.htm.md` (`ApprovalDelegation`, work-item private sharing, delegation replacing user-record delegates)

Source: adapted from Salesforce Revenue Cloud Base Foundations (bgaldino/rlm-base-dev, Apache 2.0): its advanced-approvals, product catalog and load-order (qb-pcm), and usage-setup material, Release 264. Paraphrased; see NOTICE.
