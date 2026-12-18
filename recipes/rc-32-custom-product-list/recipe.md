# RLM Custom Product List Page + Configure-Before-Add (Bundles Only)

## Overview
Deploys a custom, composable replacement for the stock Revenue Cloud Product List Page (Browse Catalogs).

- A screen flow (`RLM_DiscoverProductsCustom`) handles catalog selection, an optional ramp-segment step, and the custom PLP container `c:rlmPlpContainer`.
- Users can search, browse categories, filter facets, pick a selling model and quantity, and add simple products. Adds are committed through Place Sales Transaction (PST) with bundle expansion and pricing.
- For **Bundle** products, a **Configure** action opens the org's Product Configurator in a modal *before* the line exists. On Save & Exit, the fully configured tree (root, components, attributes, relationships) is committed in one repriced save, with configuration SKIP so every user choice is preserved.

It works for Quotes and Orders and can be launched from any host component, such as a quote record page or a group workspace.

Placeholders use the form `<<NAME>>`:
- `<<TARGET_ORG>>`: org alias
- `<<PROJECT_DIR>>`: SFDX project root
- `<<RECIPE_DIR>>`: absolute path to this recipe's folder
- `<<TEST_QUOTE_ID>>`: a Draft quote with an Account, Opportunity, and price book
- `<<BUNDLE_PRODUCT>>`: a configurable bundle in the catalog
- `<<SIMPLE_PRODUCT>>`: a simple product in the catalog

## Prerequisites

### Required Connections
- Salesforce org (System Administrator) with Revenue Cloud / RLM. Use the platform's Salesforce connection.

### Other Requirements
- **Recipe `rlm-pst-commit-foundation` deployed first.** `RLM_SalesTransactionHeader`, `RLM_SalesTransactionGraphBuilder`, `RLM_PlaceSalesTransaction`, and `RLM_PlpTestData` are required.
- Product Discovery enabled, with at least one active `ProductCatalog` containing categories and products. Optionally set a default catalog in Product Discovery Settings.
- Product Configurator enabled. The shipped flow `runtime_industries_cfg__ProductConfig` must be active, or a custom configurator flow must be assigned per product or based-on product.
- At least one product with `Type = 'Bundle'` AND `ConfigureDuringSale = 'Allowed'`, with product components, and one simple product. Both need active PricebookEntries (with ProductSellingModel) in the quote's price book.
- **Org-side dependencies that are NOT in this recipe.** They were pre-existing in the source org. Check for them first (Step 1):
  - Apex `RLM_ProductDiscoveryService`: `getCategories(req)`, `findProducts(req)`, `browseProducts(req)` (virtual, so tests subclass it). Inner classes:
    - `DiscoveryResult{products, facets, cursor}`
    - `DiscoveredProduct{productId, name, code, description, family, imageUrl, isBundle, isConfigurable, isQualified, fields, prices}`
    - `DiscoveredPrice{pbeId, price, productSellingModelId, sellingModelType, isDefault}`
    - `DiscoveredCategory{id, name, parentId, hasSubCategories}`
    - `DiscoveredFacet`, `FacetValue`
    - It wraps the Product Discovery Connect APIs (`/connect/pcm/...` / `/revenue/product-discovery`).
  - Apex `RLM_ProductDiscoveryRequest`: fluent builder with `.withSearchTerm()`, `.withFilter()`, and the `PD` constants.
  - Apex `RLM_DiscoveryPbeService`: `preferredPbeByProduct(Set<Id> priceIds, Id pricebook2Id)`, `queryValidPbes(Set<Id> pbeIds, Id pricebook2Id)`, `sellingModelLabels(Set<Id> psmIds)`.
  - LWC `rlmQuantityStepper`: attributes `row-key, value, min, step, allow-decimal, label, disabled`. It fires `quantitychange` with `detail {rowKey, value}`.

## Files in this recipe
```
force-app/main/default/classes/RLM_CustomPlpController(.cls|Test.cls) (+meta)   getContext, getCategories, listProducts,
                                                                                getConfiguratorLaunch, addItems, commitConfigured
force-app/main/default/classes/RLM_ConfiguratorLaunchService(.cls|Test.cls) (+meta)  buildLaunch (configure-before-add),
                                                                                buildReconfigureLaunch (used by recipe 3)
force-app/main/default/flows/RLM_DiscoverProductsCustom.flow-meta.xml           Catalog picker → ramp step → c:rlmPlpContainer
force-app/main/default/lwc/rlmConfiguratorModal/*                               LightningModal hosting the configurator flow
plp-lwc-bundle.json                                                             23 PLP LWC bundles (77 files) as {path: content}
```

> **File layout.** Reference files are stored flat (no folders). Recreate the structure shown under "Files in this recipe": `.cls`/`.cls-meta.xml` → `force-app/main/default/classes/`, `RLM_DiscoverProductsCustom.flow-meta.xml` → `force-app/main/default/flows/`, the three `rlmConfiguratorModal.*` files → `force-app/main/default/lwc/rlmConfiguratorModal/`. The remaining 77 LWC files come from `plp-lwc-bundle.json`, which already carries each file's full path.

