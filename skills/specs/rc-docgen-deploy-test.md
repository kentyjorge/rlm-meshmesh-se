# S7 · `rc-docgen-deploy-test`

**Tier 1** · score 10/12 (recurrence 3, variability 2, risk 2, tooling ready 3) · size M · status: proposed

## Description (front matter)

> Use when deploying, activating, version-swapping or testing a Revenue Cloud document template and its OmniStudio data mappers, including generating a proposal from a quote and downloading the PDF.

## Use when

- After deploying or changing a DocumentTemplate or OmniDataTransform
- Testing Create Proposal on demo quotes

## Do not use for

- Authoring or rebranding the Word file (S8)

## Inputs

- template name, extract and transform mapper names
- test quote Ids

## Operations

1. **Deploy order**
   - Formula fields → mapper stubs → mappers → template
2. **Activate**
   - Activate mappers first, then the template (deploy ignores isActive; the template lands as Draft)
   - Exactly one Active template version
3. **Version swap**
   - Set the current version Draft, redeploy (creates N+1), activate N+1
4. **Test**
   - Create Proposal (or the DGP call with templateContentVersionId) on two quotes; poll DocumentGenerationProcess
   - Download the PDF as base64 chunks through debug logs; check for raw tokens

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-50-quote-document-template/check_template.py.txt` | template checks (split placeholders, item counts, disabled items) |
| `recipes/rc-50-quote-document-template/recipe.md` | activation and version-swap Apex, base64 download snippets (turn into scripts) |

## Guardrails (known errors and fixes)

- "bad value for restricted picklist field: Inactive": use Status='Draft' + IsActive=false
- A batch deploy gives every template the same binary: re-upload each .dt
- omnistudio.DRGlobal compile error: test through Create Proposal
- PDF REST download 403 / corrupt: use base64 via debug logs
- DGP INVALID_INPUT: pass templateContentVersionId (068)
- Template still old after redeploy: swap versions

## Verification (read-only)

- SELECT Name, VersionNumber, Status, IsActive FROM DocumentTemplate
- Mapper item counts match the golden assets
- Generated PDF has no raw tokens

## Reference material

- `knowledge/rc-k5-document-templates-data-mappers`

## Recipes that will call it

RC-50, RC-51, RC-40 (clause extract step), RC-52

## Proposed package layout

```
skills/rc-docgen-deploy-test/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
