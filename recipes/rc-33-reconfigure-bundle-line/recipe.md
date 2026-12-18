# RLM Reconfigure an Existing Bundle Line (Add / Update / Remove Components in One Save)

## Overview
Adds a **Configure** action to an existing bundle root line in any custom quote line editor.

The action reopens the org's Product Configurator on the persisted bundle. On Save & Exit, the saved tree is diffed against what's on the quote, and every change is committed in **one** Place Sales Transaction:
- changed quantities and attributes are PATCHed
- newly selected components are POSTed with their relationships and attributes
- deselected components are DELETEd (relationships first, then lines, deepest first)

The quote is then repriced. Cancel and no-change saves leave the quote untouched. Components render indented under their parent bundle.

Placeholders use `<<NAME>>`:
- `<<TARGET_ORG>>`
- `<<PROJECT_DIR>>`
- `<<HOST_CONTROLLER>>`: your Apex controller behind the line editor
- `<<HOST_LWC>>`: your line-editor LWC
- `<<TEST_QUOTE_ID>>`
- `<<BUNDLE_PRODUCT>>`

## Prerequisites

### Required Connections
- Salesforce org (System Administrator) with Revenue Cloud / RLM.

### Other Requirements
- Recipe `rlm-pst-commit-foundation` deployed. It provides `RLM_SalesTransactionGraphBuilder.forReconfiguredTree` and `RLM_PlaceSalesTransaction.commitConfigured`.
- Recipe `rlm-custom-plp-configure-before-add` deployed. It provides `RLM_ConfiguratorLaunchService.buildReconfigureLaunch` and the LWC `rlmConfiguratorModal`.
- A host line editor: an LWC on the Quote record page plus an Apex controller that returns the quote's lines. If you have none, use `rlm-quote-group-workspace`, which already contains everything in this recipe.
- A quote containing a `<<BUNDLE_PRODUCT>>` root line (`Type='Bundle'`, `ConfigureDuringSale='Allowed'`) with at least one optional component in its product structure.

## Files in this recipe
- `snippets.md`: exact Apex and LWC code to paste into the host, extracted from the working build:
  - `getReconfigureLaunch`, `commitReconfigured`
  - line-row building with `isComponent` / `isConfigurable` and bundle ordering
  - `quotePatch` / `placeWithPricing` helpers
  - LWC `configureLine`, `applyWorkspace` header refresh

## Steps

### Step 1: Add the Apex endpoints to the host controller
From `snippets.md`, paste **"Apex: launch + commit"** into `<<HOST_CONTROLLER>>`:
- Replace `Workspace` / `loadWorkspace(quoteId)` with the host's refreshed-payload type and loader.
- Keep the `header.isEditable` guard.
- Keep the early return when `built.lineCount == 0`. It means no change, so no PST call is made.
- Remove the `System.debug(... context = ...)` line in production. It logs the whole configurator payload.

If the host lacks `requireQuote` / `handled`, add them:
```apex
private static Quote requireQuote(Id quoteId) {
    List<Quote> q = [SELECT Id FROM Quote WHERE Id = :quoteId WITH USER_MODE LIMIT 1];
    if (q.isEmpty()) throw handled('Quote not found.');
    return q[0];
}
private static AuraHandledException handled(String message) {
    AuraHandledException ex = new AuraHandledException(message);
    ex.setMessage(message);
    return ex;
}
```

### Step 2: Expose isComponent / isConfigurable on each line row
Paste **"Apex: line rows ..."** (or merge into the existing line query). Required pieces:
- query `QuoteLineRelationship (MainQuoteLineId, AssociatedQuoteLineId)` for the quote
- `isComponent` = the line appears as `AssociatedQuoteLineId`
- `isConfigurable` = `!isComponent && Product2.Type == 'Bundle' && Product2.ConfigureDuringSale == 'Allowed'`
- `bundleOrdered(...)`, so each bundle's components follow their root

Remove `CurrencyIsoCode` if the org is single-currency.

### Step 3: Add the LWC handler
In `<<HOST_LWC>>`, add the imports and `configureLine(lineId)` from `snippets.md`. Wire it to a per-row Configure button shown when `line.isConfigurable` is true, or use the dropdown from `rlm-line-editor-row-actions`.

The modal must be opened with `size: 'full'`. Commit only when `result.status === 'finished' && result.transactionContext`. Wrap everything in an `isSaving` guard.

