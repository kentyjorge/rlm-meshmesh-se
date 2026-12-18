# S16 · `sf-flow-xml-builder`

**Tier 3** · score 7/12 (recurrence 2, variability 2, risk 1, tooling ready 2) · size S · status: proposed

## Description (front matter)

> Use when generating Salesforce screen or record-triggered flow XML from Python instead of hand-editing: shared helpers for screens, decisions, lookups, loops, assignments and auto-layout.

## Use when

- Generator recipes (Close Won, Renewal Quote, Guided Quote)

## Do not use for

- Small one-off flow edits

## Inputs

- flow spec (elements, filters, screens, variables), apiVersion

## Operations

1. **Library**
   - Merge the helper sets of the three generators into one module; deterministic element names; auto-layout

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-60-close-won-create-order/gen_close_won_create_order.py.txt` | decision / lookup / cond / rule helpers |
| `recipes/rc-62-renewal-quote-from-opportunity/gen_flow.py.txt` | lookup / assign / loop / decision / screen helpers |

## Guardrails (known errors and fixes)

- Never edit the active version in place; a deploy creates a new version
- Lower apiVersion for older orgs

## Verification (read-only)

- Generated XML deploys with --dry-run

## Reference material

- none

## Recipes that will call it

RC-30, RC-60, RC-62

## Neutrality notes

- Default PREFIX values must be neutral

## Proposed package layout

```
skills/sf-flow-xml-builder/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
