# RC-64.1 Lifecycle · Amend Contract: All Assets

> **#Standard** · Part of the RC-00 Standard set and the default **Amend Contract** button. Owned by **A4**, Wave 1. It doesn't need RC-63. It needs contracts created from quotes (RC-60), which give the asset ↔ contract links (`AssetContractRelationship`); the source demo org contracts 00000112 and 00000113 have them. **One "Amend Contract" button per page:** if RC-64 (by asset groups) is selected, place RC-64's `Contract.Amend_Contract` instead of `Contract.amend_assets_all`. Storyline: S8 amend on the established account's contract.

## Overview
This recipe adds an **Amend Contract** button (`Contract.amend_assets_all`) to the Contract record page in a Revenue Cloud (RLM) org. In one screen, the rep sees how many assets will be amended, picks a valid start date and clicks **Create Amendment**. The button then runs the **standard `initiateAmendment` action** for every eligible asset on the contract, sets the quote start date, and opens the new amendment quote.

It is the lightweight version of **RC-64 (Amend Contract by Asset Groups)**:
- there is no group picker;
- it has **no dependency on RC-63 Asset Groups**: no custom objects, triggers or flows are needed;
- it is just one Apex class, one Lightning component and one quick action.

Use it when the customer amends whole contracts, or doesn't use quote line groups. Choose RC-64 instead when reps must amend only some groups.

## Prerequisites

### Required connections
- A Salesforce org connection (salesforce-core) with Admin rights, for a Revenue Cloud org. Placeholder: `{{ORG_ALIAS}}`.

### Other requirements
- Revenue Cloud with the standard amendment action (`initiateAmendment`) available.
- Assets linked to the contract through `AssetContractRelationship`. Revenue Cloud creates these links when the subscription contract is **created from the quote** before ordering. Orders attached to an existing (for example pricing) contract don't create the links.
- A Contract Lightning record page that uses Dynamic Actions (`{{CONTRACT_FLEXIPAGE}}`, e.g. `RLM_Contract_Record_Page`), and the app it's assigned to (`{{APP_NAME}}`).
- API version 66.0 or later. Lower `<apiVersion>` in the meta files for older orgs.
- Use the **metadata** skill for deploy and retrieve patterns.

### Files in this recipe
| File | Target path |
|---|---|
| `AmendAllAssetsController.cls` (+ meta) | `classes/` |
| `AmendAllAssetsControllerTest.cls` (+ meta) | `classes/` |
| `lwc.amendAssetsAll.js` / `.html` / `.css` / `.js-meta.xml` | `lwc/amendAssetsAll/amendAssetsAll.<ext>` (drop the `lwc.` prefix) |
| `Contract.amend_assets_all.quickAction-meta.xml` | `quickActions/` |

## How it works

| Step | Component | What happens |
|---|---|---|
| Open | LWC `amendAssetsAll` → `AmendAllAssetsController.getAmendContext(contractId)` | Loads the contract number, account, contract dates, the eligible asset count, up to 5 sample product names, and the allowed date window. If amending isn't possible, it returns a reason and the button is disabled |
| Confirm | One screen (`lightning-quick-action-panel`) | "This amendment will include N assets", sample products, and a start-date input with min/max (defaults to the earliest allowed date) |
| Create | `createAmendment(contractId, amendDate)` | Re-validates, then calls `Invocable.Action.createStandardAction('initiateAmendment')` with `amendAssetIds` (every eligible asset), `amendStartDate` (`yyyy-MM-ddT00:00:00` GMT), `quantityChange = 0`, `amendOutputType = 'Quote'` and `amendContractId` (as a String). Returns `{quoteId, assetCount}` |
| Finish | `finishAmendment(quoteId, amendDate)` | Sets `Quote.StartDate` in user mode and returns the line count |
| Navigate | LWC | Closes the action and opens the amendment quote |

