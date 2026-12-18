# S13 · `sf-report-dashboard-generator`

**Tier 2** · score 8/12 (recurrence 2, variability 3, risk 1, tooling ready 2) · size M · status: proposed

## Description (front matter)

> Use when generating Salesforce reports, report folders and dashboards as metadata from a settings block, including custom report type column naming and dashboard running user.

## Use when

- Analytics recipes; demo dashboards

## Do not use for

- LWC dashboards

## Inputs

- prefix, folders, report definitions (columns, filters, groupings), dashboard title, running user

## Operations

1. **Generate**
   - Reports, folders (<Folder>.dashboardFolder-meta.xml), dashboard components
2. **Deploy**
   - Through S5; running user substituted in a temp copy
3. **Refresh**
   - Refresh dashboards after data loads

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-81-arr-sku-insights/gen_sku_dashboards.py.txt` | parameterised SETTINGS generator |

## Guardrails (known errors and fixes)

- "Unable to find id of parent folder": folder file naming
- Custom report type columns use Asset$Name / Asset.AssetActions$CategoryEnum with timeFrameFilter INTERVAL_CUSTOM
- Non-reportable standard fields (AssetActionNumber, ProductCode, ...)
- Dashboards need runningUser, sortBy, chartAxisRange
- Report names are a contract for drill-through: do not rename

## Verification (read-only)

- Reports run; dashboard refresh shows data

## Reference material

- `recipes/rc-80-revenue-dashboards/recipe.md`

## Recipes that will call it

RC-80, RC-81, RC-82

## Proposed package layout

```
skills/sf-report-dashboard-generator/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
