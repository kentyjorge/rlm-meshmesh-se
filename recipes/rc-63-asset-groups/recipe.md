# RC-63 Lifecycle · Asset Groups: Keep Quote Line Groups Through Assets, Amendments and Renewals

> **RC-00:** optional Lifecycle module, owned by **A4**, Wave 1. Deploy it **before the first storyline order is activated**: the capture flow runs when orders assetize, and contracts that already exist need the Step 5 backfill. Required by **RC-64** (Amend Contract by Groups). Ramp segment groups from RC-31 are skipped by design. Contracts come from RC-60 v3 (activated, 1 / Annual renewal).

## Overview
In Revenue Cloud (RLM), quote line groups are lost after the sale. When an amendment or renewal is created from assets, the platform puts every line on the new quote into a single group, or into no group at all. Customers who sell by groups (one group per set of locations or properties, per site, per phase, and so on) lose that structure.

This recipe keeps the groups alive through the whole lifecycle:

1. **Key**: every QuoteLineGroup gets a permanent `Group_Key__c` (a UUID) when it is created.
2. **Capture**: when an order is assetized, each order item group is mirrored into a custom `Asset_Group__c` record, upserted on the key. Each asset is stamped with `Asset.Asset_Group__c`.
3. **Replay**: when lines arrive on an amendment or renewal quote, the original groups are recreated from `Asset_Group__c` (name, sort order, discount, uplift, dates, parent hierarchy). Each line is moved into the group its source asset belongs to. Net-new lines go to a "New This Amendment" or "New This Renewal" group.

It works with the standard amend and renew actions, with custom amend buttons (see the companion recipe "RLM Amend Contract: All Assets or Selected Asset Groups"), and with any refresh tooling that re-runs the amend.

An **optional add-on** (`optional-related-object-addon.md`) carries a custom object linked to the groups (for example properties or sites) through the same path.

## Prerequisites

### Required connections
- A Salesforce org connection (salesforce-core) with Admin rights, for a Revenue Cloud org. Placeholder: `{{ORG_ALIAS}}`.

### Other requirements
- Revenue Cloud with quote line groups enabled, and the standard order → asset flow active. Activating an order must create assets and publish the platform event `CreateAssetOrderEvent`. Assets must be linked to contracts (`AssetContractRelationship`), which happens when the contract is created from the quote.
- API version 65.0 or later. The capture flow is API 68.0; lower `<apiVersion>` if the org is older.
- No existing trigger on QuoteLineGroup (before insert) or QuoteLineItem (after insert) that sets `QuoteLineGroupId` on lifecycle lines. If one exists, merge the logic.
- Use the **metadata** skill for deploy patterns.

### Files in this recipe
| File | Target path in an SFDX project |
|---|---|
| `AssetGroupKeys.cls` (+ meta) | `classes/` |
| `AssetGroupCaptureService.cls`, `AssetGroupCaptureServiceTest.cls` (+ meta) | `classes/` |
| `AssetGroupReplayService.cls`, `AssetGroupReplayServiceTest.cls` (+ meta) | `classes/` |
| `AssetGroupQuoteLineGroupTrigger.trigger` (+ meta) | `triggers/` |
| `AssetGroupQuoteLineItemTrigger.trigger` (+ meta) | `triggers/` |
| `Asset_Group_Capture_On_Assetization.flow-meta.xml` | `flows/` |
| `Asset_Group__c.object-meta.xml` | `objects/Asset_Group__c/` |
| `Asset_Group__c.<Field>.field-meta.xml` (17 files) | `objects/Asset_Group__c/fields/<Field>.field-meta.xml` |
| `QuoteLineGroup.Group_Key__c.field-meta.xml` | `objects/QuoteLineGroup/fields/Group_Key__c.field-meta.xml` |
| `OrderItemGroup.Group_Key__c.field-meta.xml` | `objects/OrderItemGroup/fields/Group_Key__c.field-meta.xml` |
| `Asset.Asset_Group__c.field-meta.xml`, `Asset.Group_Key__c.field-meta.xml` | `objects/Asset/fields/` |
| `Asset_Group_Access.permissionset-meta.xml` | `permissionsets/` |
| `optional-related-object-addon.md` | Instructions and example code for the optional add-on |

## Data model

