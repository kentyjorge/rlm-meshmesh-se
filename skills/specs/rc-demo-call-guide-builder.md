# S19 · `rc-demo-call-guide-builder`

**Tier 3** · score 8/12 (recurrence 1, variability 3, risk 1, tooling ready 3) · size S · status: proposed

## Description (front matter)

> Use when producing a presenter-ready admin demo call guide (docx/pdf) from a spec, after read-only research of the org's actions, flows and components.

## Use when

- Preparing an admin demo call

## Do not use for

- Building org features

## Inputs

- guide spec JSON
- org alias for read-only research

## Operations

1. **Research**
   - Read-only discovery: quick actions, dynamic actions, flows, LWC → Apex → API traces
2. **Build**
   - Spec → docx → pdf; review

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-70-admin-demo-call-guide/build_demo_guide.py.txt` | spec → docx generator |

## Guardrails (known errors and fixes)

- Write large query output to a file before parsing
- Managed flows cannot be retrieved
- Grep for callout: before claiming an API path

## Verification (read-only)

- Every click path names a real record

## Reference material

- `recipes/rc-70-admin-demo-call-guide/recipe.md`

## Recipes that will call it

RC-70

## Neutrality notes

- Example spec must use fictional names

## Proposed package layout

```
skills/rc-demo-call-guide-builder/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
