# S15 · `rc-org-truth-and-runbook`

**Tier 2** · score 8/12 (recurrence 2, variability 2, risk 1, tooling ready 3) · size M · status: proposed

## Description (front matter)

> Use before building or demoing in a Revenue Cloud org: read org facts (stages, currencies, catalogs, procedure state, callout principal), inventory which RC recipes are built, and keep a run book with drift tracking.

## Use when

- Wave 0 of a build
- Demo preflight
- Weekly run book refresh

## Do not use for

- Fixing drift (hand to the owning recipe)

## Inputs

- org alias
- previous snapshot (optional)

## Operations

1. **Org facts**
   - org_truth: stages, currencies, families, catalogs, clause categories, procedure versions, actions, principal
2. **Inventory and classify**
   - Recipe markers from the registry produces lists; status Built / Partial / Missing / Baseline; diff vs previous
3. **Preflight**
   - Callout, flows, approval flow, procedure, decision tables, index, account sets

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-00-demo-orchestrator/org_truth.py.txt` | org facts |
| `recipes/rc-00-demo-orchestrator/preflight.py.txt` | presenter preflight |

## Guardrails (known errors and fixes)

- Read-only: queries, describes, retrieves and one GET callout only
- Owner-intended settings are not drift: record them as intended settings

## Verification (read-only)

- Query errors: none; changes listed against the previous snapshot

## Reference material

- `recipes/rc-00-demo-orchestrator/recipe-registry.json`
- `knowledge/rc-k7-quantumbit-demo-pack`

## Recipes that will call it

RC-00 Wave 0 and Wave 4, RC-70

## Neutrality notes

- Workspace run book guide (inventory / classify scripts) to be neutralised before publishing

## Proposed package layout

```
skills/rc-org-truth-and-runbook/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
