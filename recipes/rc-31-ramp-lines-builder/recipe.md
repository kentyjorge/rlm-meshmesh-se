# RLM Ramp Lines: Multi-Year Ramp Builder on the Quote

## Overview
This recipe adds a **Ramp Lines** button to Revenue Cloud (RLM) quotes. The rep opens it, picks a segment type (Yearly or Custom), defines the segments (start/end dates, optional uplift % and discount, name), and applies the ramp. The builder then:
1. puts the quote's lines into a first ramp segment group,
2. clones that group into the other segments through the Revenue Cloud sales-transaction APIs,
3. aligns each segment's dates, writes each segment's uplift onto its group, and reprices,
4. sets the quote term (`RLM_TermMonths__c`) and the quote end date (`RLM_EndDate__c`) from the segments.

The result is one quote that carries a multi-year ramp (for example Year 1 / Year 2 / Year 3 with a yearly uplift) instead of several opportunities.

Tested in a Revenue Cloud demo org (customer demo, Dec 2026) on a 3-year ramp. The files in this recipe are the **hardened** version from that run; see "Fixes applied".

| Component | File(s) | Role |
|---|---|---|
| Quote action | `Quote.Ramp_Lines.quickAction-meta.xml` | "Ramp Lines" button (Flow action) |
| Screen flow | `Launch_Create_Ramps.flow-meta.xml` | One screen (`CreateGroupRamps`) hosting `c:quoteRampBuilder`; passes `recordId` |
| LWC | `quoteRampBuilder.{js,html,css,js-meta.xml}` | Segment editor; targets FlowScreen and RecordPage. Calls `QuoteRampController.getQuoteRampContext` (cacheable) and `applyGroupRamp` |
| Apex | `QuoteRampController.cls` (+meta) | Builds the ramp. Public methods: `getQuoteRampContext(Id quoteId)`, `applyGroupRamp(Id quoteId, String segmentsJson, String additionalSegmentLinesJson)`, `addProductToRampSegments(...)` |
| Apex test | `QuoteRampControllerTest.cls` (+meta) | 15 unit tests with an HTTP callout mock |
| Apex test | `QuoteRampControllerFlowTest.cls` (+meta) | **New in v2.1:** 8 end-to-end tests of `applyGroupRamp` and `addProductToRampSegments` (mocked Revenue Connect by URL, seeded ramped groups). Together: **84% coverage** of `QuoteRampController` (was 32%) |
| Apex helper | `RevConnectCallout.cls` (+meta) | POSTs to `callout:SelfOrgNC/services/data/v65.0/connect/rev/...` |
| Flow (optional, recommended) | `RLM_QuoteLine_Sync_Dates_From_Quote.flow-meta.xml` | After-save on QuoteLineItem: copies Quote StartDate / `RLM_EndDate__c` to **non-segment** lines; skips Evergreen and ramp-segment lines |
| Example | `ramp-spec.example.json` | Worked 3-year example with expected results |

Files are stored flat. Place them in SFDX folders as shown in Step 2.

## Prerequisites

### Required Connections
- Salesforce org (salesforce-core) with **System Administrator** access: Revenue Cloud / Revenue Lifecycle Management with quote line groups and ramp segments (Transaction Line Editor "Create Ramp Schedule" available). Pass the org alias literally in every command.