| Object / field | Type | Purpose |
|---|---|---|
| `QuoteLineGroup.Group_Key__c` | Text, external Id | Permanent group identity, minted once |
| `OrderItemGroup.Group_Key__c` | Text, external Id | Copy of the key on the order group (best effort; order groups can be locked) |
| `Asset_Group__c` | Custom object | The group after the sale: `Group_Key__c` (unique external Id), `Account__c`, `Contract__c`, `Source_Order__c`, `Source_Order_Item_Group_Id__c`, `Parent_Asset_Group__c` (self lookup), `Name`, `Description__c`, `Sort_Order__c`, `Group_Type__c`, `Discount__c`, `Discount_Amount__c`, `Unit_Price_Uplift__c`, `Start_Date__c`, `End_Date__c`, `Status__c` (Active / Superseded), `Is_Default_New_Lines_Group__c`, `Current_Asset_Count__c` |
| `Asset.Asset_Group__c` | Lookup | The asset's group |
| `Asset.Group_Key__c` | Formula (Text) | `Asset_Group__r.Group_Key__c`, for reports |

## Steps

### Step 1: Create the project and lay out the files
```bash
P=~/asset-groups; R=<folder holding this recipe>
mkdir -p $P/force-app/main/default/{classes,triggers,flows,permissionsets,objects/Asset_Group__c/fields,objects/QuoteLineGroup/fields,objects/OrderItemGroup/fields,objects/Asset/fields}
cd $P && echo '{"packageDirectories":[{"path":"force-app","default":true}],"sourceApiVersion":"65.0"}' > sfdx-project.json
M=force-app/main/default
cp $R/AssetGroup*.cls $R/AssetGroup*.cls-meta.xml $M/classes/
cp $R/AssetGroup*Trigger.trigger $R/AssetGroup*Trigger.trigger-meta.xml $M/triggers/
cp $R/Asset_Group_Capture_On_Assetization.flow-meta.xml $M/flows/
cp $R/Asset_Group_Access.permissionset-meta.xml $M/permissionsets/
cp $R/Asset_Group__c.object-meta.xml $M/objects/Asset_Group__c/
for f in $R/Asset_Group__c.*.field-meta.xml; do n=$(basename $f); cp $f $M/objects/Asset_Group__c/fields/${n#Asset_Group__c.}; done
cp $R/QuoteLineGroup.Group_Key__c.field-meta.xml $M/objects/QuoteLineGroup/fields/Group_Key__c.field-meta.xml
cp $R/OrderItemGroup.Group_Key__c.field-meta.xml $M/objects/OrderItemGroup/fields/Group_Key__c.field-meta.xml
cp $R/Asset.Asset_Group__c.field-meta.xml $M/objects/Asset/fields/Asset_Group__c.field-meta.xml
cp $R/Asset.Group_Key__c.field-meta.xml $M/objects/Asset/fields/Group_Key__c.field-meta.xml
python3 -c "import xml.dom.minidom,glob;[xml.dom.minidom.parse(f) for f in glob.glob('force-app/**/*.xml',recursive=True)];print('xml ok')"
```

### Step 2: Pre-flight checks
```bash
# Existing triggers that could fight over group placement
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT Name, TableEnumOrId FROM ApexTrigger WHERE Status = 'Active' AND TableEnumOrId IN ('QuoteLineGroup','QuoteLineItem','Asset')"
# Name collisions
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName FROM CustomObject WHERE DeveloperName = 'Asset_Group'"
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName FROM FlowDefinition WHERE DeveloperName = 'Asset_Group_Capture_On_Assetization'"
# Valid QuoteLineGroup.Type values (replay maps CPQOrderGroup -> CPQQuoteGroup)
sf sobject describe --sobject QuoteLineGroup --target-org {{ORG_ALIAS}} --json | python3 -c "import json,sys;print([p['value'] for f in json.load(sys.stdin)['result']['fields'] if f['name']=='Type' for p in f['picklistValues']])"
```
If anything already exists, stop and ask the user how to merge.

