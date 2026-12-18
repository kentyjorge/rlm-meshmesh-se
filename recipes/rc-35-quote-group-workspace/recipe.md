# RLM Quote Group Workspace (Groups, Linked Records, Line Editor)

## Overview
Deploys a complete custom quote workspace onto the Quote record page: a left pane of **Quote Line Groups** and a right pane line editor for the selected group.

Each group can be linked to any number of **Linked Records**, which are account-owned child records such as properties, sites, stores, locations, or facilities. That models the common "one quote, several delivery locations, different products per location" shape that stock Quote Line Groups alone don't cover.

The line editor supports inline editing of quantity, dates, and discount, a per-row Configure / Delete Line menu, Add Products into the selected group, and Recalculate. Every write goes through Place Sales Transaction, so the quote always reprices and never shows "Transaction Incomplete".

This is the capstone of the suite and bundles recipes 2, 3, and 4 into one deployable component.

Placeholders:

| Placeholder | Meaning |
|---|---|
| `<<TARGET_ORG>>` | Org alias |
| `<<PROJECT_DIR>>` | SFDX project root |
| `<<RECIPE_DIR>>` | This recipe's folder |
| `<<MY_DOMAIN_URL>>` | Org My Domain URL, e.g. `https://acme.my.salesforce.com` |
| `<<LINKED_OBJECT_LABEL>>` | Business name for the linked object, e.g. Property, Site, Store |
| `<<TEST_QUOTE_ID>>` | Draft quote with an Account |
| `<<ACCOUNT_ID>>` | Account on that quote |

**Rename decision, make it before Step 1.** This recipe ships generic names: object `Linked_Record__c`, junction `Group_Link__c`, Apex `QuoteGroupWorkspaceController`, LWC `quoteGroupWorkspace`. If the user wants domain names (`Property__c`, `Site__c`), do a consistent rename across every file before deploying, including the field, relationship names, and UI labels. Ask the user first; don't assume.

## Prerequisites

### Required Connections
- Salesforce org (System Administrator) with Revenue Cloud / RLM.

### Other Requirements
- **Recipe `rlm-pst-commit-foundation` deployed.**
- **Recipe `rlm-custom-plp-configure-before-add` deployed**, including its org-side dependencies (`RLM_ProductDiscoveryService`, `RLM_ProductDiscoveryRequest`, `RLM_DiscoveryPbeService`, `rlmQuantityStepper`). Add Products and Configure need its flow and `rlmConfiguratorModal`.
- Quote Line Groups enabled on Quote.
- A Quote with an Account (via the Opportunity or `QuoteAccountId`) and an active price book, plus one bundle and one simple product in the catalog.
- Recipes 3 and 4 are already applied inside this controller and component. Don't apply them again.

## Files in this recipe
```
classes/QuoteGroupWorkspaceController.cls (+meta)       1196 lines. getWorkspace, createGroups, saveGroupLinkedRecords,
                                                        assignNewLines, deleteGroup, updateLines, recalc,
                                                        getDefaultCatalogId, getReconfigureLaunch, commitReconfigured, deleteLine
classes/QuoteGroupWorkspaceControllerTest.cls (+meta)   34 tests
classes/RLM_WorkspaceTestData.cls (+meta)               Test data (createAccount, createQuote, createLinkedRecords)
lwc/quoteGroupWorkspace/*                               Workspace component (HTML, JS, CSS, meta)
objects/Linked_Record__c/**                             Linked object + Account__c lookup
objects/Group_Link__c/**                                Junction: Quote_Id__c, Quote_Line_Group_Id__c,
                                                        Linked_Record__c, Link_Key__c (unique)
pages/RLM_SessionId.page (+meta)                        Session id for the default-catalog metadata read
permissionsets/Quote_Group_Workspace_User.permissionset-meta.xml
remoteSiteSettings/RLM_OrgDomain.remoteSite-meta.xml    Set url to <<MY_DOMAIN_URL>> before deploying
```

**Why the junction stores ids as Text:** `QuoteLineGroup` doesn't accept a custom lookup, so `Quote_Line_Group_Id__c` and `Quote_Id__c` are 18-character Text fields. `Link_Key__c` is unique (`groupId-recordId`) and prevents duplicate links at the database level. The controller cleans up orphaned links whose group no longer exists.

