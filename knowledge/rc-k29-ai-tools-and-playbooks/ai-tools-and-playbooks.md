# RC-K29 Knowledge · AI Tools & Playbooks: Design and Pairing

**Used by:** A3 (RC-31 ramp engine, RC-36 AI quoting tools), A5 (RC-41 approval tools, RC-43 Slack approvals), A0 (registry `tools` check).
**Read when:** adding or changing an AI-client tool (MCP server or Agentforce action), writing or updating a playbook or skill file that drives those tools, or when a client shows the wrong tools.
**Revenue Cloud line:** RLM v66.0–68.0. Proven Dec 17–18, 2026 with the RC-36 and RC-41 tool set (26 tools on one quoting server) and two playbooks (AI client, Slack).

| Tag | Meaning |
|---|---|
| [org] | Verified in the source demo org, Dec 17–18, 2026 |
| [rule] | House rule for this library; the registry validator enforces it where noted |

## 1. The tool contract [rule]
1. **One intent, one tool.**
   - One `@InvocableMethod` per intent (show ramp, build or rebuild ramp, add to ramp, preview, explain, submit, evaluate, reprice).
   - Don't make a "do everything" tool. Agents choose tools from their descriptions.
2. **Typed, defaulted inputs.**
   - Every `@InvocableVariable` description states what to pass, the format (`YYYY-MM-DD`, JSON shape with an example) and the default (e.g. "Defaults to 3").
   - Lists are typed lists or a JSON string with an example (`[2,3]`).
3. **Read-only tools never write.**
   - Context, preview, explain and evaluate perform no DML.
   - If a what-if needs DML, run it in a savepoint and roll it back, and say so in the description. RC-41 Variant B avoids DML entirely.
4. **Destructive or structural writes need an explicit confirm input**, default false (`replaceExistingRamp` on `rca_applyQuoteRamp`).
   - Without it, the tool refuses and returns what it would change, e.g. the current segments, for the agent to confirm.
5. **Idempotent where possible.** A second submit returns `AlreadyPending` instead of creating a duplicate.
6. **Errors callers can catch.**
   - Return `success=false` plus `errorMessage`, or throw an exception the invocable framework surfaces with the real text.
   - A shared controller that also serves an Aura or LWC screen uses the **rampError pattern**: `Request.getCurrent().getQuiddity()` is AURA or VF → `AuraHandledException` (message set); otherwise a plain custom exception (`RampException`). Otherwise MCP and invocable callers only see "Script-thrown exception" [org].
7. **Messages tell the agent the next step.**
   - Use "Reprice the quote next.", "Confirm with the user before passing replaceExistingRamp".
   - Name what was kept or dropped (one-time components kept in segment 1, products removed by a rebuild).
8. **Guard platform traps in the tool, not only in the playbook.** For example: refuse a second ramp, default one-time products to segment 1, and never copy Proportional quantity scaling onto one-time or evergreen children (RC-K10 §6d).

## 2. Exposing a tool on a Salesforce-hosted MCP server
- **Entry.** In `McpServerDefinition`, add `<tools>` with:
  - `<apiDefinition><apiIdentifier>aa:apex-<Class></apiIdentifier><apiSource>API_CATALOG</apiSource><operation><Class></operation></apiDefinition>`;
  - a `<descriptionOverride>`;
  - a unique `<toolName>`.
  - Flows use `fa:flow-<FlowApiName>`.
- **Deploy order.** Classes first, then the server definition, retrieved fresh, with existing entries kept [org].
- **Clients cache the tool list.** Reconnect the connector and list the tools after every change. New inputs (e.g. `replaceExistingRamp`) don't appear on an open connection [org].
- **Naming.** Use `rca_<verb><Object>` (`rca_applyQuoteRamp`, `rca_previewQuoteApprovals`). Keep existing org tool names (`quotingAI__…`, `RLM_AI_…`) as they are; don't rename tools that playbooks already use.
- **Description override checklist:**
  1. when to use it;
  2. required and optional inputs with formats;
  3. limits and refusals;
  4. read-only or writes;
  5. preferred-over ("prefer rca_submitQuoteForApproval; RLM_Quote_Smart_Approval is fallback only");
  6. what to do next.
- **Agentforce.** The same classes work as Apex actions (`apex://<Class>`) with the same descriptions. Authoring-path rules for the agent itself are separate.

## 3. Playbook / skill file layout
One file per channel. Front matter: `name`, and a `description` that lists the trigger phrases. Then these sections, in this order:

| Section | Content |
|---|---|
| Connectors | Which connector does what. Forbid raw Quote and QuoteLineItem writes through generic record tools |
| Tool map | Intent → tool → key inputs. One row per tool, plus "fallback only" rows |
| Reads | Lookups through the generic record connector |
| Pre-flight | Auth check, list tools, confirm inputs, resolve names to Ids, dry run before every write, links, date format |
| Flows per scenario | Initial, guided, ramp (new, product behaviour, add later, rebuild), evaluate, amend, renew, update, approvals |
| Confirmation rules | Every write waits for an explicit yes. Rebuild-type writes name what will be removed |
| After any write | Link, line summary, check dates, totals, offer an approval check |
| Failure modes | Symptom → what to tell the user → which tool or fix |
| What to ask when unsure | Ambiguity rules |