### Step 3: Deploy in dependency order
```bash
# 1. Fields and object
sf project deploy start --source-dir force-app/main/default/objects --target-org {{ORG_ALIAS}} --wait 20
# 2. Apex, triggers, flow (the tests run here)
sf project deploy start --source-dir force-app/main/default/classes --source-dir force-app/main/default/triggers --source-dir force-app/main/default/flows --target-org {{ORG_ALIAS}} --test-level RunSpecifiedTests --tests AssetGroupCaptureServiceTest --tests AssetGroupReplayServiceTest --wait 30
# 3. Permission set
sf project deploy start --source-dir force-app/main/default/permissionsets --target-org {{ORG_ALIAS}} --wait 20
sf org assign permset --name Asset_Group_Access --target-org {{ORG_ALIAS}}
```
If the deploy reports "Passing: 0", run the tests explicitly:
`sf apex run test --class-names AssetGroupCaptureServiceTest --class-names AssetGroupReplayServiceTest --code-coverage --wait 20 --target-org {{ORG_ALIAS}}`

Confirm that the flow is active:
`sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName, ActiveVersionId FROM FlowDefinition WHERE DeveloperName = 'Asset_Group_Capture_On_Assetization'"`

### Step 4: Understand the runtime (for explaining and debugging)
- **Key** (`AssetGroupQuoteLineGroupTrigger`, before insert → `AssetGroupKeys.stampQuoteLineGroups`): a blank `Group_Key__c` gets `UUID.randomUUID()`. Rebuilt groups arrive with a key, so the key is kept. The default "new lines" group uses the prefix `DEFAULT-`.
- **Capture** (`Asset_Group_Capture_On_Assetization`):
  - Trigger: platform event `CreateAssetOrderEvent`, only when `IsLastEvent = true`.
  - It calls the invocable `AssetGroupCaptureService` with `OrderIdentifier`.
  - Ramp groups (IsRamped) and their containers are skipped; Revenue Cloud rebuilds those itself.
  - Key resolution order: order group key → source quote group key → `QLG-<quoteGroupId>` → `OIG-<orderGroupId>`.
  - It upserts `Asset_Group__c` on `Group_Key__c`, then sets the parent hierarchy.
  - It maps order item → asset through `AssetActionSource.ReferenceEntityItemId`. Bundle components inherit their root's group.
  - Finally it stamps `Asset.Asset_Group__c` and recounts `Current_Asset_Count__c`.
  - Running it again is safe.
- **Replay** (`AssetGroupQuoteLineItemTrigger`, after insert → `AssetGroupReplayService.onLinesInserted`):
  - It runs as a queueable, or synchronously when already async.
  - It applies to quotes with `OriginalActionType` Amend or Renew, or to lines whose QuoteAction type is Amend, Renew, No Change or Cancel.
  - It touches only lines with no group and no `RampIdentifier`.
  - It locks the quote (`FOR UPDATE`) and creates any missing groups, parents first, up to 4 levels.
  - It moves each line into its asset's group.
  - Lines with no asset group go to "New This Amendment" or "New This Renewal", but only if the quote already uses rebuilt groups.
  - Each quote runs in its own savepoint, so one quote's failure doesn't block the others.
- **Invocables for flows or buttons**: "Capture Asset Groups for Orders" (`AssetGroupCaptureService.captureFromFlow`) and "Rebuild Asset Groups on Quote" (`AssetGroupReplayService.replayFromFlow`).

### Step 5: Backfill existing contracts
Run capture for orders that were activated before the deploy (anonymous Apex):
```apex
Set<Id> orderIds = new Map<Id, Order>([SELECT Id FROM Order WHERE Status = 'Activated' AND AccountId = '<accountId>']).keySet();
AssetGroupCaptureService.CaptureResult r = AssetGroupCaptureService.capture(orderIds);
System.debug('groups ' + r.groupsUpserted + ', assets stamped ' + r.assetsStamped);
```
For open amendment or renewal quotes that are already ungrouped, run `AssetGroupReplayService.replayEachSafely(new Set<Id>{ '<quoteId>' });`.

### Step 6 (optional): Related object linked to groups
If the customer links a custom object to quote line groups, such as properties or sites, follow `optional-related-object-addon.md`. It contains the generic steps, a rename table and a full source implementation as an example.

## Verification
1. **Key:** create a quote group and check the key is set:
   `SELECT Name, Group_Key__c FROM QuoteLineGroup WHERE QuoteId = '<quoteId>'` (no blanks).
