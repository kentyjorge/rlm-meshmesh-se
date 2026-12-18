# RLM Place Sales Transaction Commit Foundation (Quote + Order)

## Overview
Deploys a reusable Apex layer for writing Revenue Cloud (Revenue Lifecycle Management) Quotes and Orders **only** through Place Sales Transaction (PST). Bundles expand, the pricing procedure runs, and the header never shows "Transaction Incomplete". Every other recipe in this suite builds on it:

1. `rlm-custom-plp-configure-before-add`
2. `rlm-reconfigure-bundle-line`
3. `rlm-line-editor-row-actions`
4. `rlm-quote-group-workspace`

Use it whenever custom UI or Apex must add, update, reconfigure, or delete sales-transaction lines.

Placeholder convention: `<<NAME>>`. Replace every placeholder before running anything.

| Placeholder | Meaning |
|---|---|
| `<<TARGET_ORG>>` | Org alias of the connected Salesforce org |
| `<<PROJECT_DIR>>` | Local SFDX project root (API version 64.0+; built and verified on 68.0) |

## Prerequisites

### Required Connections
- Salesforce org (System Administrator) with Revenue Cloud / RLM enabled. Get it through the platform's Salesforce connection; never use credential placeholders for Salesforce.

### Other Requirements
- Revenue Cloud features: Product Catalog Management, Salesforce Pricing (an active pricing procedure), Product Configurator, Transaction Management (Place Sales Transaction).
- The `RevSalesTrxn` Apex namespace must resolve in the org. If it doesn't, the first deploy fails with `Invalid type: RevSalesTrxn.*`, and RLM isn't provisioned.
- Quote and Order objects with Quote Line Groups enabled (`QuoteLineGroup`), and the standard price book active.
- Read the docs on Revenue Cloud before you start. Use the metadata deploy capability for deployments.

## Files in this recipe
```
force-app/main/default/classes/
  RLM_SalesTransactionHeader.cls (+meta)       Quote-or-Order abstraction + per-object schema map
  RLM_SalesTransactionGraphBuilder.cls (+meta) Builds PST record graphs (add / configured / reconfigured)
  RLM_PlaceSalesTransaction.cls (+meta)        PST executor wrapper + commit modes + graph helpers
  RLM_PlpTestData.cls (+meta)                  Shared test data (Account, Quote, Order, Product, PSM, PBE)
```
No placeholders inside these files. Copy them verbatim.

> **File layout.** Reference files are stored flat (no folders). Recreate the structure shown under "Files in this recipe": every `.cls` and `.cls-meta.xml` goes in `force-app/main/default/classes/`.

## Steps

### Step 1: Check for name collisions
```bash
cd <<PROJECT_DIR>>
sf data query --target-org <<TARGET_ORG>> --use-tooling-api \
  --query "SELECT Name FROM ApexClass WHERE Name LIKE 'RLM\_%'" --json
```
If any of the four class names already exist, stop. Ask the user whether to overwrite them or rename them with a different prefix. Renaming must be consistent across every recipe in the suite.

### Step 2: Copy the classes into the project
Copy `force-app/main/default/classes/*` from this recipe into `<<PROJECT_DIR>>/force-app/main/default/classes/`. Set `<apiVersion>` in each `-meta.xml` to the project's `sourceApiVersion` if it is lower than 68.0 and the deploy complains.

### Step 3: Deploy
```bash
sf project deploy start --target-org <<TARGET_ORG>> --wait 20 \
  --metadata ApexClass:RLM_SalesTransactionHeader ApexClass:RLM_SalesTransactionGraphBuilder \
             ApexClass:RLM_PlaceSalesTransaction ApexClass:RLM_PlpTestData
```
Test coverage for these classes comes from the tests in `rlm-custom-plp-configure-before-add` (`RLM_CustomPlpControllerTest`, `RLM_ConfiguratorLaunchServiceTest`). In production orgs, deploy recipe 2 in the same deployment so coverage is met.

### Step 4: Learn the API (used by every downstream recipe)
- `RLM_SalesTransactionHeader.load(recordId)` infers Quote or Order from the Id prefix. It reads the header WITH USER_MODE and exposes:
  - `pricebook2Id`, `currencyCode`, `accountId`, `defaultStartDate`
  - `isEditable` / `notEditableReason`: false while a calculation is in progress (QueuedForPricing, Saving, ConfigurationInProgress, and so on)
  - `schema`: line, group, attribute, and relationship object and field names
- `RLM_SalesTransactionGraphBuilder`:
  - `forAddLines(header, lines, groupTarget)`: header PATCH, ramp group PATCHes, and one line POST per line × segment. PBE, product, and selling model ids are revalidated server-side.
  - `forConfiguredTree(header, transactionContext, groupTarget)`: translates the Product Configurator's saved tree (synthetic `ref_` ids) into line, attribute, and relationship POSTs.
  - `forReconfiguredTree(header, transactionContext, rootLineId)`: diffs the saved tree against the persisted bundle:
    - PATCH quantity and attributes on kept lines
    - POST new components with their relationships
    - DELETE removed components (relationships first, then lines, deepest first)
    - never deletes the root