**Channel variants:**
- **AI client:** tables allowed, fuller recaps.
- **Slack:** short threaded replies, mrkdwn bullets (no tables), quote links, "Reply *yes*" before every write, a sample confirmation for destructive actions, and approvers acting in Slack (RC-43).
- Keep the same rules in both. Only the form changes.

**Org-specific content is labelled.**
- Approval thresholds and steps, product names and codes, and connector names are org data. Read them from the org (RC-K12 §2c) or the demo spec.
- Never copy them from another customer's playbook.

## 4. Pairing rules [rule]
1. **Every tool on the server appears in at least one playbook tool-map row**, and every tool-map row names a tool that exists on the server.
2. **Each `rca_*` tool is owned by exactly one recipe.**
   - The recipe's registry entry lists it under `tools`: `name`, `class`, `playbookRows` (the files whose tool map has the row).
   - Tools from the org's existing server are declared in the playbook template header as "org tools", not owned by a recipe.
3. **Change together.** Any change to a tool's name, inputs or behaviour updates, in the same commit:
   - the class;
   - the description override;
   - every channel playbook row and flow that uses it;
   - the owning recipe;
   - the registry entry.
4. **Org-specific tools** (RC-41 Variant B thresholds, approver groups) are labelled org-specific in their recipe and playbook, and are derived per org.
5. **Validator.** `validate_v2.py` checks every registry `tools` entry:
   - its `playbookRows` files exist in the owning recipe folder;
   - each of those files has a tool-map row with that tool name;
   - each `rca_*` row in those files is owned by some registry entry.
   - each tool's class file exists in the owning recipe folder, or in the folder of the recipe named by `classRecipe`. For example, `rca_repriceQuote` is listed by RC-36 but its class `RepriceQuoteAction` ships with RC-30. Variant files (such as RC-41's `variant-b-…cls.txt`) are listed under `variants`.
6. **Planned tools.** A playbook may mention a tool before it exists (e.g. `rca_buildGuidedQuote`, on top of RC-30's builder). List it in the recipe's registry `plannedTools`, not under `tools`: it has no class and no owner yet. The playbook row must say it's planned and give a fallback ("use it only if it's listed on the server, otherwise …"). When the tool is built and tested, move it to `tools` with its owning recipe. A name can't be both planned and owned.

## 5. Testing
- **Unit tests per action.** Mock callouts by URL. Never pass a null assert message ("Argument 3 cannot be null").
- **Test data in Revenue Cloud orgs:**
  - static bundle components must be default components;
  - QuoteLineItems carrying `IsPrimarySegment` or `DoesAutomaticallyRenew` can't be updated in place.
- **Deploy gate.** Some trial orgs run 0 tests on a `RunSpecifiedTests` deploy. Always run the tests separately and record coverage [org].
- **One end-to-end run per playbook flow**, through the client (not only Apex), after reconnecting:
  - for example, new ramp → refused re-ramp → confirmed rebuild → add a one-time product;
  - preview → explain with a what-if → submit twice.

## 6. Worked example (RC-36 + RC-41)
| Tool | Class | Owner | Playbook rows | Write? |
|---|---|---|---|---|
| `rca_getQuoteRampContext` | GetQuoteRampContextAction | RC-36 | ai-client, slack | no |
| `rca_applyQuoteRamp` | ApplyQuoteRampAction | RC-36 | ai-client, slack | yes; rebuild needs `replaceExistingRamp` |
| `rca_addProductToRampSegments` | AddProductToRampSegmentsAction | RC-36 | ai-client, slack | yes (playbook dry run first) |
| `rca_evaluateQuoteDeal` | QuoteDealEvaluationAction | RC-36 | ai-client, slack | no |
| `rca_repriceQuote` | RepriceQuoteAction (org) | RC-36 | ai-client, slack | yes |
| `rca_previewQuoteApprovals` | PreviewQuoteApprovalsAction | RC-41 | RC-36 playbooks | no |
| `rca_explainQuoteApprovals` | ExplainQuoteApprovalsAction | RC-41 | RC-36 playbooks | no |
| `rca_submitQuoteForApproval` | SubmitQuoteForApprovalAction | RC-41 | RC-36 playbooks | yes; idempotent |

The approval flow in both playbooks, kept in this order: **reprice → preview → explain/what-if → submit**. The stored approval level only refreshes on reprice (RC-K12 §2c).

## 7. Symptoms → fix
| Symptom | Likely cause | Fix |
|---|---|---|
| New tool or input missing in the client | Stale connection | Reconnect and list tools (§2) |
| Server definition deploy fails on `aa:apex-…` | Class not deployed, or no `@InvocableMethod` | Deploy classes first |
| Client shows "Script-thrown exception" | Shared controller throws `AuraHandledException` to a non-Aura caller | rampError pattern (§1.6) |
| Agent calls a tool the playbook doesn't mention, or a row's tool doesn't exist | Pairing drift | Fix both sides in one change; run the validator (§4) |
| Approval explanation wrong for this customer | Thresholds copied from another org | Derive from the org (RC-K12 §2c) |
| Agent rebuilds or deletes without asking | No confirm input, or the playbook lacks the confirmation rule | Add the confirm input (§1.4) and the confirmation rule (§3) |