2. **Capture:** activate the order for a grouped quote. Within about a minute, check:
   - `SELECT Name, Group_Key__c, Contract__c, Current_Asset_Count__c FROM Asset_Group__c WHERE Source_Order__c = '<orderId>'` has one row per non-ramp group;
   - `SELECT COUNT() FROM Asset WHERE Asset_Group__c = null AND AccountId = '<accountId>' AND HasLifecycleManagement = true` returns 0 for that order's assets.
3. **Replay:** create an amendment (standard action or Amend Contract) and check that the quote has the original group names and that each line sits in its asset's group:
   `SELECT QuoteLineGroup.Name, COUNT(Id) FROM QuoteLineItem WHERE QuoteId = '<amendQuoteId>' GROUP BY QuoteLineGroup.Name`
4. **New lines:** add a new product to the amendment. It lands in "New This Amendment".
5. **Renewal:** generate a renewal quote. The groups are rebuilt, and new lines go to "New This Renewal".

## Troubleshooting

### Issue: The amendment quote shows all lines in one group or ungrouped
**Cause:** the replay didn't run, or the assets have no `Asset_Group__c` (orders activated before deploy, or the capture flow inactive).
**Fix:** check the flow is active. Run the Step 5 backfill, then `replayEachSafely` on the quote.

### Issue: The replay seems to do nothing right after "Amend"
**Cause:** it runs as a queueable after the lines are inserted, which can take a few seconds.
**Fix:** refresh the page. Buttons that need groups immediately should call `AssetGroupReplayService.replay` synchronously after the amend (the Amend Contract recipe does this in `finishAmendment`).

### Issue: The order group key isn't saved
**Cause:** order item groups on activated orders can be locked.
**Fix:** none needed. That update is best effort (`Database.update(..., false)`), and the asset group gets its key from the quote group.

### Issue: Ramp-deal groups aren't rebuilt by this code
**Cause:** this is by design. Ramp segments and containers are excluded because Revenue Cloud regenerates them itself.

### Issue: The group insert fails on Type
**Cause:** quote and order groups use different restricted Type values (`CPQQuoteGroup` vs `CPQOrderGroup`).
**Fix:** the replay translates these and falls back to `CPQQuoteGroup`. Check the picklist values (Step 2) if errors appear in the debug log.

### Issue: Assets aren't linked to the contract
**Cause:** the contract wasn't created from the quote; for example, the order was attached to an existing pricing contract.
**Fix:** create the subscription contract from the quote before ordering. Keep pricing contracts separate.

### Issue: Refresh tooling clears quote groups and lines
**Note:** delete the old groups before re-running the amend. Kept groups can leave the platform referencing a stale group Id ("Invalid or missing" errors). The replay recreates them from the keys.

## Verified upstream (Release 264)
- **Read attributes as well as prices after every amendment.** Upstream saw a quantity change on an amendment line, placed with rules on, reset the line's attributes to their CML defaults. The likely cause is a missing **configurator node status** on the source asset's action-source rows. With the node status present, answers held across repeated amendments and a renewal. After each activation in a multi-step demo, read the root asset's latest action-source rows.
- **Constraints apply to amendments.** A rule can remove a line silently, a swap can add a required line dated today, and a Force edit can flip untouched lines to Amend. Read every line's quantity change, dates and `QuoteAction.Type`, not just the total.
- **Read-back:** `sf data query -o {{ORG_ALIAS}} -q "SELECT Id, Product2.Name, Quantity, StartDate, EndDate FROM QuoteLineItem WHERE QuoteId = '<AMEND_QUOTE_ID>'"`, then compare each line's attributes (`QuoteLineItemAttribute`) with the source asset's attributes.
- Source: Revenue Cloud Base Foundations (Apache 2.0), asset lifecycle changes, reviewed 05fd64ac.

## Notes
- **Worked example:** a customer demo org. Groups are sets of apartment properties; 72 asset groups, with `Asset.Asset_Group__c` on all 904 assets.
- **Companion recipe:** "RLM Amend Contract: All Assets or Selected Asset Groups" uses `Asset_Group__c` to let reps amend only some groups.
- **Related recipe:** "RLM Quote Group Workspace (Groups, Linked Records, Line Editor)" covers grouping on the quote and linking related records to groups.
- Everything runs without sharing, because it mirrors data the user already created during system processes (assetization, amend). All entry points are bulkified and idempotent.