### Other Requirements
- **Self-org connection (required).** The builder calls the Revenue Cloud clone and place APIs as the running user through the named credential `SelfOrgNC`. Run the **RevCloud Self-Org OAuth Setup** recipe first (ConnectedApp `RevCloud`, AuthProvider `RevCloud`, ExternalCredential `SelfOrgOAuthEC`, NamedCredential `SelfOrgNC`, and a permission set that grants `SelfOrgOAuthEC-default`: the shipped `SelfOrg_OAuth_Callout_Access` or the org's own, see RC-10 Step 7), and authenticate the principal. Its test callout must print `STATUS=200`.
  - **Every user who runs Ramp Lines** needs that granting permission set (for example `SelfOrgAuth` in the source demo org).
- **Quote fields:**
  - `Quote.RLM_TermMonths__c` (Number 18,0): total ramp term in months.
  - `Quote.RLM_EndDate__c` (Date): the term end date. The standard `Quote.EndDate` is deliberately not used.
  - Create them if missing. The `RLM_EndDate__c` definition is in the RLM Renewals, Amendment Upsell & Quote Date Sync recipe.
- A priced Draft quote with 2+ subscription (term-defined) lines for testing.
- Use the metadata deploy guidance for deploy patterns, and the salesforce-browser guidance for the page step.

## Steps

### Step 1: Pre-check
```bash
sf data query -o {{ORG_ALIAS}} --use-tooling-api -q "SELECT Name FROM ApexClass WHERE Name IN ('QuoteRampController','QuoteRampControllerTest','RevConnectCallout')"
sf data query -o {{ORG_ALIAS}} --use-tooling-api -q "SELECT DeveloperName, ActiveVersionId FROM FlowDefinition WHERE DeveloperName IN ('Launch_Create_Ramps','RLM_QuoteLine_Sync_Dates_From_Quote')"
sf data query -o {{ORG_ALIAS}} --use-tooling-api -q "SELECT DeveloperName FROM LightningComponentBundle WHERE DeveloperName = 'quoteRampBuilder'"
sf data query -o {{ORG_ALIAS}} --use-tooling-api -q "SELECT DeveloperName FROM CustomField WHERE TableEnumOrId = 'Quote' AND DeveloperName IN ('RLM_TermMonths','RLM_EndDate')"
```
- If `RevConnectCallout` already exists (for example from another Revenue Cloud build), compare it with this file. If they're identical, skip it; if they differ, stop and ask.
- If `RLM_QuoteLine_Sync_Dates_From_Quote` already exists, compare versions. This copy **skips ramp-segment lines**. Keep the newer logic, and don't deploy over a customized version without asking.
- Confirm the self-org callout returns `STATUS=200`, using the OAuth recipe's test callout.

- **Check the ramp-schedule setting.** *Multiple Ramp Schedules Per Transaction* (`enableGroupRampMultiSchedulePref` in Revenue Management settings) decides how a group ramp is structured:
  - **ON:** two levels. One top-level `QuoteLineGroup` with `Type = 'RampScheduleGroup'` holds one segment subgroup per period, each pointing to it through `ParentQuoteLineGroupId`.
  - **OFF:** a single-level list of period groups.

  Neither EditGroup nor clone creates the parent schedule group. This controller creates it, so record the setting in `spec.orgTruth` and expect the two-level shape when it's ON. To check, retrieve `Settings:RevenueManagement` and read `enableGroupRampMultiSchedulePref`.

### Step 2: Lay out the project
```bash
P={{WORKDIR}}/ramp; mkdir -p $P/force-app/main/default/{classes,lwc/quoteRampBuilder,flows,quickActions}
echo '{"packageDirectories":[{"path":"force-app","default":true}],"sourceApiVersion":"66.0"}' > $P/sfdx-project.json
D=$P/force-app/main/default
cp QuoteRampController.cls* QuoteRampControllerTest.cls* QuoteRampControllerFlowTest.cls* RevConnectCallout.cls* $D/classes/
cp quoteRampBuilder.js quoteRampBuilder.html quoteRampBuilder.css quoteRampBuilder.js-meta.xml $D/lwc/quoteRampBuilder/
cp Launch_Create_Ramps.flow-meta.xml RLM_QuoteLine_Sync_Dates_From_Quote.flow-meta.xml $D/flows/
cp Quote.Ramp_Lines.quickAction-meta.xml $D/quickActions/
```
The meta files use `<apiVersion>` 68.0 (66.0 for the action). If the org rejects 68.0, lower those values to the org's maximum.

### Step 3: Deploy Apex and LWC (dry run first)
```bash
cd {{WORKDIR}}/ramp
sf project deploy start -o {{ORG_ALIAS}} -d force-app/main/default/classes -d force-app/main/default/lwc --test-level RunSpecifiedTests --tests QuoteRampControllerTest --tests QuoteRampControllerFlowTest --dry-run
sf project deploy start -o {{ORG_ALIAS}} -d force-app/main/default/classes -d force-app/main/default/lwc --test-level RunSpecifiedTests --tests QuoteRampControllerTest --tests QuoteRampControllerFlowTest
```
Then run `QuoteRampControllerTest` and `QuoteRampControllerFlowTest` explicitly: expect 23 passing, `QuoteRampController` ≥ 75% (84%) and `RevConnectCallout` 91%. Deploy `RevConnectCallout` in the same pass as the controller.

### Step 4: Deploy flows and the quick action
```bash
sf project deploy start -o {{ORG_ALIAS}} -d force-app/main/default/flows -d force-app/main/default/quickActions --test-level RunSpecifiedTests --tests QuoteRampControllerTest
```
Both flows deploy as Active. The date-sync flow is optional; skip its file if the org already has a newer one.

### Step 5: Put the button on the Quote page
1. Find the active Quote Lightning page (for example `RLM_Quote_Record_Page`).
2. Retrieve that page fresh, and add `Quote.Ramp_Lines` to the highlights-panel action list (`<valueListItems><value>Quote.Ramp_Lines</value></valueListItems>`). Keep every existing button.
3. Deploy the page. If the page uses Dynamic Actions configured only in the UI, add the action through Lightning App Builder in the browser instead.

### Step 6: Verify end-to-end
1. On a Draft quote with 2+ subscription lines, open **Ramp Lines**. Choose **Yearly**, set 3 segments (for example 2026-12-01→2027-11-30, 2027-12-01→2028-11-30, 2028-12-01→2029-11-30), add uplift on Years 2 and 3 (for example 5% and 10%), and apply.
2. Check:
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Name, IsRamped, SegmentType, StartDate, EndDate, UnitPriceUplift FROM QuoteLineGroup WHERE QuoteId = '{{QUOTE_ID}}' ORDER BY SortOrder"
sf data query -o {{ORG_ALIAS}} -q "SELECT QuoteLineGroup.Name, Product2.Name, Quantity, StartDate, EndDate, NetUnitPrice FROM QuoteLineItem WHERE QuoteId = '{{QUOTE_ID}}' ORDER BY QuoteLineGroup.SortOrder"
sf data query -o {{ORG_ALIAS}} -q "SELECT RLM_TermMonths__c, RLM_EndDate__c, EndDate FROM Quote WHERE Id = '{{QUOTE_ID}}'"
```
Expected:
- 3 ramped segment groups, each with the selected lines and its own dates. Segment net unit prices reflect each segment's uplift on the **base** price.
- `RLM_TermMonths__c = 36`, `RLM_EndDate__c = 2029-11-30`, and the standard `EndDate` stays blank.
- **Worked example (the source demo org, Dec 14, 2026):** a ZZ-TEST USD quote built with the in-org Guided Quote: QB-API × 5, 2027-01-01 → 2029-12-31, USD 150,000. Ramped Yearly × 3 with Year 2 +5% and Year 3 +10%. Results:
  - toast "Ramp schedule was applied successfully";
  - 3 ramped groups (Year 1–3) with continuous dates, plus a **"Ramp Schedule" container** group;
  - net unit price **10,000 / 10,500 / 11,000** (each uplift applies to the Year 1 price; uplifts **don't compound**);
  - `RLM_TermMonths__c` 36, `RLM_EndDate__c` 2029-12-31, standard `EndDate` blank;
  - GrandTotal **USD 157,500**, pricing status CompletedWithPricing.
- Run the tests: `sf apex run test -o {{ORG_ALIAS}} -n QuoteRampControllerTest -n QuoteRampControllerFlowTest -c -r human -w 10` → 23 pass, `QuoteRampController` ≥75% (84% in the source demo org, Dec 2026). Some trial orgs skip tests during deploy (0 tests run), so always run them yourself afterwards.

## Fixes applied (Dec 2026 hardening; already in these files)

| Area | Before | After |
|---|---|---|
| Term (`RLM_TermMonths__c`) | 12-month segments counted as 11 (months between start and the inclusive end date) | Segment end dates are inclusive, so months are measured to **end + 1 day**: 3 × 12 = 36 (`totalTermMonths`) |
| Quote end date | Wrote the standard `Quote.EndDate` and left it at the Year 1 end | Writes **`RLM_EndDate__c` = the last segment's end**, and never `Quote.EndDate` (native repricing copies `EndDate` onto Evergreen lines) |
| Existing ramp schedule on the quote | Failed mid-way in Revenue Cloud: "You can't add line items to a ramp schedule group" | (a) When picking the segment-1 group, it skips ramp-schedule **container** groups (groups that other groups sit under). (b) `assertNoEmptyRampSegments` stops early with a clear message if empty ramped segments already exist |
| Uplift | Applied to the base price | Unchanged by design: each segment's uplift is relative to the base price and doesn't compound. `UnitPriceUplift` always mirrors the current input, including clearing it when left blank |

## How it works (apply sequence in `applyGroupRamp`)
1. Validate the input and quote access; parse the segments (`segmentType`, `startDate`, `endDate`, `uplift` → `QuoteLineGroup.UnitPriceUplift`, `discount` → `QuoteLineItem.Discount`, `name` → `QuoteLineGroup.Name`). Stop if empty ramped segments exist.
2. Move all lines into a segment-1 group (create or reuse a non-container group).
3. Make group 1 the first ramp segment (EditGroup through `connect/rev/sales-transaction/actions/place`).
4. Clone the additional segments (N-1) through `connect/rev/sales-transaction/actions/clone`.
5. Align the dates on all ramped groups.
6. Add the selected extra lines to segments 2…N (`additionalSegmentLinesJson`, a map of 1-based segment number → line ids, e.g. `{"2":["<lineId>"]}`).
7. Apply each segment's uplift and discount and propagate SegmentType to the line items.
8. Update the quote dates and term: `RLM_EndDate__c` = the last segment end, `RLM_TermMonths__c` = the summed inclusive months.

**Since v2.3 also:**
- **Guard.** `applyGroupRamp` (the button) refuses a quote that already has ramped groups, before changing anything. The message is: "This quote is already ramped (N segment(s)). Adjust segments, dates and products directly on the quote, or rebuild the ramp from the AI assistant."
- **Step 5b: one-time bundle components stay in segment 1.** One-time components whose bundle root is term-based, and their children, are removed from segments 2..N with one `DeleteProducts` call. Their names are kept in `lastRemovedOneTimeComponents`.
- **Errors.** All errors go through `rampError()`:
  - Aura/VF callers (the Ramp Lines screen) get an `AuraHandledException`;
  - invocable and MCP callers get `QuoteRampController.RampException` carrying the real message.
- **One-time lines never get an end date or period boundary** when they're added to a ramp (Step 6 and `addProductToRampSegments`).

## Rebuilding a ramp (`rebuildGroupRamp`, v2.3)
Used by the AI tool `rca_applyQuoteRamp` with `replaceExistingRamp: true` (RC-36). The screen doesn't offer it by design. Everything runs in one call:
1. Record the products that exist only in segments 2..N. They are dropped and listed back.
2. `DeleteSegment` for each later segment, **last first**. Each call sends the group **and all of its quote lines** with `method: DELETE`.
3. `ConvertToNonRampedGroup` on segment 1 (IsRamped false, SegmentType cleared).
4. Reset the segment 1 line dates:
   - term lines get the new segment 1 start and end;
   - one-time lines get the start date only, with the end cleared.
5. Run the internal apply with segment 1 as the forced base. Any segment 1 uplift is cleared.
6. Delete leftover empty non-ramped groups. This DML runs after all callouts.

Discounts on the segment 1 lines are kept. **Don't reprice between steps 4 and 5:** a reprice there prices Year 1 over the old term. Doing everything in one call avoids it. The ramp action rules are recorded in RC-K10.

All writes to quote lines go through the sales-transaction APIs, so the quote stays priced and never "Transaction Incomplete".

## Troubleshooting

### Issue: "We couldn't access the credential(s)" or a 401 from the clone/place call
**Cause:** the running user lacks a permission set that grants `SelfOrgOAuthEC-default` (find it with RC-10 Step 7.2), or the `SelfOrgOAuthEC` principal isn't authenticated.
**Fix:** Assign the permission set, then re-authenticate the principal (OAuth recipe step 8).

### Issue: Deploy fails with `Invalid type: RevConnectCallout`
**Fix:** Deploy `RevConnectCallout` in the same pass as the controller (Step 3).

### Issue: `Invalid apiVersion 68.0` on deploy
**Fix:** Lower `<apiVersion>` in the flow and LWC meta files to the org's maximum.

### Issue: "You can't add line items to a ramp schedule group", or "This quote already has N empty ramp segment(s)"
**Cause:** the quote already has a ramp schedule (for example from the native Create Ramp Schedule action) with empty segments.
**Fix:** Remove the existing ramp schedule groups first. Since v2.3, Ramp Lines refuses an already-ramped quote up front ("This quote is already ramped"). To rebuild, use the AI tool with `replaceExistingRamp: true` (RC-36), or start a new quote.

### Issue: "Group ramping is not allowed for One-Time/Evergreen child with Proportional QSM : <product>"
**Cause:** a one-time or evergreen bundle child carries `QuantityScaleMethod = Proportional` (copied from the catalog component). After that, **every** Revenue Cloud update on the quote fails, even a plain PATCH.
**Fix:**
- Delete that quote line directly, then add it again without quantity scaling. The v2.3 `BundleComponentService` (RC-36) already leaves scaling off for one-time and evergreen children on ramp adds.
- If the user added the child through the native configurator and then ramps, the platform refuses the ramp. Name the product, remove the scaling or the line, and ramp again.

### Issue: Rebuild fails with "Enter an end time that's after the start time when the start and end dates are the same"
**Cause:** after `ConvertToNonRampedGroup`, the segment 1 lines kept the old ramp's dates, or a one-time line had an end date.
**Fix:** Use the v2.3 controller. It resets the segment 1 dates and never gives one-time lines an end date. Re-running the rebuild also repairs a quote half-built by an earlier failed run.

### Issue: Year 1 total jumps after a reset (e.g. 165,000 → 370,000)
**Cause:** the quote was repriced between the date reset and the rebuild, so it priced over the old term.
**Fix:** Don't reprice mid-way. Run the rebuild as one call, then reprice.

### Issue: A one-time product inside a term bundle shows up in every year
**Cause:** a controller older than v2.3. The old engine only moved one-time **bundle roots** to a One Time group.
**Fix:** Deploy the v2.3 controller. Step 5b keeps the component in segment 1 only.

### Issue: Term shows 11 / 23 / 35 months, or the quote end date stays at Year 1
**Cause:** an older controller version.
**Fix:** Deploy the controller in this recipe (see Fixes applied).

### Issue: Ramp segment line dates get overwritten after save
**Cause:** an older date-sync flow that doesn't skip segment lines.
**Fix:** Use this recipe's `RLM_QuoteLine_Sync_Dates_From_Quote`.

## Verified upstream (Release 264)
- **Call order** matches upstream: place the lines in one plain group, then EditGroup (IsRamped, SegmentType), then clone the **last** segment group N−1 times, then add the `RampScheduleGroup` parent when multi-schedule is ON. Clone takes at most one group id per call.
- **Wait for pricing to settle between calls.** Upstream waits on `Quote.CalculationStatus` reaching a final value after every mutating call:
  - `CompletedWithPricing`, or `CompletedWithTax` when tax runs, means settled.
  - Anything containing `Failed`, a partial-save value, or an unknown value means stop.
  - More than about 5 minutes counts as a failure.

  To verify on the validation org: confirm `applyGroupRamp` waits between EditGroup, clone and the uplift writes. If it doesn't, add a status check.
- **Uplift.** Upstream sets the per-segment percentage on each line's `QuoteLineItem.UnitPriceUplift`. The mode (`RampUpliftType`, Standard or Compound) goes on the ramp group: the top-level `RampScheduleGroup` when multi-schedule is ON. This controller writes `QuoteLineGroup.UnitPriceUplift`; to verify on the validation org, confirm the line-level uplift ends up as expected. A compound uplift keeps full precision, so add a rounding step if the demo needs cents. After any partial line edit on a compound ramp, run a whole-quote Force reprice and read net prices.
- **`RampIdentifier` is the cross-segment key**, constant per product across all segments. Group read-backs on it, not on `SegmentIdentifier` or `ParentQuoteLineGroupId`.
- **Read-back:**
  ```bash
  sf data query -o {{ORG_ALIAS}} -q "SELECT Id, Name, Type, ParentQuoteLineGroupId, IsRamped, SegmentType, SortOrder FROM QuoteLineGroup WHERE QuoteId = '<QUOTE_ID>' ORDER BY SortOrder"
  sf data query -o {{ORG_ALIAS}} -q "SELECT QuoteLineGroupId, RampIdentifier, Product2.Name, UnitPriceUplift, NetTotalPrice FROM QuoteLineItem WHERE QuoteId = '<QUOTE_ID>' ORDER BY RampIdentifier"
  ```
  Expect:
  - segments = periods;
  - exactly one `RampScheduleGroup` parent when multi-schedule is ON;
  - lines = products × periods, with every segment-1 `RampIdentifier` present in every segment.

  Sum `NetTotalPrice` for TCV, not `TotalPrice`.
- **Known limit:** a group-ramped bundle added by API with a one-time or evergreen child couldn't be amended or cancelled later in upstream tests. Avoid that shape for a lifecycle demo.
- Source: Revenue Cloud Base Foundations (Apache 2.0), ramped quotes, reviewed 05fd64ac.

## Notes
- Rollback:
  1. Remove the action from the Quote page.
  2. Delete `Quote.Ramp_Lines` and deactivate/delete `Launch_Create_Ramps`.
  3. Delete the LWC and the two controller classes. Keep `RevConnectCallout` if another build uses it.
  4. Deactivate the date-sync flow if it was added by this recipe.
- Billing schedules and downstream billing aren't created by this recipe. They come from the order once the ramped quote is ordered.
- Related recipes: RC-36 AI Quoting Tools (ramp tools on this engine); RevCloud Self-Org OAuth Setup (prerequisite); RLM Renewals, Amendment Upsell & Quote Date Sync (`RLM_EndDate__c` and the date rules); RLM Quote Document Template (a grouped quote document prints one section per ramp segment).

## v2.3 (Dec 18, 2026): guard, rebuild, one-time components in Year 1
- `QuoteRampController` now matches the version proven in the source demo org on Dec 17–18 (live checks: 3 yearly segments with 5% uplift; rebuild to 2 × 18 months; add a one-time product; segment-only product dropped on rebuild; button refused on a ramped quote).
- New in it:
  - the already-ramped guard;
  - Step 5b (one-time components stay in segment 1);
  - `rebuildGroupRamp` with the segment 1 date reset;
  - one-time lines with no end date or period boundary;
  - the `RampException` / `rampError()` pattern;
  - payload builders marked `@TestVisible`;
  - `applyGroupRampInternal` marked `@TestVisible` (library change, so the flow tests can exercise a pre-seeded ramp past the guard).
- Tests:
  - `QuoteRampControllerTest` comes from the source org (catches `Exception`, because tests don't run in an Aura context);
  - `QuoteRampControllerFlowTest` now catches `Exception`, routes its pre-ramped scenarios through `applyGroupRampInternal`, and adds `applyGroupRamp_refusesAlreadyRampedQuote`.
  - In the source org, the 3 ramp test classes passed 41/41. The flow test changes are library edits: run both classes in a ramp-enabled org and expect ≥75% on `QuoteRampController`.
- **AI tools on the same engine:** RC-36 adds `rca_getQuoteRampContext`, `rca_applyQuoteRamp` (with `replaceExistingRamp`) and `rca_addProductToRampSegments`, plus `BundleComponentService`. Deploy RC-31 first.
- **Open:**
  - an engine pre-check that names one-time or evergreen children with Proportional scaling before ramping;
  - a UI rebuild option (the method is ready behind a confirmation).

## v2.1 (Dec 2026)
- Added `QuoteRampControllerFlowTest`: the earlier test class alone gave 32% coverage, which fails a production deploy. Both classes together give 84% (23/23 passing, verified in the source demo org).
- The flow tests seed ramped `QuoteLineGroup` rows and lines with DML **before** `Test.startTest()` (DML before a mocked callout in the same transaction is not allowed). The mock answers by URL (`actions/clone` vs `actions/place`), and can return a 400 "isn't the primary segment" on the first clone to exercise the line-clone fallback.
- Tests read the first active open Opportunity stage instead of assuming `Prospecting`.


## v2.2 note: why RC-31 stays on the callout (Dec 2026)
RC-30 now prices in-org through `QB_SalesTransactionService` (`RevSalesTrxn`). We checked whether the ramp builder could do the same; it can't yet, so **RC-31 still requires RC-10** (Named Credential `SelfOrgNC`, an authenticated principal, and a permission set that grants the principal assigned to demo users).
- **No in-org clone.** `RevSalesTrxn` has only `PlaceSalesTransactionExecutor`, and the org has no clone standard action (checked in the source demo org, API 68). `applyGroupRamp` needs `/actions/clone` for segments 2..N.
- **Callouts can't follow in-org DML.** An in-org place commits nothing until the transaction ends, so any later callout in the same transaction fails with "uncommitted work pending". `applyGroupRamp` places and then clones, so mixing modes would break it.
- **Add Products request.** `addProductToRampSegments` sends `groupRampAction: "AddProducts"` and placeholder `id`s on new lines. The in-org executor has no confirmed parameter for `groupRampAction`, so this path stays on the callout too.
- If a later release adds an in-org clone (re-run the RC-00 org check, `revSalesTrxnAvailable` / clone probe), route every call in `QuoteRampController` through the service at once, never only some of them.
- `QB_SalesTransactionService` is shared with RC-30. Deploying RC-31 next to it is fine; RC-31 doesn't call it.

## v2.2.1 (Dec 14, 2026): proven live
RC-10 was completed in the source demo org using the admin's own permission set `SelfOrgAuth`. The test callout returned 200. The ramp builder then passed the worked example in Step 6 (USD 157,500). Tests: 23/23, `QuoteRampController` 84%, `RevConnectCallout` 91%.