- `RLM_PlaceSalesTransaction`:
  - `commitWithExpansion(name, records)`: pricing FORCE + configuration FORCE. Pass a bundle root and PST expands its components.
  - `commitConfigured(name, records)`: pricing FORCE + configuration SKIP. Use it for configurator output, edits, and deletes.
  - `commitRampAdd(name, records)`: config FORCE + `GroupRampActionEnum.AddProducts`.
  - `revalidate(headerId)`: header-only reprice after direct DML; best-effort.
  - Helpers: `post`, `patch`, `del`, `referenceToken('refLine0')` → `@{refLine0.id}`, `describeGraph`.
  - Each method returns `Result{isSuccess, errorMessage, referenceIds, response}` and does not throw on PST errors.

Minimal call pattern (Apex):
```apex
RLM_SalesTransactionHeader h = RLM_SalesTransactionHeader.load(quoteId);
if (!h.isEditable) throw new AuraHandledException(h.notEditableReason);
List<RevSalesTrxn.RecordWithReferenceRequest> recs = new List<RevSalesTrxn.RecordWithReferenceRequest>{
    RLM_PlaceSalesTransaction.patch('refQuote', Quote.SObjectType, quoteId, new Map<String, Object>())
};
recs.add(RLM_PlaceSalesTransaction.del('refDelLine0', QuoteLineItem.SObjectType, lineId));
RLM_PlaceSalesTransaction.Result r = RLM_PlaceSalesTransaction.commitConfigured('MyGraph', recs);
if (!r.isSuccess) throw new AuraHandledException(r.errorMessage);
```

## Verification
- The deploy succeeds with 0 component errors.
- Run anonymous Apex against a real draft quote with at least one line. A header-only reprice must return `true`:
```bash
cat > /tmp/reval.apex <<'APEX'
Id q = [SELECT Id FROM Quote WHERE Status = 'Draft' ORDER BY LastModifiedDate DESC LIMIT 1].Id;
System.debug('REVAL ' + RLM_PlaceSalesTransaction.revalidate(q).isSuccess);
APEX
sf apex run --target-org <<TARGET_ORG>> --file /tmp/reval.apex | grep "REVAL"
```
- Full functional verification happens in recipes 2–5.

## Troubleshooting

### Issue: Bundle components not created, or the quote is not priced, after inserting QuoteLineItem directly
**Cause:** Direct DML bypasses bundle expansion and the pricing procedure, and stamps `ValidationResult = TransactionIncomplete`.
**Fix:** Write lines only through PST (`commitWithExpansion` / `commitConfigured`). After any unavoidable direct DML, call `RLM_PlaceSalesTransaction.revalidate(headerId)`.

### Issue: Duplicate component lines after saving a configurator result
**Cause:** Configuration FORCE on an already-expanded tree re-runs configuration rules, which re-add required components (confirmed live).
**Fix:** Use `commitConfigured` (configuration SKIP) for any fully built tree.

### Issue: `END_DATE_MISSING` or "BillingFrequency can't be null" with configuration SKIP
**Cause:** Date, term, and billing derivation only runs under configuration FORCE.
**Fix:** The graph builder sets start date, end date, term, and billing frequency per line explicitly. Keep that logic if you modify the builder.

### Issue: "No quote found in the record list."
**Cause:** PST requires the header in every graph.
**Fix:** Always include a header PATCH (empty field map is fine) as the first record.

### Issue: Custom fields silently not saved through a PST PATCH
**Cause:** PST PATCH is a pricing operation and drops non-pricing custom fields (confirmed live).
**Fix:** Write those fields with DML `as user`, then call `revalidate(headerId)` and ignore its Result.

### Issue: Order lines missing start date or billing frequency
**Cause:** OrderItem uses `ServiceDate` and `BillingFrequency2`, not the Quote field names.
**Fix:** Always resolve field names through `header.schema` (`RLM_SalesTransactionHeader.schemaFor`). Never hardcode them.

### Issue: Ramp segment lines missing or rejected
**Cause:** RampIdentifier and SegmentIdentifier were written manually, or the target group is not `IsRamped`.
**Fix:** Never write those fields; `commitRampAdd` lets the platform stamp them. v1 of the configured-tree path commits to the current segment only.

## Notes
- All reads are WITH USER_MODE and PST performs DML as the user. Don't add SOQL or DML inside loops in callers.
- `MAX_EMITTED_LINES = 200` caps one graph. Split larger operations.
- Reference-token pattern: create the parent with ref `refLine0`, then point a child's field at `@{refLine0.id}` in the same graph.
