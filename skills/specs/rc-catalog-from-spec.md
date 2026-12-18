# S9 · `rc-catalog-from-spec`

**Tier 2** · score 9/12 (recurrence 2, variability 3, risk 2, tooling ready 2) · size L · status: proposed

## Description (front matter)

> Use when creating Revenue Cloud catalog content from a JSON spec: attributes and picklists, classifications, products with selling-model options and price book entries, catalog and categories, bundles and attribute-based price adjustments.

## Use when

- Custom demo catalog
- Augmenting the QuantumBit catalog

## Do not use for

- Usage-based products (S10)
- CML rule authoring

## Inputs

- catalog-spec JSON (schema of RC-20 catalog-spec.example.json)
- code prefix for idempotency

## Operations

1. **Discover org Ids**
   - PSMs, policies, attribute PAS, standard price book
2. **Upsert in order**
   - Attributes → picklists → classifications → products (Type=Bundle on insert) → PSMO → PBE → ProductAttributeDefinition → catalog / categories → bundle components → adjustment rules
3. **Finish**
   - Default PSMO, ConfigureDuringSale = Allowed for bundles; then S3; verify with S1 test quote

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-20-catalog-products-pricing/recipe.md` | six SPEC-block Apex scripts: replace with one script that reads the JSON |
| `recipes/rc-20-catalog-products-pricing/catalog-spec.example.json` | spec schema |

## Guardrails (known errors and fixes)

- REQUIRED_FIELD_MISSING [Code] on classifications and picklists
- "Field is not writeable: Product2.ProductClass"
- PSMO before PBE; one PBE per PSM and currency
- Adjustment sign: positive = discount
- Bundle components never get MinQuantity

## Verification (read-only)

- Counts per spec (PBEs, attribute definitions, rules); Browse spot checks

## Reference material

- `knowledge/rc-k1-product-data-model`
- `knowledge/rc-k14-catalog-products-branding`
- `knowledge/rc-k15-product-creation-order`
- `knowledge/rc-k4-cml-writing`

## Recipes that will call it

RC-20, RC-00 A2

## Neutrality notes

- Spec examples use DEMO- codes

## Proposed package layout

```
skills/rc-catalog-from-spec/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
