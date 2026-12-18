# RC-64 Lifecycle · Amend Contract: All Assets or Selected Asset Groups

> **RC-00:** optional Lifecycle module, owned by **A4**, Wave 1, **after RC-63** (required). Selecting RC-64 in the menu adds RC-63 automatically. Works on the activated contracts RC-60 v3 creates. Demo beat: after S6, amend only one asset group of the Sakura contract.

## Overview
This recipe adds an **Amend Contract** button to the Contract record page in a Revenue Cloud (RLM) org. The rep chooses one of two scopes:

- **All related assets**: every eligible asset on the contract.
- **Select asset groups**: only the assets in the chosen groups, for example one set of properties, sites or phases.

The rep picks an amendment start date, which is checked against the assets' history and end dates. The button then runs the **standard `initiateAmendment` action** into a new amendment quote. Afterwards it sets the quote start date, rebuilds the original quote line groups on the new quote, and opens it.

Use it when customers sell by groups and want to amend one part of a contract without loading every asset onto the quote. It depends on the asset-group data model from the companion recipe **RC-63 Lifecycle · Asset Groups**.

## Prerequisites

### Required connections
- A Salesforce org connection (salesforce-core) with Admin rights, for a Revenue Cloud org. Placeholder: `{{ORG_ALIAS}}`.

### Other requirements
- **Asset Groups recipe installed**: `Asset_Group__c`, `Asset.Asset_Group__c`, `AssetGroupReplayService` and the capture flow, with existing contracts backfilled.
- Assets linked to the contract through `AssetContractRelationship`. This happens when the subscription contract is created from the quote.
- A Contract Lightning record page that uses Dynamic Actions (`{{CONTRACT_FLEXIPAGE}}`, e.g. `RLM_Contract_Record_Page`), and the app it's assigned to (`{{APP_NAME}}`).
- API version 65.0 or later. Use the **metadata** skill for deploy and retrieve patterns.

### Files in this recipe
| File | Target path |
|---|---|
| `ContractAmendController.cls` (+ meta) | `classes/` |
| `ContractAmendControllerTest.cls` (+ meta) | `classes/` |
| `lwc.contractAmendGroups.js` / `.html` / `.css` / `.js-meta.xml` | `lwc/contractAmendGroups/contractAmendGroups.<ext>` (drop the `lwc.` prefix) |
| `Contract.Amend_Contract.quickAction-meta.xml` | `quickActions/` |

## How it works

| Step | Component | What happens |
|---|---|---|
| Open | LWC `contractAmendGroups` → `ContractAmendController.getAmendContext(contractId)` | Loads the contract, eligible assets, active asset groups with asset counts and sample product names, the count of ungrouped assets, and the allowed date window |
| Choose | LWC screens: scope → (groups) → date | Search, select all or clear groups; shows a note when some assets have no group |
| Create | `createAmendment(contractId, scope, groupIds, amendDate)` | Validates, picks the assets, then calls `Invocable.Action.createStandardAction('initiateAmendment')` with `amendAssetIds`, `amendStartDate` (`yyyy-MM-ddT00:00:00`), `quantityChange = 0`, `amendOutputType = 'Quote'`, `amendContractId`. Returns the new quote Id |
| Finish | `finishAmendment(quoteId, amendDate)` | Sets `Quote.StartDate`, runs `AssetGroupReplayService.replay` synchronously so the rep lands on a grouped quote, and returns line and group counts. If the replay fails here, the queued replay from the line trigger still runs |
| Navigate | LWC | Closes the action and opens the amendment quote |

**Rules built into the controller:**
- **Eligible assets:** linked to the contract by `AssetContractRelationship`; top level (`ParentId = null`); `HasLifecycleManagement = true`; `Status != 'Cancelled'`; not already ended. Assets stamped with a group from a *different* contract are excluded.
- **Groups offered:** active `Asset_Group__c` records on this contract (`Contract__c = contractId`, Status blank or Active) that hold at least one eligible asset, sorted by `Sort_Order__c`.
- **Date window:**
  - earliest: the day after the latest asset lifecycle start or `AssetAction.ActionDate`;
  - latest: the day before the earliest asset end;
  - if the window is empty, the button explains why.
- **Limit:** 500 assets per amendment (`MAX_ASSETS`). Reps are told to select fewer groups.
- **Error messages (all user-friendly):** "This contract has no active assets to amend.", "Select at least one asset group.", "One of the selected groups is not on this contract.", "The selected groups have no active assets to amend.", "Choose a start date between …".
- **Optional related-record labels:** each group can show linked records, such as properties. In the generic code this list stays empty (see Step 2).

## Steps

