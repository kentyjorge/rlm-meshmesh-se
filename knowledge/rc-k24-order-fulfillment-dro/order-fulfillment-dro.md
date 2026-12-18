# RC-K24 Knowledge · Order Fulfillment (Dynamic Revenue Orchestrator)

Release 264 (API 68.0). Used by RC-66, RC-67 and RC-63/64.
Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), DRO plans, reviewed 05fd64ac. Paraphrased. *Verified here* means re-checked on our QuantumBit admin demo org (Dec 18 2026).

## 1. Configuration vs runtime
| Layer | Objects | Who creates it |
|---|---|---|
| Configuration | Product fulfillment decomposition rules, step definition groups, `FulfillmentStepDefinition`, dependencies, scenarios, workspaces, assignment rules | You author these (the QB build ships a standard set: 10 step definitions *verified*) |
| Runtime | `FulfillmentOrder` (technical), `FulfillmentPlan`, `FulfillmentStep`, Tasks | **DRO generates them when an order is activated.** Never author them (*verified*: 10 orders created 11 plans and 14 fulfillment orders) |

`FulfillmentPlan.SourceIdentifier` = the order id. `Order.OrchestrationSbmsStatus` shows *Decomposed* → *Completed*.

## 2. Authoring rules
- Discover the org's settings, schema and existing configuration before writing; the target wins over the docs.
- Resolve products, groups, steps, providers, users and queues by unique keys, and stop on ambiguity.
- Load parents before children. Validate decomposition and dependency graphs (direction, scope, condition resources).
- For an existing org, capture a before-state and review the field-level delta. Omitted fields mean "preserve".
- Inspect condition JSON and rule-library alignment, and re-verify rule evaluation after any change.
- A `ManualTask` step needs an assignment and **no callout provider**.
- **Settings metadata doesn't finish DRO setup.** Custom Date tags need a context selected in Setup. The fallout and jeopardy decision tables need a Setup action or Connect call; without them, a failing step falls out with no retry.
- Put Custom Date steps on the **commercial** line (on a technical item, the date is ignored). Filter lifecycle work with decomposition-rule conditions, not step conditions.

## 3. Runtime behaviour
- **Manual steps → Tasks:** subject = step name, related to the **Order**, owned by the fulfillment user. Completing the Task completes the step (*verified*).
- **Milestones can auto-complete** once their predecessors finish (*verified*: *Initiate Billing*). Help says users complete milestones, but measurements disagree, so model a human sign-off as a manual task.
- **Activation does the commercial work first.** Assets and billing schedules exist before any step runs, so billing-named steps are markers (*verified* with RC-84).
- **Fulfillment orders stayed Draft** after the plan completed (*verified*). Track progress through plans and steps.
- **Auto Task errors:** DRO retries errors returned through the flow's fault path. It doesn't retry unhandled Apex exceptions. An unmatched error code ends `FATALLY_FAILED`, and fallout rules need a decision-table refresh.
- **In-flight changes:** an amendment while the order is fulfilling may be limited by *point of no return*. A plain amendment was accepted with the flag copied, and enforcement wasn't tested. Validate per step.

## 4. Read-back
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT State, COUNT(Id) n FROM FulfillmentPlan GROUP BY State"
sf data query -o {{ORG_ALIAS}} -q "SELECT StepType, State, COUNT(Id) n FROM FulfillmentStep GROUP BY StepType, State"
sf data query -o {{ORG_ALIAS}} -q "SELECT OrchestrationSbmsStatus, COUNT(Id) n FROM Order GROUP BY OrchestrationSbmsStatus"
```
