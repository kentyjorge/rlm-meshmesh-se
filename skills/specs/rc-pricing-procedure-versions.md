# S2 · `rc-pricing-procedure-versions`

**Tier 1** · score 12/12 (recurrence 3, variability 3, risk 3, tooling ready 3) · size L · status: proposed

## Description (front matter)

> Use when adding steps to, activating, deactivating or rolling back a Revenue Cloud pricing procedure (ExpressionSet) version, or when pricing behaves as if the wrong version is active.

## Use when

- Build V(n+1) of a pricing procedure with new steps (partner, aggregate, custom field)
- Activate or roll back a version
- Diagnose "quotes price at list" or status disagreement

## Do not use for

- Decision-table data or matrix rows (S11)
- Pricing data sync (S3)

## Inputs

- procedure API name (e.g. RLM_DefaultPricingProcedure)
- source version, target version, step XML to insert + anchor step names
- rank (= version number)

## Operations

1. **Step 0: state check**
   - Read status from all three sources: retrieved XML <status>, Tooling ExpressionSetDefinitionVersion.Status, runtime ExpressionSetVersion.IsActive (+ CalculationProcedureVersion.IsEnabled)
   - List orphaned CalculationProcedureVersion rows (no matching ExpressionSetVersion); back up and delete only with the user's OK
   - Read ProcedurePlanOption / ProcedurePlanCriterion routing
   - Back up the current versions
2. **Clone and insert steps**
   - Retrieve at API 68.0; copy the active version to V(n+1); insert steps at named anchors; set rank = version number
   - Never edit an active version in place
3. **Activate by deploy**
   - Deploy V(n) Active / V(n+1) Draft; deactivate V(n) by record update and poll; deploy V(n) Inactive / V(n+1) Active
   - Fallback: redeploy the V(n) backup as Active (about 20 s)
   - Never activate by updating IsActive (it reads true but is not used at runtime)
4. **Rank check**
   - Every version rank = its version number; no shared ranks org-wide
5. **Verify**
   - All three sources agree; a test quote (S1) shows the new step outputs

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-22-partner-pricing/build_partner_v2.py.txt` | generalise: V1 to V2 cloner with anchor insert + rank |
| `recipes/rc-02-demo-org-defaults/apply_defaults.py.txt` | rule r_es_rank (rank = version, backup, clash detection) |
| `recipes/rc-00-demo-orchestrator/org_truth.py.txt` | leftover runtime version + active version probes |

## Guardrails (known errors and fixes)

- "duplicate value found: CalculationProcedureId": an orphaned runtime version from an earlier attempt
- "LatestVersionSnapshotId not found": use the Draft-first sequence
- "Property 'dataType' not valid in version 66.0": deploy at API 68.0
- "Assign a unique rank" / rank already in use: rank = version number
- "You can't update the expression set version ... because it's active"
- Generic "unexpected error" on deploy: two LookUpId parameters in one step, or a locked plan version
- UNKNOWN_EXCEPTION on version DML can still take effect: verify by query

## Verification (read-only)

- SELECT ApiName, IsActive FROM ExpressionSetVersion WHERE ExpressionSet.ApiName = :name
- Tooling: SELECT DeveloperName, Status FROM ExpressionSetDefinitionVersion
- SELECT Name, VersionNumber, IsEnabled FROM CalculationProcedureVersion

## Reference material

- `knowledge/rc-k2-pricing-references`
- `knowledge/rc-k3-pricing-aggregate-to-quote-field`
- `knowledge/rc-k12-approval-orchestration`

## Recipes that will call it

RC-22, RC-02 (D-06), RC-00 cross-recipe rules 8, 30, 31

## Neutrality notes

- The reference V1V2 XML in RC-22 carries org-specific Ids: never copy Ids across orgs

## Proposed package layout

```
skills/rc-pricing-procedure-versions/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