## Steps

### Step 1: Check for the org-side dependencies
```bash
cd <<PROJECT_DIR>>
sf project retrieve start --target-org <<TARGET_ORG>> \
  --metadata ApexClass:RLM_ProductDiscoveryService ApexClass:RLM_ProductDiscoveryRequest \
             ApexClass:RLM_DiscoveryPbeService LightningComponentBundle:rlmQuantityStepper
```
- **All four retrieved:** continue.
- **Some missing:** stop and tell the user. Ask them to supply the source, for example by connecting the source org so you can retrieve them, or approve implementing them to the contract above. Don't guess an implementation silently.

Also check that nothing will be overwritten:
```bash
sf data query --target-org <<TARGET_ORG>> --use-tooling-api --json \
  --query "SELECT DeveloperName FROM LightningComponentBundle WHERE DeveloperName LIKE 'rlmPlp%' OR DeveloperName IN ('rlmConfiguratorModal','rlmSellingModelPicker')"
```

### Step 2: Write the LWC bundle to disk
`plp-lwc-bundle.json` maps project-relative path to exact content. Explode it verbatim:
```bash
python3 - <<'PY'
import json, os
b = json.load(open('<<RECIPE_DIR>>/plp-lwc-bundle.json'))['files']
for path, content in b.items():
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, 'w').write(content)
print(len(b), 'files written')
PY
```
Run it from `<<PROJECT_DIR>>`. Expect `77 files written`. Then copy `force-app/main/default/classes/*`, `flows/*`, and `lwc/rlmConfiguratorModal/*` from this recipe into the project.

### Step 3: Deploy in dependency order
```bash
sf project deploy start --target-org <<TARGET_ORG>> --wait 30 \
  --source-dir force-app/main/default/classes/RLM_ConfiguratorLaunchService.cls \
  --source-dir force-app/main/default/classes/RLM_CustomPlpController.cls \
  --source-dir force-app/main/default/classes/RLM_ConfiguratorLaunchServiceTest.cls \
  --source-dir force-app/main/default/classes/RLM_CustomPlpControllerTest.cls
sf project deploy start --target-org <<TARGET_ORG>> --wait 30 --source-dir force-app/main/default/lwc
sf project deploy start --target-org <<TARGET_ORG>> --wait 30 \
  --metadata Flow:RLM_DiscoverProductsCustom
```

### Step 4: Run the Apex tests
```bash
sf apex run test --target-org <<TARGET_ORG>> --wait 20 --result-format human \
  --class-names RLM_CustomPlpControllerTest RLM_ConfiguratorLaunchServiceTest
```
Expect all to pass. 16 tests passed on the original build after the bundle-only gate was added.

### Step 5: Grant access
Add `classAccesses` for `RLM_CustomPlpController` to the sales users' permission set, or use the one shipped in `rlm-quote-group-workspace`. Deploy it.

### Step 6: Launch it from a host
Embed the flow in a host LWC as a `lightning-flow` inside the host's own SLDS modal. This is the pattern from the group workspace:
```html
<lightning-flow flow-api-name="RLM_DiscoverProductsCustom"
                flow-input-variables={catalogInputs}
                onstatuschange={handleCatalogStatus}></lightning-flow>
```
```js
const inputs = [
  { name: 'recordId', type: 'String', value: this.recordId },
  { name: 'objectApiName', type: 'String', value: 'Quote' },           // or 'Order'
  { name: 'discoverProductsContext', type: 'Apex',
    value: { groupId: targetGroupId, groupName: targetGroupName, groupIsRamped: false } }
];
if (defaultCatalogId) inputs.push({ name: 'defaultCatalog', type: 'String', value: defaultCatalogId });
// handleCatalogStatus: when event.detail.status === 'FINISHED', close the modal and refresh the host data
```
Alternatively, activate the flow as the quote's Browse Catalogs / Add Products override.

How configure-before-add works:
1. `rlmPlpProductActions` shows Configure only when the row's `isConfigurable` is true. The server sets it only for `Type='Bundle' AND ConfigureDuringSale='Allowed'`.
2. The PLP calls `getConfiguratorLaunch`. That calls `RLM_ConfiguratorLaunchService.buildLaunch(header, pbeId, productId, psmId)`, which revalidates the PBE against the header's price book and builds a synthetic `ref_` root node.
3. The PLP opens `RlmConfiguratorModal.open({ size:'full', flowApiName, configuratorContext })`.
4. The modal passes `configuratorContext` to `lightning-flow` with type **'Apex'** (the literal string).
5. On the configurator's `save` event, the modal closes with `{status:'finished', transactionContext}`.
6. The PLP calls `commitConfigured`, which runs `forConfiguredTree` and then `RLM_PlaceSalesTransaction.commitConfigured` (pricing FORCE, configuration SKIP).

