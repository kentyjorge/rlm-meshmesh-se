# S8 · `rc-docgen-template-authoring`

**Tier 2** · score 9/12 (recurrence 2, variability 3, risk 2, tooling ready 2) · size M · status: proposed

## Description (front matter)

> Use when preparing or changing the Word file and data mappers behind a Revenue Cloud document template: list and repair tokens, generate mapper XML with fresh globalKeys, clone and rebrand a template.

## Use when

- Customer-supplied Word file
- New proposal variant or brand clone
- Tokens printing blank or as $$

## Do not use for

- Deploy / activate / test (S7)

## Inputs

- docx path
- mapping rows (source path → output token)
- brand: logo, colour map, theme accent

## Operations

1. **Token hygiene**
   - List tokens; rejoin tokens split across Word runs; strip literal $ before currency tokens; check repeat tags share a table row; diff against mapper outputs / tokenList
2. **Generate mappers**
   - Build Extract / Transform XML from mapping rows with fresh globalKeys; alphanumeric names
3. **Clone and rebrand**
   - Rename map; logo swap (adjust posOffset), hex colour map, theme accent1, VML strokecolor

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-51-merged-quote-lines/prep_docx.py.txt` | token rejoin + validation (keep the generic core) |
| `recipes/rc-51-merged-quote-lines/build_mappers.py.txt` | mapper generator (parameterise names) |
| `recipes/rc-50-quote-document-template/brand_clone.py.txt` | brand clone |

## Guardrails (known errors and fixes)

- Unmapped tokens render blank with no error
- Literal $ plus currency format prints $$
- tokenList uses List:Field names
- Never reuse source globalKeys; never rename a mapper node an uploaded template uses
- Null outputObjectName gives empty output; a duplicate query item empties the extract

## Verification (read-only)

- Token list = mapper outputs
- check_template passes

## Reference material

- `knowledge/rc-k5-document-templates-data-mappers`

## Recipes that will call it

RC-50 (Stage 2), RC-51

## Neutrality notes

- Examples use the neutral QB_Customer_Quote and QLM_ names

## Proposed package layout

```
skills/rc-docgen-template-authoring/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
