# RLM Quote Line Editor Row Actions (Configure + Delete Line)

## Overview
Adds a row action menu to a custom quote line editor, matching the pattern used by the pre-release Quote Workspace line editor.

A narrow first column holds a chevron button menu on every **top-level** line:
- **Configure**: bundle roots only. Reopens the Product Configurator (see `rlm-reconfigure-bundle-line`).
- **Delete Line**: any top-level line. Asks for confirmation, then deletes the line, all of its components, and their relationships in one Place Sales Transaction, and reprices the quote.

Component rows get **no** menu. They are removed with their parent or through Configure. Replacing an inline Configure link with this menu keeps the grid clean and gives every line a consistent home for actions.

Placeholders: `<<TARGET_ORG>>`, `<<PROJECT_DIR>>`, `<<HOST_CONTROLLER>>`, `<<HOST_LWC>>`, `<<TEST_QUOTE_ID>>`, `<<BUNDLE_PRODUCT>>`, `<<SIMPLE_PRODUCT>>`.

## Prerequisites

### Required Connections
- Salesforce org (System Administrator) with Revenue Cloud / RLM.

### Other Requirements
- Recipe `rlm-pst-commit-foundation` deployed.
- Recipe `rlm-reconfigure-bundle-line` applied to the same host, if you want the Configure item. Delete Line works on its own.
- A host line editor (LWC + Apex controller) rendering lines in an HTML `<table>`, where each row has `line.id`, `line.isComponent`, and `line.isConfigurable`. `rlm-quote-group-workspace` ships one with all of this already in place.

## Files in this recipe
- `snippets.md`: `deleteLine` + `deleteLineRecords` Apex, the header and row HTML, the LWC imports and handlers, row decoration, and CSS. All extracted from the working build.

## Steps

### Step 1: Add deleteLine to the host controller
Paste **"Apex: deleteLine + deleteLineRecords"** from `snippets.md` into `<<HOST_CONTROLLER>>`. It requires `quotePatch` and `placeWithPricing` (in the `rlm-reconfigure-bundle-line` snippets).

Guards, all required:
1. `requireQuote(quoteId)` and a null check on `lineId`
2. `header.isEditable` via `RLM_SalesTransactionHeader.load`
3. the line is on this quote (`SELECT COUNT() FROM QuoteLineItem WHERE Id = :lineId AND QuoteId = :quoteId`)
4. the line is **not** a component (`SELECT COUNT() FROM QuoteLineRelationship WHERE AssociatedQuoteLineId = :lineId` must be 0) → "Delete is only available for parent and standalone lines."

`deleteLineRecords` builds exactly one graph: the header PATCH, then DELETEs of every relationship touching the subtree, then DELETEs of the lines ordered deepest-first with the root last. The descendant walk is capped at depth 5 with a seen-set.

### Step 2: Add the actions column to the host HTML
From `snippets.md`:
- add the `<th scope="col" class="row-actions">` header cell as the **first** column
- add the `<td class="row-actions">` cell as the **first** cell of each line row
- increase every full-width `colspan` (group header rows, empty-state rows) by 1
- remove any inline Configure button from the product cell, keeping the indent markup for components

The menu uses `lightning-button-menu` with `icon-name="utility:down"`, `icon-size="x-small"`, `menu-alignment="left"`, `data-line={line.id}`, `onselect={handleRowAction}`, and `disabled={isSaving}`. Configure is wrapped in `lwc:if={line.isConfigurable}`; Delete Line is always present. The whole cell body is wrapped in `lwc:if={line.showActions}`.

### Step 3: Add the LWC JS
Add the imports, `handleRowAction`, `deleteLineWithConfirm`, and the `decorateLine` change (`showActions: !line.isComponent`) from `snippets.md`.

Behaviour that matters:
- bail out when `isSaving`
- when `hasPendingEdits`, set the error "Save or cancel your line edits first." and do nothing
- `LightningConfirm.open({label:'Delete Line', message:'Delete <name> and any options configured under it?', variant:'header', theme:'warning'})`
- on success, apply the refreshed payload, show a success toast, and clear that row from the dirty-rows map

### Step 4: Add the CSS
```css
.line-table th.row-actions,
.line-table td.row-actions { width: 2.5rem; padding-left: 2px; padding-right: 2px; }
```
Drop any now-unused `.configure-action` rule. Use the host table's class if it isn't `.line-table`.

