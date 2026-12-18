# S18 · `rc-quote-clause-library`

**Tier 3** · score 7/12 (recurrence 2, variability 3, risk 1, tooling ready 1) · size M · status: proposed

## Description (front matter)

> Use when creating a Revenue Cloud quote terms (clause) library from a spec: clause category, clause set and clauses with two-run activation, plus the automation that adds and swaps clauses on quotes.

## Use when

- Custom clause libraries per demo

## Do not use for

- Approval routing

## Inputs

- clause-library JSON (category, set, clauses, defaults)
- prefix

## Operations

1. **Category**
   - Deploy ClauseCatgConfiguration (no <language> element); use the 15-char Id on the set
2. **Clauses**
   - Insert as Draft; activate in a second run; no content tokens
3. **Automation**
   - Rename the QC_ bundle to the prefix; deploy flows and class

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-40-quote-clauses/QC_SyncQuoteClauses.cls` | automation |
| `recipes/rc-40-quote-clauses/recipe.md` | SPEC-block Apex: convert into a script |

## Guardrails (known errors and fixes)

- Clauses with DocumentClauseContentToken get IsEligibleForTerms=false
- "can only edit a clause set with the Draft status": two runs
- Read Product2.Family in Apex, not a formula field in SOQL
- QuoteClause needs API 68.0

## Verification (read-only)

- All clauses Active + IsEligibleForTerms; add / swap on a test quote

## Reference material

- `recipes/rc-40-quote-clauses/recipe.md`

## Recipes that will call it

RC-40

## Neutrality notes

- Clause text stays generic

## Proposed package layout

```
skills/rc-quote-clause-library/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
