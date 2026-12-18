# S4 · `sf-safe-metadata-patch`

**Tier 1** · score 12/12 (recurrence 3, variability 3, risk 3, tooling ready 3) · size M · status: proposed

## Description (front matter)

> Use when adding an action, component, tab or field to an existing Lightning record page, app, layout or permission set in an org that other builds also change: retrieve fresh, back up, patch only the listed items, deploy at API 68.0, verify.

## Use when

- Add a quick action to a FlexiPage highlights panel (with a visibility rule)
- Place an LWC in a page region or tab facet; add a tab to an app
- Swap a layout platform action
- Merge classAccess / FLS into a permission set

## Do not use for

- Creating new pages from scratch
- Profiles (never deploy a partial profile)

## Inputs

- metadata type + name (FlexiPage, CustomApplication, Layout, PermissionSet)
- patch: action / component / tab / field + anchor + visibility rule
- org alias (literal)

## Operations

1. **Retrieve fresh**
   - Retrieve right before editing into a scratch project; back up to backup/<timestamp>/
2. **Patch**
   - Insert only the new entry; keep every existing action, tab and component
   - Highlights panel: add to actionNames valueListItems with the visibility rule
   - Tab facet: find the facet by its tab id and insert itemInstances
   - Permission set: add classAccess / fieldPermissions entries only (a deploy replaces fieldPermissions)
3. **Deploy and verify**
   - Deploy at --api-version 68.0; re-retrieve and diff; check app assignment of the page

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-02-demo-org-defaults/apply_defaults.py.txt` | generic rule engine: r_action_order, r_field_present, r_component_props, r_layout_action, r_tabs, backup, --dry-run |
| `recipes/rc-60-close-won-create-order/flexipage-action-snippet.xml` | highlights-panel entry with visibility rule |
| `recipes/rc-62-renewal-quote-from-opportunity/flexipage-action-snippet.xml` | entry with Type != New Business rule |
| `recipes/rc-83-account-asset-portfolio/flexipage-snippet.xml` | component inside a tab facet |

## Guardrails (known errors and fixes)

- FlexiPage deploy fails on unrelated component attributes ("Can't find QuoteLineItem.ApplUnitPriceUpliftPct"): deploy at API 68.0
- Button missing after deploy: page assigned to another app, or a console app kept the current app (switch apps with the App Launcher)
- Deploys do not grant FLS; "No such column" means FLS is missing
- Overwriting a page changed since your retrieve loses another build's actions

## Verification (read-only)

- Retrieve again and confirm the entry plus all previous entries
- Open the page in the right app

## Reference material

- `recipes/rc-02-demo-org-defaults/recipe.md`

## Recipes that will call it

RC-02, RC-30, RC-31, RC-40, RC-52, RC-60, RC-61, RC-62, RC-64, RC-64.1, RC-80, RC-81, RC-82, RC-83

## Neutrality notes

- RC-02 defaults.json _about mentions source org aliases: keep them out of skill files

## Resolved conflict

C5 resolved in main 7e39f05: RC-61 now adds its quick actions through the FlexiPage, like RC-60 and RC-62.

## Proposed package layout

```
skills/sf-safe-metadata-patch/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