### Step 5: Deploy and test
```bash
cd <<PROJECT_DIR>>
sf project deploy start --target-org <<TARGET_ORG>> --wait 20 \
  --metadata ApexClass:<<HOST_CONTROLLER>> ApexClass:<<HOST_CONTROLLER>>Test \
             LightningComponentBundle:<<HOST_LWC>>
sf apex run test --target-org <<TARGET_ORG>> --wait 20 --result-format human --class-names <<HOST_CONTROLLER>>Test
```
Add these tests (the original build had 34 passing workspace tests after this change):
- `deleteLine_Throws_WhenLineIsComponent`
- `deleteLine_Throws_WhenLineIsNotOnQuote`
- `deleteLineRecords_BuildsHeaderRelationshipsThenLinesDeepestFirst`: it's `@TestVisible`, so assert graph shape without calling PST
- a standalone-line delete, where PST is available in the test context

## Verification
In the browser on `<<TEST_QUOTE_ID>>`:
1. Every top-level row shows a chevron in the first column; component rows show none.
2. On `<<BUNDLE_PRODUCT>>` the menu shows **Configure** and **Delete Line**; on `<<SIMPLE_PRODUCT>>` only **Delete Line**.
3. Configure still opens the configurator and saving still applies, which is the regression check for recipe 3.
4. Delete Line on a throwaway line: Cancel changes nothing; Confirm removes the line and totals reprice.
5. Delete Line on a bundle removes the root and every component in one step:
```bash
sf data query --target-org <<TARGET_ORG>> --query "SELECT COUNT() FROM QuoteLineItem WHERE QuoteId='<<TEST_QUOTE_ID>>'"
sf data query --target-org <<TARGET_ORG>> --query "SELECT COUNT() FROM QuoteLineRelationship WHERE MainQuoteLine.QuoteId='<<TEST_QUOTE_ID>>'"
```
6. No Transaction Incomplete flag after a delete. Test on throwaway lines, not demo data, and clean up afterwards.

## Troubleshooting

### Issue: The dropdown is clipped by the table's scroll container
**Cause:** the menu renders inside an `overflow` wrapper.
**Fix:** Set `menu-alignment="auto"`, or allow `overflow: visible` on the wrapper.

### Issue: Columns misaligned after adding the actions column
**Cause:** a full-width `colspan` wasn't bumped.
**Fix:** Increase every group header and empty-state `colspan` by 1.

### Issue: "Delete is only available for parent and standalone lines."
**Cause:** working as designed. The line is a bundle component.
**Fix:** Remove it through Configure on its parent, or delete the parent.

### Issue: Quote shows Transaction Incomplete after a delete
**Cause:** the lines were deleted with direct DML.
**Fix:** Delete through PST with a header PATCH in the same graph, as `deleteLineRecords` does.

### Issue: Row action fires while inline edits are pending
**Fix:** The `hasPendingEdits` guard in `handleRowAction` blocks it with a clear message. Keep it.

## Verified upstream (Release 264)
- **Every custom line-editor column field must be mapped in the sales transaction context definition.** If it isn't, edits to that field in the editor aren't saved. Extend the standard context (don't clone it); see RC-K8.
- **Adjustment Type column: editable currency or percent fields only.** A read-only or calculated field causes pricing errors. Start Date or End Date there can reset ramped line dates.
- **Use the Sales Transaction Line Editor** (`runtime_rca:salesTxnLineTable`). Group ramps and *Instant Pricing Active by Default* work only there.
- **Reprice All after any line change made outside the editor** (API, flow, trigger or a manual field update). Those changes invalidate the pricing status.
- **Read-back:** after the change, `sf data query -o {{ORG_ALIAS}} -q "SELECT Id, CalculationStatus FROM Quote WHERE Id = '<QUOTE_ID>'"` should show a completed status, and the edited field's value must persist after you reload the page.
- Row actions that update line fields directly count as off-editor changes, so follow them with Reprice All (or call Place Sales Transaction).
- Source: Revenue Cloud Base Foundations (Apache 2.0), transaction line editor, reviewed 05fd64ac.

## Notes
- By design there's no menu on component rows, so a single component can't be deleted from the grid. If the user wants component-level delete, add a `delete` item for components that deletes just that line and its relationship, and confirm the pricing behaviour first.
- The confirm dialog names the product, which makes it far harder to delete the wrong line.
- Deletes are capped at depth 5 of nesting, consistent with the reconfigure walk.
