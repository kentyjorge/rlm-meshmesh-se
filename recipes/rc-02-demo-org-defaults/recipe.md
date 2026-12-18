> **#Standard** · Part of the RC-00 Standard set. Owned by **A1** (Wave 1 defaults) and **A0** (Wave 4 page tidy). A growing list of small, safe clean-ups applied to every freshly spun-up QuantumBit demo org.

# RC-02 Foundation · Demo Org Defaults

## Overview
New demo orgs need the same handful of small fixes every time: a button in the wrong place, a field missing from a page, a flow that doesn't carry a value forward. RC-02 collects them as numbered **defaults (D-xx)**. Each default has:
- a **check**, which only reads the org and reports PASS / FAIL / SKIP;
- a **targeted patch**, which retrieves the item fresh, backs it up and changes only what the default lists.

The page defaults run **last** (Wave 4), so they put the buttons other recipes add in order without removing them. Defaults that need a field or component the org doesn't have are skipped, with a note.

**Source of the defaults:** the source demo org (Dec 15, 2026), configured by hand by the demo owner. The `check` command passes 14/14 rules there. Against a second test org (older template) it lists the expected differences, and a validate-only `apply` succeeds there.

## Defaults (v1.1)
| ID | Wave | What it sets | Patch |
|---|---|---|---|
| **D-01** | 1 | **New Quote** (Opportunity action `RLM_New_Quote` → flow `RLM_Create_New_Quote`) also fills the quote's **Currency** (from the opportunity), **Partner Account** (the account's Primary Reseller) and **Distributor Account** (that reseller's Primary Distributor) | Adds the 3 assignments to `Create_Quote`; deploys a new active flow version. Skipped if `Account.RLM_Primary_Reseller__c`, `Account.RLM_Primary_Distributor__c` or `Quote.RLM_Distributor_Account__c` is missing (they ship with newer QuantumBit templates) |
| **D-02** | 1 | **Quote layouts:** RLM Quote Layout uses the **standard Create Contract** button (not `Quote.RLM_CreateContract`). Assignments: RLM Quote Layout → System Administrator; Quote Layout → RLM Sales Operations, Standard User | Replaces the action; assignments are report-only (Setup › Page Layout Assignment) |
| **D-03** | 1 | **Account layouts** recorded as-is. Assignments: master record type: System Administrator → RLM Account Layout, Standard User → Account Layout; **Business Account**: Account Layout for all three profiles | Report-only (content compared with the reference; assignments listed) |
| **D-06** | 1 | **Pricing procedure ranks:** every pricing / rating procedure version has **rank = version number** (V1 rank 1, V2 rank 2…). A shared rank, e.g. a V2 left on rank 1, breaks pricing | Sets `ExpressionSetVersion.Rank` to the version number (backup first; higher versions first). Skips a version whose target rank another version of the same procedure holds, and reports it. Constraint models (no rank) are ignored |
| **D-04** | 4 | **Opportunity page** (`RLM_Opportunity_Record_Page`): buttons Edit · Renewal Quote (hidden for New Business) · New Quote · Guided Quote (open opps) · Close Won & Create Order (open opps) · Delete · Clone · New Case · Submit for Approval · Change Owner · Sharing · Sharing Hierarchy; **Contract** field in the details; tabs Details · Collaborate · Activity · Related | Reorders the buttons that exist (keeps others after them) with the captured visibility rules; adds `ContractId` after Price Book; tabs report-only |
| **D-05** | 4 | **Quote page** (`RLM_Quote_Record_Page`): buttons Browse Catalog · Build Ramp Schedule · Create Proposal · Create Order · **Create Contract** · Submit for Approval · **Initiate Sync** · Clone · Edit · Delete · Quote Adjustment; line-table columns and actions as captured (Approval, Ramp Uplift Type, Unit Cost, Margin, partner and distributor prices, Uplift %; Reprice All, Add Group, Ungroup, Add Assets, Bulk Delete); `Include_Limitation_Clause__c` and `RLM_Distributor_Account__c` in the details; tabs Quote Lines · Quote Special Terms · Statement of Work · Approvals · Details · Related | Reorders and adds Create Contract and Initiate Sync; copies the line-table settings (dropping columns whose fields don't exist); adds the two fields; tabs report-only (Statement of Work needs RC-52, Quote Special Terms needs RC-40) |

## Prerequisites
- A Salesforce org connection (System Administrator), QuantumBit Revenue Cloud demo org. Write the alias literally: `{{ORG_ALIAS}}`.
- Python 3. Files: `defaults.json` (catalogue), `apply_defaults.py.txt` (tool), `reference_*` (captured metadata from the source demo org, flattened file names), `capture-notes.md`. Keep them in one folder.

## Steps

### Step 1: Set up and check (read-only)
```bash
mkdir -p rc02 && cd rc02 && cp <recipe>/defaults.json <recipe>/apply_defaults.py.txt . && cp <recipe>/reference_* . && mv apply_defaults.py.txt apply_defaults.py
python3 -I apply_defaults.py check --org {{ORG_ALIAS}}
```
Each rule prints PASS, FAIL (what differs), SKIP (requirement missing) or report-only instructions.

### Step 2: Wave 1 defaults
```bash
python3 -I apply_defaults.py apply --org {{ORG_ALIAS}} --only D-01,D-02,D-06 --dry-run
python3 -I apply_defaults.py apply --org {{ORG_ALIAS}} --only D-01,D-02,D-06
```
- The tool backs up the retrieved files to `backup/<timestamp>/`, deploys at API 68.0 and re-runs the check.
- D-01 creates a new **active** version of `RLM_Create_New_Quote`; the previous version stays as Obsolete for rollback.
- Fix report-only items (layout assignments) in Setup › Object Manager › <object> › Page Layouts › Page Layout Assignment.

### Step 3: Run the other recipes
RC-30, RC-31, RC-50, RC-60, RC-62 and others add their buttons and tabs.

### Step 4: Wave 4 page tidy
```bash
python3 -I apply_defaults.py apply --org {{ORG_ALIAS}} --only D-04,D-05 --dry-run
python3 -I apply_defaults.py apply --org {{ORG_ALIAS}} --only D-04,D-05
```
The page is retrieved **fresh** right before the change, because other agents may have just edited it. Missing tabs are listed for Lightning App Builder.

### Step 5: Verify
`python3 -I apply_defaults.py check --org {{ORG_ALIAS}}`. Every applicable rule should PASS; SKIPs must name a missing requirement.

## Adding a default
1. Make the change by hand in a demo org, then capture the item read-only and save it as `reference_<folder>_<name>` (spaces → underscores) (`sf project retrieve start -m <Type>:<Name>` at API 68.0).
2. Add an entry to `defaults.json`: next `id` (D-06 …), `title`, `wave` (1 = foundation, 4 = final page tidy), `requires` (fields that must exist), and `rules`. The rule types available:
   - `flow_record_create_assignments`;
   - `layout_platform_action`;
   - `layout_assignment`;
   - `layout_matches_reference`;
   - `flexipage_action_order`;
   - `flexipage_component_props`;
   - `flexipage_field_present`;
   - `flexipage_tabs`.

   Add `"patch": "report-only"` when a change must stay manual.
3. For a new kind of change, add a rule function to `apply_defaults.py` with a check and a patch.
4. Prove it: `check` PASSES in the source org, and a `--dry-run` apply succeeds in another org. Note the source org and date in `capture-notes.md`, then republish.

## Troubleshooting
| Symptom | Fix |
|---|---|
| Deploy fails with "Can't find <field>" on a page | The tool skips missing fields for line-table columns and detail fields; for other components, add the field first or remove it from the reference |
| A default shows SKIP | The org lacks a required field (older template). Create it first, or accept the skip |
| Buttons from another recipe disappeared | They can't: the tidy only reorders and adds. Check the backup in `backup/<timestamp>/` and redeploy it |
| FlexiPage deploy fails on an unrelated component attribute | Deploy at API 68.0 (the tool does) |
| D-06 reports `skipped (clash)` | Two versions of one procedure need each other's rank. Fix them in Setup › Pricing Procedures (move one to a free rank first), then re-run `check --only D-06` |
| D-06 `failed` on an active version | The org refused the rank change. Set it in Setup › Pricing Procedures › the version › Rank |
| Credential prompt when running shell commands | Write the alias literally; never type double-brace placeholders in the shell |

## Verified upstream (Release 264)
- **The refresh returns before the tables are fresh.** After a decision-table refresh (or Sync Pricing Data), upstream saw tiered, bundle-adjustment and cost tables stay stale for about 3 minutes. A quote priced about 30 seconds after the refresh "finished" got empty volume and cost lookups, with no error raised. **Don't price until the tables your pricing reads are done.**
- **Wait rule.** Note the time T0 just before you start the refresh. Then poll until **every** table your pricing reads meets both conditions:
  - the later of `LastSyncDate` and `LastIncrementalSyncDate` is after T0;
  - `RefreshStatus = 'Completed'`, with the same stamp on two polls about 30 seconds apart.

  Stop and report:
  - if a table is missing or inactive;
  - if `Failed` or `CompletedWithWarnings` appears once the stamp is after T0;
  - if a table hasn't met both conditions about 10 minutes after the last refresh request. Normal is 3–4 minutes.
  ```bash
  sf data query -o {{ORG_ALIAS}} -q "SELECT DeveloperName, Status, RefreshStatus, RefreshFailureReason, LastSyncDate, LastIncrementalSyncDate FROM DecisionTable WHERE DeveloperName IN ('<table1>','<table2>')"
  ```
- A "stale" check alone isn't enough. It can pass mid-refresh, because a deleted source row or a "not comparable" table never reads as stale.
- **Rating, qualification and tax tables have no runtime refresh.** After editing their setup data, refresh them explicitly (Decision Table Manager → refresh stale only) and wait the same way.
- Source: Revenue Cloud Base Foundations (Apache 2.0), decision tables, reviewed 05fd64ac.

## Rollback
Each `apply` writes `backup/<timestamp>/` (D-06: `expression-set-ranks.json` with the old ranks; restore them by record update). Deploy that folder back at API 68.0. For D-01, reactivate the previous flow version in Setup › Flows.

## Version history
- **v1.1 (Dec 15, 2026):** D-06 pricing procedure rank = version (rule of thumb after a V2 left on rank 1 broke partner pricing).
- **v1.0 (Dec 15, 2026):** D-01 to D-05 captured from the source demo org.
