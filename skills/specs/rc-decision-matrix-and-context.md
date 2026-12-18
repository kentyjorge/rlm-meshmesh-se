# S11 · `rc-decision-matrix-and-context`

**Tier 2** · score 9/12 (recurrence 2, variability 3, risk 2, tooling ready 2) · size M · status: proposed

## Description (front matter)

> Use when loading rows into a Revenue Cloud decision matrix or lookup table version, or adding an attribute, tag and Quote/Order mappings to an extended context definition.

## Use when

- Partner, discount or rate lookup tables
- New pricing inputs that need context attributes

## Do not use for

- Procedure versions (S2)

## Inputs

- matrix name, version, rows (dry-run first)
- context: node, attribute (__c), tag, field mapping per lens

## Operations

1. **Matrix rows**
   - Rows only while the version is Draft; dry run; copy-from-version; BLOCKED report when an enabled version is referenced; enable
2. **Recipe mapping**
   - PricingRecipeTableMapping by record API (no Apex DML)
3. **Context attribute**
   - Read existing attributes; add attribute + tag + Quote and Order mappings additively; never drop existing mappings

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-22-partner-pricing/load-partner-rows.apex.txt` | generalise the loader (keys, outputs) |
| `recipes/rc-22-partner-pricing/context-partner-attribute.xml` | context example |

## Guardrails (known errors and fixes)

- "Required field is missing: startDate"
- "DML not allowed on PricingRecipeTableMapping"
- "Invalid tag attribute name key": missing context tag
- A Connect PATCH that omits existing mappings deletes them
- RECORD_UPDATE_FAILED on an active context

## Verification (read-only)

- Row count per key; version enabled; context attribute and mappings present

## Reference material

- `knowledge/rc-k8-context-definitions`
- `knowledge/rc-k2-pricing-references`
- `knowledge/rc-k3-pricing-aggregate-to-quote-field`

## Recipes that will call it

RC-22

## Neutrality notes

- Loader SPEC defaults must not carry account Ids

## Proposed package layout

```
skills/rc-decision-matrix-and-context/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