**Rules:**
- **Eligible assets:** linked to the contract by `AssetContractRelationship`; top level (`ParentId = null`, so bundle components come with their parent); `HasLifecycleManagement = true`; `Status != 'Cancelled'`; lifecycle end date not in the past.
- **Date window:** from the day after the latest asset `LifecycleStartDate` or `AssetAction.ActionDate`, to the day before the earliest asset `LifecycleEndDate`.
- **Limit:** 500 assets per amendment (`MAX_ASSETS`).
- **Messages:** "This contract has no active assets to amend.", "Choose an amendment start date.", "Choose a start date between …", "Too many assets for one amendment (max 500).", "There is no valid amendment date left before the assets end on …", plus any error returned by the platform's amend action.
- **Groups:** none are created. If RC-63 is installed anyway, its quote line trigger rebuilds the groups on the new quote a few seconds later.

## Steps

### Step 1: Pre-flight checks
```bash
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName, MasterLabel, Type FROM QuickActionDefinition WHERE SobjectType = 'Contract'"
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT Name FROM ApexClass WHERE Name LIKE 'AmendAllAssets%'"
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName FROM LightningComponentBundle WHERE DeveloperName = 'amendAssetsAll'"
```
- If `amend_assets_all`, the class or the LWC already exist, stop and ask the user.
- If another Contract action is already labelled **Amend Contract** (for example RC-64's `Amend_Contract`), warn the user that two buttons with the same label will be confusing, and put only one on each page.

### Step 2: Lay out the files
```bash
P=~/amend-assets-all; R=<folder holding this recipe>
mkdir -p $P/force-app/main/default/{classes,lwc/amendAssetsAll,quickActions}
cd $P && echo '{"packageDirectories":[{"path":"force-app","default":true}],"sourceApiVersion":"66.0"}' > sfdx-project.json
M=force-app/main/default
cp $R/AmendAllAssetsController*.cls* $M/classes/
for f in $R/lwc.amendAssetsAll.*; do n=$(basename $f); cp $f $M/lwc/amendAssetsAll/${n#lwc.}; done
cp $R/Contract.amend_assets_all.quickAction-meta.xml $M/quickActions/
python3 -c "import xml.dom.minidom,glob;[xml.dom.minidom.parse(f) for f in glob.glob('force-app/**/*.xml',recursive=True)];print('xml ok')"
```

### Step 3: Validate, deploy, test
```bash
sf project deploy start --source-dir force-app --target-org {{ORG_ALIAS}} --dry-run --test-level RunSpecifiedTests --tests AmendAllAssetsControllerTest --wait 30
sf project deploy start --source-dir force-app --target-org {{ORG_ALIAS}} --test-level RunSpecifiedTests --tests AmendAllAssetsControllerTest --wait 30
sf apex run test --class-names AmendAllAssetsControllerTest --code-coverage --wait 20 --target-org {{ORG_ALIAS}}
```
Some orgs report "0 tests run" on deploy. The last command runs the tests explicitly and prints coverage; the target is 85% or more.

The tests stub the amend action and the asset query, so they need no Revenue Cloud data. Their only setup is an Account, a Draft Contract, and an Opportunity and Quote.

### Step 4: Give users access
Add class access for `AmendAllAssetsController` to the permission set reps use. Retrieve it fresh, add only this entry, and deploy:
```xml
<classAccesses><apexClass>AmendAllAssetsController</apexClass><enabled>true</enabled></classAccesses>
```

### Step 5: Add the button to the Contract page
Retrieve the page fresh, right before editing:
```bash
rm -rf /tmp/cpage && sf project retrieve start -m "FlexiPage:{{CONTRACT_FLEXIPAGE}}" --target-org {{ORG_ALIAS}} --target-metadata-dir /tmp/cpage --unzip
F=$(find /tmp/cpage -name "*.flexipage"); grep -n "<value>" $F | head -20
```
Add this entry to the highlights panel `actionNames` list, either first or after an anchor action the user names:
```xml
<valueListItems>
    <value>Contract.amend_assets_all</value>
</valueListItems>
```
Deploy at API 68.0: `cd $(dirname $(find /tmp/cpage -name package.xml)) && sf project deploy start --metadata-dir . --target-org {{ORG_ALIAS}} --api-version 68.0 --wait 20`.
If the page doesn't use Dynamic Actions, add the action under Setup → Object Manager → Contract → Page Layouts → Mobile & Lightning Actions.

## Verification
1. **Metadata:** `SELECT DeveloperName, MasterLabel, Type FROM QuickActionDefinition WHERE SobjectType = 'Contract'` (tooling API) includes `amend_assets_all` / Amend Contract / LightningWebComponent.
2. **Context (read-only):** in anonymous Apex, run `System.debug(JSON.serialize(AmendAllAssetsController.getAmendContext('<contractId>')));`. Check that `totalAssets` matches `SELECT COUNT() FROM AssetContractRelationship WHERE ContractId = '<contractId>'` (top-level, active assets only) and that `minDate` / `maxDate` are filled in.
3. **UI:** in `{{APP_NAME}}`, open an activated contract → **Amend Contract** → keep the default date → **Create Amendment**. The amendment quote should open.
4. **Data:**
   - `SELECT OriginalActionType, ContractId, StartDate FROM Quote WHERE Id = '<newQuoteId>'` returns Amend, the contract and the chosen date.
   - `SELECT COUNT() FROM QuoteLineItem WHERE QuoteId = '<newQuoteId>' AND QuoteActionId != null` covers every eligible asset (plus bundle components).
5. **Guards:**
   - a contract without asset links shows the "no active assets" message, and the button is disabled;
   - a date outside the window is blocked.

Creating an amendment changes data. Run steps 3–5 only on a contract the user names.

## Troubleshooting

### Issue: "This contract has no active assets to amend."
**Cause:** there's no `AssetContractRelationship` for the contract. Usually the order was attached to an existing (pricing) contract instead of a contract created from the quote. Otherwise all assets are cancelled or ended.
**Fix:** create subscription contracts from the quote before ordering, and keep pricing contracts separate. Check with `SELECT COUNT() FROM AssetContractRelationship WHERE ContractId = '<id>'`.

### Issue: "There is no valid amendment date left before the assets end on …"
**Cause:** an asset's latest action is on or after the earliest asset end date.
**Fix:** renew instead of amending.

### Issue: The amend fails with "Unexpected data type … expected String"
**Cause:** `initiateAmendment` needs record Ids as **String** (`amendContractId`, `amendOpportunityId`, `amendRecordId`).

**Note:** this controller passes `amendContractId` because it only offers assets linked to the contract through `AssetContractRelationship`. `amendContractId` is optional. Pass it only when every asset in `amendAssetIds` is linked to that contract (`AssetContractRelationship`, created when the contract comes from the quote, as in RC-60); otherwise the call fails with "Asset <id> doesn't belong to <contract id>". Without it, the amendment runs on the assets alone (verified Dec 18, 2026).
**Fix:** keep the `String.valueOf(...)` wrapping when you extend the call, for example to pass an opportunity Id.

### Issue: "Too many assets for one amendment (max 500)."
**Cause:** large contracts.
**Fix:** use RC-64 to amend by asset group, or raise `MAX_ASSETS` carefully. Very large amendments are slow to price.

### Issue: The FlexiPage deploy fails on an unrelated component
**Fix:** deploy the metadata dir with `--api-version 68.0`.

## Verified upstream (Release 264)
- **Amend, renew and cancel act on top-level assets only.** The "all assets" selection must pass root assets, not components.
- **Don't reprice a cancellation or renewal quote after its order is activated** (totals went to 0 upstream).
- Source: Revenue Cloud Base Foundations (Apache 2.0), asset lifecycle changes, reviewed 05fd64ac.

- **After amending all assets, read back attributes as well as prices.** Quantity changes can reset configured attributes to their CML defaults when the asset's configurator node status is missing (seen upstream).

## Notes
- **Worked example:** built from a customer demo org's Amend Contract work. The group version is RC-64; this lightweight variant was split out for customers who don't use asset groups.
- **Upgrade path:** to amend by group later, install RC-63 (Asset Groups) and RC-64. Replace `Contract.amend_assets_all` on the page with `Contract.Amend_Contract`, which also offers "All related assets".
- **Related:** RC-61 (Renewals, Amendment Upsell & Date Sync) adds an upsell opportunity and the contract end date to new amendment quotes. RC-60 (Close Won, Contract & Create Order) creates contracts from quotes so that asset links exist.