> **File layout.** Reference files are stored flat (no folders). Recreate the structure shown under "Files in this recipe": `.cls`/`.cls-meta.xml` → `classes/`, `quoteGroupWorkspace.*` → `lwc/quoteGroupWorkspace/`, `Linked_Record__c.object-meta.xml` → `objects/Linked_Record__c/` with `Account__c.field-meta.xml` in its `fields/` subfolder, `Group_Link__c.object-meta.xml` → `objects/Group_Link__c/` with its four `*.field-meta.xml` in `fields/`, `RLM_SessionId.page*` → `pages/`, the permission set → `permissionsets/`, the remote site → `remoteSiteSettings/`. All under `force-app/main/default/`.

## Steps

### Step 1: Decide on names and check collisions
```bash
cd <<PROJECT_DIR>>
sf data query --target-org <<TARGET_ORG>> --use-tooling-api --json \
  --query "SELECT QualifiedApiName FROM EntityDefinition WHERE QualifiedApiName IN ('Linked_Record__c','Group_Link__c')"
sf data query --target-org <<TARGET_ORG>> --use-tooling-api --json \
  --query "SELECT Name FROM ApexClass WHERE Name IN ('QuoteGroupWorkspaceController','RLM_WorkspaceTestData')"
```
If an object already serves the linked-record role (an existing `Property__c` or `Site__c`), do **not** create `Linked_Record__c`. Point the junction's lookup and the controller's queries at the existing object instead. It only needs a Name and an Account lookup.

### Step 2: Copy files and set the My Domain URL
Copy `force-app/main/default/**` from `<<RECIPE_DIR>>` into `<<PROJECT_DIR>>`, then:
```bash
sed -i 's|https://REPLACE-WITH-MY-DOMAIN.my.salesforce.com|<<MY_DOMAIN_URL>>|' \
  force-app/main/default/remoteSiteSettings/RLM_OrgDomain.remoteSite-meta.xml
sf org display --target-org <<TARGET_ORG>> --json   # confirm the instanceUrl matches
```
Set labels to the business term: edit `label` / `pluralLabel` in `objects/Linked_Record__c/Linked_Record__c.object-meta.xml` to `<<LINKED_OBJECT_LABEL>>`, and update the UI strings "Linked records" / "Edit linked records" in `lwc/quoteGroupWorkspace/quoteGroupWorkspace.html`.

### Step 3: Deploy objects, page, and remote site first
```bash
sf project deploy start --target-org <<TARGET_ORG>> --wait 20 \
  --source-dir force-app/main/default/objects \
  --source-dir force-app/main/default/pages \
  --source-dir force-app/main/default/remoteSiteSettings
```

### Step 4: Deploy Apex and the component
```bash
sf project deploy start --target-org <<TARGET_ORG>> --wait 30 \
  --metadata ApexClass:QuoteGroupWorkspaceController ApexClass:QuoteGroupWorkspaceControllerTest \
             ApexClass:RLM_WorkspaceTestData LightningComponentBundle:quoteGroupWorkspace
```

### Step 5: Run the tests
```bash
sf apex run test --target-org <<TARGET_ORG>> --wait 20 --result-format human \
  --class-names QuoteGroupWorkspaceControllerTest
```
Expect 34 passing. Tests that exercise Place Sales Transaction depend on org configuration. If PST isn't available in the test context, assert the graph shape through the `@TestVisible` `deleteLineRecords` instead of asserting deleted rows.

### Step 6: Assign the permission set
```bash
sf project deploy start --target-org <<TARGET_ORG>> --wait 20 \
  --source-dir force-app/main/default/permissionsets
sf org assign permset --target-org <<TARGET_ORG>> --name Quote_Group_Workspace_User
```

### Step 7: Put the component on the Quote record page
Edit the Quote Lightning record page in the Lightning App Builder, drag **Quote Group Workspace** onto it (ideally a full-width tab), save, and activate. The component is exposed for `lightning__RecordPage` on Quote only and reads `recordId` automatically.

### Step 8: Create sample linked records
```bash
sf data create record --target-org <<TARGET_ORG>> --sobject Linked_Record__c \
  --values "Name='North Site' Account__c=<<ACCOUNT_ID>>"
```
Only records whose `Account__c` matches the quote's account can be linked. That's enforced server-side.