### Step 1: Create the project and lay out the files
```bash
P=~/amend-contract; R=<folder holding this recipe>
mkdir -p $P/force-app/main/default/{classes,lwc/contractAmendGroups,quickActions}
cd $P && echo '{"packageDirectories":[{"path":"force-app","default":true}],"sourceApiVersion":"65.0"}' > sfdx-project.json
M=force-app/main/default
cp $R/ContractAmendController*.cls* $M/classes/
for f in $R/lwc.contractAmendGroups.*; do n=$(basename $f); cp $f $M/lwc/contractAmendGroups/${n#lwc.}; done
cp $R/Contract.Amend_Contract.quickAction-meta.xml $M/quickActions/
python3 -c "import xml.dom.minidom,glob;[xml.dom.minidom.parse(f) for f in glob.glob('force-app/**/*.xml',recursive=True)];print('xml ok')"
```
If the org already has an `Amend_Contract` action, or a class or LWC with these names, rename consistently (class, test, `@salesforce/apex` imports, the LWC folder, and the quick action's `lightningWebComponent`) and tell the user.

### Step 2 (optional): Show linked records per group
Only do this if the Asset Groups related-object add-on is installed (for example, properties linked to asset groups). In `ContractAmendController.cls`, find the comment `OPTIONAL related-record labels` and add the query below after the empty map. Replace the object names with the customer's own (the source build used `Asset_Group_Property__c` and `Property__r.Name`):
```apex
            for ({{ASSET_JUNCTION}} link : [
                SELECT Asset_Group__c, {{RELATED_LOOKUP_REL}}.Name
                FROM {{ASSET_JUNCTION}}
                WHERE Asset_Group__c IN :assetsByGroup.keySet()
                WITH USER_MODE
                ORDER BY {{RELATED_LOOKUP_REL}}.Name
            ]) {
                if (!propsByGroup.containsKey(link.Asset_Group__c)) {
                    propsByGroup.put(link.Asset_Group__c, new List<String>());
                }
                if (link.{{RELATED_LOOKUP_REL}} != null) {
                    propsByGroup.get(link.Asset_Group__c).add(link.{{RELATED_LOOKUP_REL}}.Name);
                }
            }
```
The LWC shows these as "Linked: A, B, C…" under each group. To use a business word (e.g. "Properties: …"), edit the `propertyLabel` text in `contractAmendGroups.js`. Write placeholder substitutions with a script file, not inline in the shell; double-brace text in a shell command can trigger the secure-input prompt.

### Step 3: Validate, then deploy
```bash
sf project deploy start --source-dir force-app --target-org {{ORG_ALIAS}} --dry-run --test-level RunSpecifiedTests --tests ContractAmendControllerTest --wait 30
sf project deploy start --source-dir force-app --target-org {{ORG_ALIAS}} --test-level RunSpecifiedTests --tests ContractAmendControllerTest --wait 30
sf apex run test --class-names ContractAmendControllerTest --code-coverage --wait 20 --target-org {{ORG_ALIAS}}
```
The test class stubs the amend action and the asset source, so it doesn't need live Revenue Cloud data.

### Step 4: Give users access
Add class access for `ContractAmendController` to the permission set reps use (for example `Asset_Group_Access` from the companion recipe). Retrieve the permission set fresh, add only:
```xml
<classAccesses><apexClass>ContractAmendController</apexClass><enabled>true</enabled></classAccesses>
```
and deploy it.

### Step 5: Add the button to the Contract page
Retrieve the page **fresh, right before editing**:
```bash
rm -rf /tmp/cpage && sf project retrieve start -m "FlexiPage:{{CONTRACT_FLEXIPAGE}}" --target-org {{ORG_ALIAS}} --target-metadata-dir /tmp/cpage --unzip
F=$(find /tmp/cpage -name "*.flexipage"); grep -n "<value>Contract\.\|<value>" $F | head -20
```
Add this entry to the highlights-panel `actionNames` list (place it first, or after an anchor action the user names):
```xml
<valueListItems>
    <value>Contract.Amend_Contract</value>
</valueListItems>
```
Deploy at API 68.0: `cd $(dirname $(find /tmp/cpage -name package.xml)) && sf project deploy start --metadata-dir . --target-org {{ORG_ALIAS}} --api-version 68.0 --wait 20`.
If the page doesn't use Dynamic Actions, add the action under Setup → Object Manager → Contract → Page Layouts → Mobile & Lightning Actions.

## Verification
1. **Metadata:** `sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName, Type FROM QuickActionDefinition WHERE SobjectType = 'Contract'"` includes `Amend_Contract` (LightningWebComponent).
2. **Context (read-only):** from anonymous Apex, run `System.debug(JSON.serialize(ContractAmendController.getAmendContext('<contractId>')));` and check that `totalAssets`, `groups` (with assetCount) and `minDate`/`maxDate` look right.
3. **UI:** in `{{APP_NAME}}`, open an activated contract with grouped assets → **Amend Contract**.
   - **Select asset groups:** pick one group → date → create. The amendment quote opens. Only that group's assets appear as lines (quantity 0 = no change), inside the rebuilt group.
   - **All related assets:** every eligible asset appears, in all rebuilt groups.
4. **Data check:**
   - `SELECT QuoteLineGroup.Name, COUNT(Id) FROM QuoteLineItem WHERE QuoteId = '<newQuoteId>' GROUP BY QuoteLineGroup.Name`
   - `SELECT StartDate, OriginalActionType, ContractId FROM Quote WHERE Id = '<newQuoteId>'` returns the chosen date, Amend, and the contract.
5. **Guards:** choose a date outside the window → a clear error. Choose no groups → "Select at least one asset group."

Creating amendments changes data. Run steps 3–5 only on a contract the user names.

## Troubleshooting

### Issue: "This contract has no active assets to amend."
**Cause:** the assets aren't linked to the contract (no `AssetContractRelationship`). This happens when an order was attached to an existing (pricing) contract instead of a contract created from the quote. Otherwise the assets are cancelled or ended.
**Fix:** create subscription contracts from the quote before ordering. Check `SELECT COUNT() FROM AssetContractRelationship WHERE ContractId = '<id>'`.

### Issue: No groups are offered (only "All related assets" works)
**Cause:** the assets have no `Asset_Group__c`, or the groups belong to another contract or aren't Active.
**Fix:** run the capture backfill from the Asset Groups recipe. Check `Asset_Group__c.Contract__c` and `Status__c`.

### Issue: The quote opens ungrouped
**Cause:** the synchronous replay in `finishAmendment` failed (logged as a warning). The queued replay may still be running.
**Fix:** refresh after a few seconds. Otherwise run `AssetGroupReplayService.replayEachSafely(new Set<Id>{ '<quoteId>' })` and check the debug log.

### Issue: "There is no valid amendment date left before the assets end on …"
**Cause:** the latest asset action is after the earliest asset end date. For example, an earlier amendment was ordered with a start date near the contract end.
**Fix:** renew instead of amending, or amend a subset of groups whose assets end later.

### Issue: The action errors with an unexpected data type for an amend parameter
**Cause:** `initiateAmendment` expects **String** values for record Ids (`amendContractId`, `amendOpportunityId`, `amendRecordId`). Passing an `Id` fails with "Unexpected data type … expected String".

**Note:** this controller passes `amendContractId` because it only offers assets linked to the contract through `AssetContractRelationship`. `amendContractId` is optional. Pass it only when every asset in `amendAssetIds` is linked to that contract (`AssetContractRelationship`, created when the contract comes from the quote, as in RC-60); otherwise the call fails with "Asset <id> doesn't belong to <contract id>". Without it, the amendment runs on the assets alone (verified Dec 18, 2026).
**Fix:** wrap Ids in `String.valueOf(...)`, as this controller does. Remember this when you extend it, for example to pass an opportunity Id.

### Issue: FlexiPage deploy fails on an unrelated component
**Cause:** the page was deployed at an older API version.
**Fix:** deploy the metadata dir with `--api-version 68.0`.

## Verified upstream (Release 264)
- **Amend, renew and cancel act on top-level assets only.** Cancelling or renewing a component on its own, or swapping a component asset, was refused. A group selection must resolve to root assets.
- **Don't reprice a cancellation quote after its order is activated** (totals went to 0 upstream). Read values first.
- **Credits follow the selling model on the quote:**
  - One-time: the full price.
  - Evergreen: one period on the quote, but the invoice credits by day.
  - Term Defined: quantity × net unit price × remaining periods, counted from the asset start.

  Quote and invoice values can differ, so state them separately in the demo.
- Source: Revenue Cloud Base Foundations (Apache 2.0), asset lifecycle changes, reviewed 05fd64ac.

- **After amending a group, read back attributes as well as prices.** A quantity change can reset configured attributes to their CML defaults when the asset's configurator node status is missing (seen upstream). Compare `QuoteLineItemAttribute` on each amendment line with the source asset's attributes.

## Notes
- **Worked example:** a customer demo org. Groups there are sets of apartment properties, and the picker showed property names per group (Step 2).
- **Companion recipe:** RC-63 Lifecycle · Asset Groups (required).
- **Related:** an "out of date" banner and a Refresh Quote action are useful when several amendments are open on the same contract. Refresh re-runs `initiateAmendment` into the same quote after clearing it; the asset-group replay then rebuilds the groups.
