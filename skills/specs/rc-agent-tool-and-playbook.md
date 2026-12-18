# S20 · `rc-agent-tool-and-playbook`

**Tier 2** · score 10/12 (recurrence 3, variability 2, risk 3, tooling ready 2) · size M · status: proposed (added Dec 18, 2026 with RC-36 / RC-K29)

## Description (front matter)

> Use when exposing a Salesforce invocable Apex action as an AI-client tool on a Salesforce-hosted MCP server and keeping the matching playbook (AI client and Slack) and recipe in step: scaffold the action and test, add the server-definition entry, update the playbook tool map, record the pairing, and run the pairing check.

## Use when

- Adding, renaming or changing an `rca_*` tool (RC-36, RC-41, or a new candidate such as compare quotes or guided quote build)
- Writing or updating a playbook or skill file that drives quoting tools
- A client reports a missing tool or input after a change (stale connection, wrong deploy order)

## Do not use for

- Agentforce agent authoring (Agent Script or legacy GenAi*): use the Agentforce path; the tool contract below still applies to the Apex actions
- Changing approval thresholds: derive them first with S17 (`rc-approval-orchestration`)

## Inputs

- Intent (one per tool), owning recipe, target server name
- Read-only or write; for writes, the explicit confirm input (e.g. `replaceExistingRamp`)
- Channels to update: AI client playbook, Slack playbook

## Operations

1. **Design (RC-K29 §1–2)**
   - Name `rca_<verb><Object>`; one invocable per intent; typed inputs with defaults stated in the description.
   - Errors: return `success=false` + `errorMessage`, or throw a catchable exception (rampError pattern), never an Aura-only exception.
   - Messages end with the next step ("Reprice the quote next.").
2. **Scaffold**
   - Invocable class + test (assert messages never null; build test data per RC-36 Troubleshooting).
3. **Expose**
   - Add `<tools>` with `aa:apex-<Class>`, `API_CATALOG`, a description override (when to use, inputs, limits, preferred-over), unique `toolName`.
   - Deploy classes first, then the McpServerDefinition (retrieved fresh; keep existing entries).
4. **Pair**
   - Add or update the tool-map row in every channel playbook (intent → tool → key inputs), plus flows, confirmation rule and failure modes.
   - Record the tool in the owning recipe's registry `tools` list (`name`, `class`, `playbookRows`).
5. **Check**
   - Pairing check: every registry tool has a playbook row and every playbook row names a registry tool or a declared org tool (`validate_v2.py`).
   - Reconnect the client, list tools, compare the count; run one end-to-end flow per changed playbook section.

## Existing scripts and files to lift

- `recipes/rc-36-ai-quoting-tools/mcp-quoting-tools.xml`, `playbook-ai-client.example.md`, `playbook-slack.example.md`
- `recipes/rc-41-quote-approval-agent-tools/mcp-approval-tools.xml`, `agent-instructions.md`
- `recipes/rc-31-ramp-lines-builder/QuoteRampController.cls` (`rampError()` pattern)

## Guardrails (known errors and fixes)

- New tools or inputs missing in the client → reconnect the connector (open connections keep the old list).
- Server-definition deploy fails on `aa:apex-…` → class not deployed yet or no `@InvocableMethod`.
- Org-specific logic (thresholds, groups) copied from another customer → derive from the org (S17, RC-K12 §2c).
- Write tool called without confirmation → the playbook must dry-run and wait for an explicit yes; rebuild-type writes need a confirm input.
- Trial orgs may run 0 tests on deploy → run tests separately (S5).

## Verification (read-only)

- `sf org list metadata -m ApexClass` shows the classes; the retrieved server definition lists each `toolName` once.
- Pairing check passes; tool count in the client matches the server definition.

## Reference material

- `knowledge/rc-k29-ai-tools-and-playbooks` (design and pairing rules)
- `knowledge/rc-k12-approval-orchestration` (thresholds, reprice-first)
- `knowledge/rc-k10-sales-transaction-api` (ramp action rules behind the ramp tools)

## Recipes that will call it

- RC-36, RC-41, RC-43 (Slack playbook), future quoting tools

## Neutrality notes

- Playbook templates keep catalog and threshold values as labelled examples; customer values go in the demo spec.

## Proposed package layout

```
rc-agent-tool-and-playbook/
  SKILL.md
  templates/InvocableAction.cls.tmpl, InvocableActionTest.cls.tmpl, mcp-tool-entry.xml.tmpl, playbook-row.md.tmpl
  scripts/pairing_check.py
```
