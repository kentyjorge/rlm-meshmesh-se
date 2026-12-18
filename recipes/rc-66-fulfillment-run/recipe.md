# RC-66 Lifecycle · Fulfillment Run (follow and advance DRO plans)

> **Status: validated** on a QuantumBit admin demo org (Release 264, Dec 18 2026). The RC-67 order activations decomposed automatically into 11 fulfillment plans. One plan was driven to completion by completing its manual-step Tasks, and the rest were left mid-flight for the demo. It adds **no configuration**: it uses the shipped Dynamic Revenue Orchestrator (DRO) step definitions and decomposition.
> Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), DRO plans and fulfillment operations, reviewed 05fd64ac.

## Overview
Demo story: "The order activates and DRO decomposes it into a fulfillment plan. Ops completes *Provision Licensing/Features*. Billing is marked initiated, then the invoice is posted and the payment received, and the plan completes. Meanwhile other orders are still in flight."

- **You don't create plans.** DRO generates `FulfillmentPlan` and `FulfillmentStep` records when an order is activated. The QB build's step definitions are already loaded. (*Verified*: 10 activated orders created 11 plans and 14 fulfillment orders.)
- **Manual steps create Tasks** (subject = step name, related to the **Order**, owned by the fulfillment user). Completing the Task completes the step and starts the next one.
- **Milestones can complete on their own.** *Initiate Billing* completed without a user as soon as its predecessor finished.

## Prerequisites
- Activated orders, for example from RC-67. DRO enabled with the QB step definitions (default build).

## Files
- `advance_plan.py.txt`: rename to `.py`. It completes open Tasks on one order round by round and prints each step's state until the plan completes.

## Steps

### Step 1: See what's in flight (read-only)
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Name, State, SourceIdentifier FROM FulfillmentPlan ORDER BY Name"
sf data query -o {{ORG_ALIAS}} -q "SELECT FulfillmentPlan.Name, Name, StepType, State FROM FulfillmentStep WHERE State NOT IN ('Completed','Skipped') ORDER BY FulfillmentPlan.Name"
sf data query -o {{ORG_ALIAS}} -q "SELECT Subject, Status, What.Name FROM Task WHERE Status != 'Completed' AND What.Type = 'Order'"
```
`FulfillmentPlan.SourceIdentifier` is the order id.

### Step 2: Advance one plan
```bash
python3 advance_plan.py {{ORG_ALIAS}} <OrderId>
```
Validated sequence (QB standard order template, plan 000000002):

| Round | Action | Steps after |
|---|---|---|
| 1 | Complete Task *Provision Licensing/Features* | Provision ✔, **Initiate Billing ✔ (milestone, automatic)**, Post Invoice in progress |
| 2 | Complete Task *Post Invoice* | Receive Payment in progress |
| 3 | Complete Task *Receive Payment* | **Plan Completed**; order orchestration status `Completed` |

In the UI, the same happens when the assignee marks the Task complete, or completes the step from the order's fulfillment plan view.

### Step 3: Leave others mid-flight for the demo
Show the in-progress plans (*Provision Licensing/Features* open) next to the completed one. The usage order (QB-DB from RC-24) has its own steps: *Activate Tokens*, *Post Invoice*.

## Verification (org read-back)
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT State, COUNT(Id) n FROM FulfillmentPlan GROUP BY State"
sf data query -o {{ORG_ALIAS}} -q "SELECT OrderNumber, OrchestrationSbmsStatus FROM Order WHERE Id = '<ORDER_ID>'"
sf data query -o {{ORG_ALIAS}} -q "SELECT Name, StepType, State, ActualCompletionDate FROM FulfillmentStep WHERE FulfillmentPlan.SourceIdentifier = '<ORDER_ID>'"
```
After the run: 5 plans Completed, 6 In Progress, and the advanced order's orchestration status was `Completed`.

## Things to know
- **Billing doesn't wait for fulfillment.** Activation already created the assets and billing schedules (RC-67/RC-84). Steps named *Initiate Billing*, *Post Invoice* and *Receive Payment* are **markers**; completing them doesn't create invoices or payments. Say so in the demo, or tie them to real billing events with flows.
- **Fulfillment orders stay Draft.** The technical `FulfillmentOrder` rows (FO-xxxx) didn't change status when the plan completed. Read progress from the plan and steps, not from fulfillment orders.
- **One Task title per step.** On a multi-line order, the Task doesn't say which line it's for.
- **Changes to orders in flight:** an amendment while the order is still fulfilling may be limited by a step's *point of no return*. Test that per step (RC-K24).
- **Fallout and retries** need DRO's fallout and jeopardy decision tables, created by a Setup action rather than settings metadata. Without them, a failing step falls out with no retry.

## Cleanup
Runtime plans and steps belong to the orders; leave them. Completed Tasks remain as activity history.

## Notes
- Feeds: the order-to-cash story after RC-67, alongside RC-84 billing.
- Concepts, authoring rules and runtime behaviour: RC-K24.