Indent component rows (`line.isComponent`) in the product cell, for example `padding-left: 1.5rem`.

### Step 4: Refresh the record header after commit
In the host's apply-payload method, call the following after every successful write:
```js
notifyRecordUpdateAvailable([{ recordId: this.recordId }]).catch(() => {});
this.dispatchEvent(new RefreshEvent());
```
Without it, the Quote's Grand Total in the record highlights panel stays stale.

### Step 5: Deploy and test
```bash
cd <<PROJECT_DIR>>
sf project deploy start --target-org <<TARGET_ORG>> --wait 20 \
  --metadata ApexClass:<<HOST_CONTROLLER>> LightningComponentBundle:<<HOST_LWC>>
sf apex run test --target-org <<TARGET_ORG>> --wait 20 --result-format human --class-names <<HOST_CONTROLLER>>Test
```
Add host tests:
- `getReconfigureLaunch` returns a `flowApiName` for a bundle root
- `commitReconfigured` with a context that equals the persisted tree performs no PST call
- malformed JSON throws "The configuration could not be read."

## Verification
Run in the browser on `<<TEST_QUOTE_ID>>`:
1. Only the `<<BUNDLE_PRODUCT>>` root shows Configure. Components and simple lines don't.
2. Configure → **add** an optional component → Save & Exit. A new indented component line appears, and totals reprice.
3. Configure → change a component **quantity** → Save. The quantity updates in place, with no new line.
4. Configure → **remove** the component added in check 2 → Save. The line and its relationship disappear.
5. Configure → **Cancel**, and Configure → Save with **no changes**. Both leave the line count and total unchanged.
6. The header Grand Total matches the lines after each save, and there's no Transaction Incomplete flag.
```bash
sf data query --target-org <<TARGET_ORG>> --query "SELECT COUNT() FROM QuoteLineRelationship WHERE MainQuoteLine.QuoteId='<<TEST_QUOTE_ID>>'"
```
Reset any test changes afterwards, for example quantities back to 1.

## Troubleshooting

### Issue: Save returns "no changes" although an option was clicked
**Cause:** in browser-driven testing, the add-on click didn't register, so the configurator returned an unchanged tree. The save path itself was correct.
**Fix:** Verify the option's checkbox is checked before Save & Exit, then retry.

### Issue: Grand Total in the page header doesn't update
**Fix:** Step 4 (`notifyRecordUpdateAvailable` + `RefreshEvent`).

### Issue: "The tree must describe the bundle being reconfigured" / root not found
**Cause:** the `lineId` passed isn't the bundle root (it's a component), or the context came from a different line.
**Fix:** Show Configure only when `isConfigurable` is true (root lines), and pass that row's id.

### Issue: Duplicate components after save
**Cause:** the reconfigured tree was committed with configuration FORCE.
**Fix:** Use `RLM_PlaceSalesTransaction.commitConfigured` (SKIP) only.

## Verified upstream (Release 264)
- **Every custom line-editor column field must be mapped in the sales transaction context definition.** If it isn't, edits to that field in the editor aren't saved. Extend the standard context (don't clone it); see RC-K8.
- **Adjustment Type column: editable currency or percent fields only.** A read-only or calculated field causes pricing errors. Start Date or End Date there can reset ramped line dates.
- **Use the Sales Transaction Line Editor** (`runtime_rca:salesTxnLineTable`). Group ramps and *Instant Pricing Active by Default* work only there.
- **Reprice All after any line change made outside the editor** (API, flow, trigger or a manual field update). Those changes invalidate the pricing status.
- **Read-back:** after the change, `sf data query -o {{ORG_ALIAS}} -q "SELECT Id, CalculationStatus FROM Quote WHERE Id = '<QUOTE_ID>'"` should show a completed status, and the edited field's value must persist after you reload the page.
- Reconfiguring a bundle line from the line editor goes through the configurator. If attributes change outside it, Reprice All.
- Source: Revenue Cloud Base Foundations (Apache 2.0), transaction line editor, reviewed 05fd64ac.

## Notes
- The diff never deletes the root implicitly. Deleting the whole bundle is the Delete Line action in `rlm-line-editor-row-actions`.
- New components are created in the root line's Quote Line Group.
- Relationship walk depth is limited to 5 levels, with a seen-set to avoid cycles.