## Verification
1. The Apex tests in Step 4 pass.
2. In the browser, open `<<TEST_QUOTE_ID>>` and launch the flow from the host. Pick the catalog.
3. Search `<<SIMPLE_PRODUCT>>`. It has **Add** but **no Configure**. Add it with quantity 2, finish, and check that the line exists and is priced.
4. Find `<<BUNDLE_PRODUCT>>`. It shows **Configure**. Open it and confirm the configurator renders inside the modal. Tick an optional component and **verify the checkbox is actually checked**, then Save & Exit.
5. Query and confirm that the root, the chosen components, and the relationships all exist, with no duplicate components:
```bash
sf data query --target-org <<TARGET_ORG>> --query "SELECT Product2.Name, Quantity, NetTotalPrice FROM QuoteLineItem WHERE QuoteId='<<TEST_QUOTE_ID>>' ORDER BY CreatedDate DESC LIMIT 20"
sf data query --target-org <<TARGET_ORG>> --query "SELECT MainQuoteLine.Product2.Name, AssociatedQuoteLine.Product2.Name FROM QuoteLineRelationship WHERE MainQuoteLine.QuoteId='<<TEST_QUOTE_ID>>'"
```
6. The quote is not flagged Transaction Incomplete. Delete the test lines afterwards (recipe 4 has a Delete Line action).

## Troubleshooting

### Issue: Configure does nothing or the configurator never appears from Add Products
**Cause (likely):** the configurator was opened as a second modal nested inside the Add Products modal and ended up hidden. On the original build this couldn't be reproduced after the fix, but it was the observed symptom.
**Fix:** Open the configurator via `RlmConfiguratorModal` (LightningModal) from the component that owns the click, and handle the `save` event yourself. Don't rely on the stock nested launcher.

### Issue: Configure shows on simple products
**Cause:** the gate used only `ConfigureDuringSale`. 179 simple products showed Configure on the source org.
**Fix:** Gate on `Product2.Type = 'Bundle' AND ConfigureDuringSale = 'Allowed'` server-side, as in `RLM_CustomPlpController`.

### Issue: Configurator flow fails at launch with "not a valid data type"
**Cause:** the Apex input type was passed as `apex://ProductConfig.ConfiguratorContext`.
**Fix:** Pass `type: 'Apex'`, the literal string. The flow resolves `ProductConfig__ConfiguratorContext` itself.

### Issue: Configurator rejects the whole root node
**Cause:** a field that doesn't exist on `ProductConfig__SalesTransactionItem` was added to the node.
**Fix:** Only send the fields `buildLaunch` sends. Seed `subscriptionTerm` and `pricingTermUnit` only for `TermDefined` selling models.

### Issue: Duplicate components or missing dates after Save & Exit
See the `rlm-pst-commit-foundation` troubleshooting section: use configuration SKIP and set dates explicitly.

### Issue: "This quote cannot be edited"
**Cause:** the header is mid-calculation (`CalculationStatus` in progress).
**Fix:** Wait and retry. `RLM_SalesTransactionHeader.isEditable` guards this on purpose.

## Verified upstream (Release 264)
- **Every custom line-editor column field must be mapped in the sales transaction context definition.** If it isn't, edits to that field in the editor aren't saved. Extend the standard context (don't clone it); see RC-K8.
- **Adjustment Type column: editable currency or percent fields only.** A read-only or calculated field causes pricing errors. Start Date or End Date there can reset ramped line dates.
- **Use the Sales Transaction Line Editor** (`runtime_rca:salesTxnLineTable`). Group ramps and *Instant Pricing Active by Default* work only there.
- **Reprice All after any line change made outside the editor** (API, flow, trigger or a manual field update). Those changes invalidate the pricing status.
- **Read-back:** after the change, `sf data query -o {{ORG_ALIAS}} -q "SELECT Id, CalculationStatus FROM Quote WHERE Id = '<QUOTE_ID>'"` should show a completed status, and the edited field's value must persist after you reload the page.
- Lines added through the custom product list go in through Place Sales Transaction, so they arrive priced. Any extra field the modal sets afterwards must be in the context definition, or a reprice will drop it.
- Source: Revenue Cloud Base Foundations (Apache 2.0), transaction line editor, reviewed 05fd64ac.

## Notes
- `RLM_CustomPlpController` methods take one JSON string and return `JSON.serialize({isSuccess, errorMessage, ...})`, so errors render in the UI instead of as Aura errors.
- The container's `componentOverrides` and `lightning__dynamicComponent` capability stay disabled. They are gated by an unfinished spike, so leave them as shipped.
- `rollUpBundlePrices` shows a "From" estimate for bundles priced at 0, calculated as the sum of default components at list price. It's an estimate only.
- Next: `rlm-reconfigure-bundle-line` reuses `RlmConfiguratorModal` and `buildReconfigureLaunch` to edit an existing bundle.