## How the pieces fit
- `getWorkspace(quoteId)` returns the account, its linked records, the groups with their links and line counts, and all lines ordered with components indented under their bundle root.
- `createGroups(quoteId, names, linkedRecordIds)` creates one `QuoteLineGroup` per name and links the same records to each. `saveGroupLinkedRecords(groupId, linkedRecordIds)` replaces a group's links.
- **Add Products**: `getDefaultCatalogId()` reads `ProductDiscoverySettings.prodDiscDefaultCatalogOrgValue` through the Metadata SOAP API (the setting can hold an Id or a name, and null is returned gracefully), then the component hosts `RLM_DiscoverProductsCustom` in a modal. On FINISH, `assignNewLines(quoteId, groupId, existingLineIds)` moves every newly created line into the selected group.
- **Inline edits**: `updateLines(quoteId, linesJson)` sends a header PATCH plus one PATCH per edited line through PST, so the quote reprices.
- **Recalculate**: `recalc(quoteId)` is a header-only reprice.
- **Configure / Delete Line**: see recipes 3 and 4.
- After each successful write, the component calls `notifyRecordUpdateAvailable` and dispatches `RefreshEvent`, which keeps the Grand Total in the record header live.

## Verification
1. Tests pass (Step 5).
2. Open `<<TEST_QUOTE_ID>>`. The workspace renders with the account name and an empty group list.
3. Create two groups, linking different records to each. Confirm the junction rows:
```bash
sf data query --target-org <<TARGET_ORG>> --query "SELECT Quote_Line_Group_Id__c, Linked_Record__r.Name, Link_Key__c FROM Group_Link__c WHERE Quote_Id__c='<<TEST_QUOTE_ID>>'"
```
4. Select a group, click Add Products, add a simple product and a configured bundle. Both land in that group, with the bundle's components indented beneath it.
5. Inline-edit a quantity and a discount, then Save. Totals reprice and the header Grand Total updates immediately.
6. Use the row menu: Configure on the bundle, Delete Line on a throwaway line. Both behave as in recipes 3 and 4.
7. Click Recalculate. No errors, and no Transaction Incomplete flag.
8. Delete a group. Its lines and links go with it.
9. Try linking a record owned by a different account. It is rejected with "Choose linked records that belong to the quote account."
10. Clean up all test data afterwards.

## Troubleshooting

### Issue: Default catalog not found, so the catalog picker always shows
**Cause:** no default catalog in Product Discovery Settings, the remote site setting is missing or has the wrong URL, or the session id couldn't be read.
**Fix:** Set the default catalog, point `RLM_OrgDomain` at `<<MY_DOMAIN_URL>>`, and make sure `RLM_SessionId` is accessible via the permission set. The method returns null on failure by design, so the picker is the fallback, not an error.

### Issue: `Page.RLM_SessionId` does not exist at compile time
**Cause:** the Visualforce page wasn't deployed before the Apex.
**Fix:** Deploy `pages/` first (Step 3).

### Issue: Duplicate link errors when saving group records
**Cause:** `Link_Key__c` is unique, which is intentional.
**Fix:** The controller rejects repeats with "Each linked record can be linked to a group only once." Deduplicate the selection in the UI.

### Issue: Lines added through Add Products land in no group
**Cause:** `assignNewLines` didn't run, usually because the flow's FINISHED status wasn't handled.
**Fix:** Keep the `handleCatalogStatus` → `finishCatalog` wiring and pass the line ids captured *before* opening the catalog.

### Issue: "Transaction Incomplete" on the quote
**Cause:** something wrote lines with direct DML.
**Fix:** Route writes through `placeWithPricing` / PST, or call `RLM_PlaceSalesTransaction.revalidate(quoteId)` after unavoidable DML.

### Issue: Grand Total stale in the record header
**Fix:** `notifyRecordUpdateAvailable([{recordId}])` plus `RefreshEvent` after each write. Already in `applyWorkspace`.

### Issue: Multi-currency deploy error on `CurrencyIsoCode`
**Cause:** the line query selects it and the org is single-currency.
**Fix:** Remove `CurrencyIsoCode` from the query and the `LineRow`, and drop `currency-code` from the component.

## Notes
- Everything is WITH USER_MODE and `as user`, so sharing and FLS are respected. The permission set is the access gate.
- Group names are deduplicated and blanks are skipped on create.
- Orphaned links, where the group is gone or the record changed account, are filtered out on load and cleaned up on save.
- Component rows never show the row menu. Remove a single component through Configure on its parent.
- Recipe order: `rlm-pst-commit-foundation` → `rlm-custom-plp-configure-before-add` → `rlm-reconfigure-bundle-line` → `rlm-line-editor-row-actions` → this one.
