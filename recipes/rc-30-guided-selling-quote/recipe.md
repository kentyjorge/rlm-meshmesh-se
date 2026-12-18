> **#Standard** · Used in almost every Revenue Cloud demo org. Part of the RC-00 "Standard set" preset. Standard for the QuantumBit catalog: deploy the QuantumBit **Guided Quote** as is. For a custom catalog, swap the product codes and questions (section 8). **v2.2:** pricing runs in-org by default, so RC-10 is no longer required.

# Recipe: Guided Selling Quote Flow for Revenue Cloud (QuantumBit "Guided Quote")

A **Guided Quote** button on the Opportunity asks the rep five short questions and builds a **priced Revenue Cloud quote**. The quote is created with the standard Revenue Cloud quoting subflows, discounted if asked, and force-repriced, so the totals the rep sees are final.

**Source of truth (v2.2):** the `QB_Guided_Quote` flow and its Apex as rebuilt in the source demo org (Dec 2026) for **in-org pricing**. The original capture came from the reference demo org (`<test-org-alias>`). Three changes were made for portability and verified there: the builder reads the currency only in multi-currency orgs, and both tests choose their stage and currency from the org. Result: 15/15 tests pass; coverage 97% builder, 93% reprice, 91% service.

> **Pricing mode switch.** By default every Place Sales Transaction call runs **in the same Apex transaction** through the platform `RevSalesTrxn` API (`QB_SalesTransactionService`). No callout, OAuth or named credential is needed, so **RC-30 no longer requires RC-10**. Set the custom label `QB_Pricing_Use_Callout` to `true` to send the identical body through `RevConnectCallout` / `SelfOrgNC` instead (the pre-v2.2 behaviour). Changing the label needs no redeploy; the callout mode needs RC-10.

---

## 1. What the rep experiences

1. On an open Opportunity, the rep clicks **Guided Quote** (Flow quick action `Opportunity.QB_Guided_Quote`).
2. **Solution area:** "Integration and API solutions" (default) or "Infrastructure". Infrastructure stops with a message pointing to New Quote and the QuantumBit Hardware catalog.
3. **Scope:**
   - "Specific features" (default) or "Holistic solution". Holistic adds **QuantumBit Complete Solution** (`QB-COMPLETE`) with its default components.
   - "Will the customer require automation and workflow?" Yes adds **Additional Flows - QB Starter** (`QB-FLO-STRT`) × 1.
4. **API usage:**
   - High / Medium (default) / Low sets the default API quantity: 10 / 5 / 1.
   - "Government client?" Yes switches **Additional API** (`QB-API`) to **Additional API Gov** (`QB-API-GOVT`).
5. **Term and discount:**
   - API quantity (minimum 1).
   - Start date (default: first of next month).
   - Term in months (default 12).
   - Discount %.
6. **Confirm:** a bill of materials with list prices per year, the term dates, an estimated total, and an approval hint for the discount.
7. **Result:** a link to the new quote, its number and the **grand total after repricing**, plus a "Some steps need attention" list if any step failed.
8. **Guard rails:**
   - A closed opportunity shows a message and stops.
   - A fault goes to an error screen, with a link to any partially built quote.

---

## 2. Prerequisites

| Need | Check |
|---|---|
| Salesforce org connection (Revenue Cloud / RLM), System Administrator | Same literal alias in every command |
| **Platform `RevSalesTrxn` Apex API** (in-org mode, default) | Deploying `QB_SalesTransactionService` is the check: it fails to compile if the API is missing. RC-00 `org_truth.py` records `revSalesTrxnAvailable` |
| *Only in callout mode* (`QB_Pricing_Use_Callout = true`): **RC-10** Named Credential `SelfOrgNC` (auth provider **RevCloud**) with a test callout returning 200 | `SELECT DeveloperName FROM NamedCredential WHERE DeveloperName = 'SelfOrgNC'` |
| Multi-currency orgs | The flow and builder filter price entries by the opportunity currency and stamp it on the quote. **Single-currency org:** run `strip_currency.py` on the flow before deploying (the classes adapt on their own) |
| **Standard Revenue Cloud quoting subflows** (namespace `quotingAI`, shipped with the org, not a package): `createInitialQuoteOnOpp`, `addQuoteLineItemToQuote`, `applyDiscountToQuoteLine` | `SELECT ApiName, IsActive FROM FlowDefinitionView WHERE NamespacePrefix = 'quotingAI'` (present and active in baseline QuantumBit orgs) |
| **Products** active with a **Term Annual** price on the Standard Price Book: `QB-API` (15,000), `QB-API-GOVT` (1,450), `QB-FLO-STRT` (24,000), `QB-COMPLETE` (0; components are priced) | See Step 0 |
| Selling model named exactly **Term Annual** | Looked up by name; no hard-coded ids |
| An **active** pricing procedure with QuantumBit volume and attribute pricing | Repricing a quote gives the expected totals (section 6) |
| For the optional builder only: `Quote.RLM_TermMonths__c`, `Quote.RLM_EndDate__c` | They exist in QuantumBit orgs (owned by A4 / RC-61 in RC-00) |

The flow doesn't write the term fields itself. Start and end dates go on the lines.

---

## 3. Architecture

```
Opportunity quick action "Guided Quote" (Flow)
 └─ Screen flow QB_Guided_Quote  (API 66.0)
     ├─ Get_Opportunity → Get_Opportunity_Pricebook → Get_Standard_Pricebook → Get_Term_Annual_Model
     ├─ Get_Product_Bundle / _Flows / _API / _API_Gov (by ProductCode) + Get_Price_* (Term Annual PBEs)
     ├─ Check_Opportunity_Open ──closed──► Scr_Closed
     ├─ Scr_Solution_Area ─► Check_Solution_Area ──Infrastructure──► Scr_Infrastructure
     ├─ Scr_Scope ─► Scr_API ─► Scr_Terms ─► Scr_Confirm
     ├─ Create_Quote      = quotingAI__createInitialQuoteOnOpp (opportunityID, priceBookName, quoteName)
     ├─ Add_Line_Bundle   = quotingAI__addQuoteLineItemToQuote   (if Holistic)
     ├─ Add_Line_Flows    = quotingAI__addQuoteLineItemToQuote   (if Automation = Yes)
     ├─ Add_Line_API      = quotingAI__addQuoteLineItemToQuote   (always; QB-API or QB-API-GOVT)
     │      inputs: quoteId, productId, quantity, productSellingModelID (Term Annual), startDate, endDate
     ├─ Check_Discount ─► Loop_Lines (lines with ListPrice > 0) ─► quotingAI__applyDiscountToQuoteLine
     ├─ Reprice_Quote     = Apex RepriceQuoteAction (new transaction)
     │      └─ QB_SalesTransactionService.place(body)   pricingPref Force, graph = Quote PATCH
     │           ├─ default : RevSalesTrxn.PlaceSalesTransactionExecutor.execute (in-org, synchronous)
     │           └─ label QB_Pricing_Use_Callout = true : RevConnectCallout → callout:SelfOrgNC …/actions/place
     └─ Get_Quote ─► Scr_Result  (errors from each step collected in varErrors)

Optional for agents, Slack or MCP: Apex invocable QB_GuidedQuoteBuilder ("Build QuantumBit Guided Quote")
 └─ Same rules as the flow. One Place Sales Transaction call (configurationMethod System +
    addDefaultConfiguration, so the bundle's default components are added), then a discount call.
    Both calls go through QB_SalesTransactionService.
```

---

## 4. Files

| File | What it is |
|---|---|
| `QB_Guided_Quote.flow-meta.xml` | The screen flow: price lookups filtered by the opportunity currency; approval hint matching the QuantumBit thresholds |
| `QB_SalesTransactionService.cls` / `QB_SalesTransactionServiceTest.cls` (+meta) | **New in v2.2.** `place(Map body)` takes the same body the REST action takes and runs it in-org through `RevSalesTrxn` (or the callout when the label says so). Returns `Result{isSuccess, salesTransactionId, errorText, mode}`; has a test stub seam (`stubResult`, `lastBody`) |
| `CustomLabels.labels-meta.xml` | **New:** `QB_Pricing_Use_Callout` = `false` (the mode switch) |
| `strip_currency.py.txt` | **New:** removes the `CurrencyIsoCode` filters from the flow for single-currency orgs |
| `Opportunity.QB_Guided_Quote.quickAction-meta.xml` | Quick action, label **Guided Quote** |
| `RepriceQuoteAction.cls` (+meta) | Invocable "Reprice Quote": Place Sales Transaction with `pricingPref: Force`; refuses Approved, Presented, Accepted, Denied and Rejected quotes |
| `RepriceQuoteActionTest.cls` (+meta) | Service stub; success (asserts Force / PATCH / quote Id in the body), service error, locked quote, guards. Stage read from the org |
| `QB_GuidedQuoteBuilder.cls` / `QB_GuidedQuoteBuilderTest.cls` (+meta) | Optional invocable for agents, Slack, MCP and the RC-00 storyline (same rules as the flow) |
| `RevConnectCallout.cls` / `RevConnectCalloutTest.cls` (+meta) | Callout helper through `SelfOrgNC`, used only in callout mode. Still required to compile the service. Identical to RC-31's copy: deploy once |
| `bak-callout-*.txt` | The pre-v2.2 callout-only versions of the changed files, for reference |

---

## 5. Steps

### Step 0: Pre-checks
```bash
sf data query --target-org {{ORG_ALIAS}} -q "SELECT ApiName, IsActive FROM FlowDefinitionView WHERE NamespacePrefix = 'quotingAI' AND ApiName IN ('createInitialQuoteOnOpp','addQuoteLineItemToQuote','applyDiscountToQuoteLine')"
sf data query --target-org {{ORG_ALIAS}} -q "SELECT Product2.ProductCode, UnitPrice FROM PricebookEntry WHERE Pricebook2.IsStandard = true AND IsActive = true AND ProductSellingModel.Name = 'Term Annual' AND Product2.ProductCode IN ('QB-API','QB-API-GOVT','QB-FLO-STRT','QB-COMPLETE')"
sf data query --target-org {{ORG_ALIAS}} --use-tooling-api -q "SELECT Name FROM ApexClass WHERE Name IN ('RepriceQuoteAction','QB_GuidedQuoteBuilder','RevConnectCallout','QB_SalesTransactionService')"
sf data query --target-org {{ORG_ALIAS}} -q "SELECT IsoCode, IsCorporate FROM CurrencyType WHERE IsActive = true"
sf data query --target-org {{ORG_ALIAS}} --use-tooling-api -q "SELECT DeveloperName FROM QuickActionDefinition WHERE SobjectType = 'Opportunity' AND DeveloperName = 'QB_Guided_Quote'"
```
- RC-10 is **not** needed unless you will switch to callout mode.
- If the `CurrencyType` query errors, the org is single-currency: run `python3 strip_currency.py QB_Guided_Quote.flow-meta.xml` before Step 2.
- If the three `quotingAI` flows aren't all active, stop. The org's Revenue Cloud quoting features aren't enabled.
- If one of the four price entries is missing, stop and fix the catalog (A2). `QB-COMPLETE` must show 0.
- If any class or the action already exists, compare before overwriting. `RevConnectCallout` and `QB_SalesTransactionService` are shared with RC-31: deploy them once.

### Step 1: Deploy the Apex with tests
Put the classes in `force-app/main/default/classes/` (with their `-meta.xml`) and `CustomLabels.labels-meta.xml` in `force-app/main/default/labels/`. If the org already has other custom labels, merge this one label into a retrieved copy rather than overwriting the file.
```bash
sf project deploy start --source-dir force-app/main/default/labels --source-dir force-app/main/default/classes --target-org {{ORG_ALIAS}} --test-level RunSpecifiedTests --tests QB_SalesTransactionServiceTest --tests RepriceQuoteActionTest --tests QB_GuidedQuoteBuilderTest --tests RevConnectCalloutTest --wait 30
sf apex run test --target-org {{ORG_ALIAS}} -n QB_SalesTransactionServiceTest -n RepriceQuoteActionTest -n QB_GuidedQuoteBuilderTest -n RevConnectCalloutTest -c -r human -w 15
```
Some trial orgs skip tests during deploy (0 tests run), so always run them yourself afterwards. Expect 15 or more passing and every class at 75% or higher.
- Production demo orgs need 75% coverage or more. The tests stub the service and mock all callouts.
- `QB_GuidedQuoteBuilderTest` is `SeeAllData=true`: it needs an open Opportunity and the QuantumBit catalog.
- Skip `QB_GuidedQuoteBuilder` and its test only if no agent, Slack or storyline use is planned. The flow doesn't need it.

### Step 2: Deploy the flow and quick action
Copy `QB_Guided_Quote.flow-meta.xml` to `force-app/main/default/flows/` and the quick action to `force-app/main/default/quickActions/`.
```bash
sf project deploy start --source-dir force-app/main/default/flows/QB_Guided_Quote.flow-meta.xml --source-dir force-app/main/default/quickActions/Opportunity.QB_Guided_Quote.quickAction-meta.xml --target-org {{ORG_ALIAS}} --wait 20
```
The flow file is `<status>Active</status>`. Confirm it with `SELECT VersionNumber, Status FROM Flow WHERE Definition.DeveloperName = 'QB_Guided_Quote'` (tooling).

### Step 3: Put the button on the Opportunity page
- Retrieve the active Opportunity record page (QuantumBit: `RLM_Opportunity_Record_Page`), add `Opportunity.QB_Guided_Quote` to the Highlights panel actions, and deploy.
- Alternatively, add it in Lightning App Builder, or on the page layout's "Salesforce Mobile and Lightning Experience Actions". This takes the browser lock in RC-00.
- Keep the label **Guided Quote**.

### Step 4 (optional): Agent and Slack access
Expose `QB_GuidedQuoteBuilder` ("Build QuantumBit Guided Quote") and `RepriceQuoteAction` ("Reprice Quote") as Agentforce Apex actions, or as tools on the org's MCP server (`aa:apex-RepriceQuoteAction`). Their invocable descriptions are written for agents.

### Step 5: Approval hint text
The Confirm screen's `frmApprovalNote` now reads: 35% or more → Manager, Director, then VP; 25% or more → Manager, then Director; 15% or more → Manager; plus "Payment terms other than Net 30 also need Finance approval." That matches the QuantumBit baseline in RC-K12. Before deploying to another org, read its approval thresholds (RC-K12 §2 query, or `spec.orgTruth`) and edit the formula if they differ.

---

## 6. Verification

1. **Closed opportunity:** shows "This opportunity is closed" and creates nothing.
2. **Infrastructure:** shows the hardware message and creates nothing.
3. **Specific, no automation, Medium, not government, 12 months, 0%:** one line, `QB-API` × 5, priced by the active procedure (volume pricing applies), grand total > 0.
4. **Holistic + automation + High + 25%.** QuantumBit orgs differ in how many default components `QB-COMPLETE` has, so the total varies. **3 defaults** (reference org, Calumet Community Bank):

   | Line | Qty | List | Net unit | Total |
   |---|---|---|---|---|
   | QB-COMPLETE | 1 | 0 | 0 | 0 |
   | QB-API-REQT (bundle default) | 100 | 45 | 33.75 | 3,375 |
   | QB-DB (bundle default) | 1 | 12,000 | 9,000 | 9,000 |
   | QB-API-MGMT (bundle default) | 1 | 12,000 | 9,000 | 9,000 |
   | QB-FLO-STRT | 1 | 24,000 | 18,000 | 18,000 |
   | QB-API (volume tier at 10 = 10,000, then 25% off) | 10 | 15,000 | 7,500 | 75,000 |
   | **Year-1 total** | | | | **114,375** |

   **4 defaults** (the source demo org, which adds Professional Services Daily Rate `QB-SRV-OG-PSH` × 250): 7 lines, USD ≈ 161,250 (114,375 + 46,875). On an AUD account it came to **AUD 230,614.88**. Check the defaults with `SELECT Count() FROM ProductRelatedComponent WHERE ParentProduct.ProductCode = 'QB-COMPLETE' AND IsDefaultComponent = true` and compare against the right row.
4b. **Specific / Medium / 10% on a USD opportunity:** confirm screen shows USD 15,000; result `QB-API` × 5 (tier 10,000), 10% off, **USD 45,000.00**.

5. **Government:** `QB-API-GOVT` replaces `QB-API`.
6. **Result screen:** the grand total equals `Quote.GrandTotal` after repricing, and no "Some steps need attention" block appears.
7. **Reprice action alone:**
   ```apex
   RepriceQuoteAction.Request r = new RepriceQuoteAction.Request(); r.quoteId = '{{TEST_QUOTE_ID}}';
   System.debug(RepriceQuoteAction.reprice(new List<RepriceQuoteAction.Request>{ r })[0].message);
   ```
   Expect success and a new `Quote.LastPricedDate`. In-org mode is synchronous, so the quote is priced before the call returns.
9. **Currency (multi-currency org):** on an AUD opportunity the confirm screen shows AUD prices, and the quote's `CurrencyIsoCode` is AUD.
8. **Builder (if deployed):** the same answers through `QB_GuidedQuoteBuilder` give the same lines and total as the button.

---

## 7. Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Quote created with 0 lines, grand total 0 | A `quotingAI__addQuoteLineItemToQuote` step failed (missing Term Annual price, inactive product, wrong selling model). The error is listed under "Some steps need attention" | Check the PBEs in Step 0; read `varErrors` on the result screen |
| "Cannot deserialize instance of date from VALUE_STRING" | An Apex `Date` reached `RevSalesTrxn` (it serializes as `2027-01-01 00:00:00`) | Pass dates as ISO strings; `QB_SalesTransactionService.coerceFields` converts `Date` values. Check custom callers |
| "price book entry currency code is different" | Multi-currency org, and the price entry's currency differs from the quote's | Use the v2.2 flow and builder (currency filters). For custom callers, set `Quote.CurrencyIsoCode` and filter price entries by it |
| `QB_SalesTransactionService` doesn't compile (`RevSalesTrxn` unknown) | Org release lacks the in-org API | Deploy the pre-v2.2 callout files from `bak-callout-*.txt` instead (skip the service and label) and run RC-10 |
| "Reprice: HTTP 401" (callout mode only) | `SelfOrgNC` principal not authenticated, or the user lacks `SelfOrg_OAuth_Callout_Access` | Re-authenticate (RC-10 step 8); assign the permission set. Or set the label back to `false` |
| "Reprice: HTTP 404" (callout mode only) | Wrong API path or version | `RevConnectCallout` uses v65.0 `/connect/rev/sales-transaction/actions/place`; check the org's API version |
| Totals at list price, no volume pricing | Pricing procedure version inactive, or the decision tables are stale | Activate the procedure version; ask A2 for a pricing sync and decision-table refresh (RC-K2) |
| Discount not applied | The quote had no lines with ListPrice > 0 when the loop ran, or the line was locked | Check line list prices; the discount step's error is in `varErrors` |
| "cannot be repriced … Set it back to Draft" | The quote is Approved, Presented, Accepted, Denied or Rejected | Use a Draft quote |
| Bundle has no default components | The bundle's components aren't flagged default, or configuration rules failed | Check `ProductRelatedComponent.IsDefaultComponent` on `QB-COMPLETE` (RC-K7 §4) |
| Button missing on the Opportunity | Action not on the active record page (or an org-default page overrides it) | Step 3; check page activation |

---

## 8. Adapting to a custom demo (checklist)

The QuantumBit flow is the template. Rename the prefix (`QB_` → `<PFX>_`) and change only these:
- [ ] **Product lookups:** `Get_Product_Bundle` / `_Flows` / `_API` / `_API_Gov` filter on `ProductCode`. Set the customer's codes, and rename the labels and confirm-screen rows.
- [ ] **Questions and choices:** the radio choices `chIntegration`/`chInfrastructure`, `chSpecific`/`chHolistic`, `chAutoYes`/`chAutoNo`, `chHigh`/`chMedium`/`chLow`, `chGovYes`/`chGovNo`, and `frmDefaultApiQty` (10/5/1).
- [ ] **Selling model:** `Get_Term_Annual_Model` (by name) and the matching `Get_Price_*` lookups.
- [ ] **Messages:** `Scr_Infrastructure` text (catalog name), `frmApprovalNote` (the customer's approval rules).
- [ ] **Builder (optional):** the constants `BUNDLE`, `FLOWS`, `API`, `API_GOV`, `TERM_ANNUAL` and `defaultApiQuantity`, so agent-built quotes match the button.
- [ ] Deploy, add the button, and run section 6 with the customer's expected totals.

- [ ] **Single-currency org:** `strip_currency.py` on the flow.

For a card-style UI or multi-select needs, add a custom flow screen component; keep the builder contract unchanged.

## 8b. `RevSalesTrxn` Apex API reference (confirmed by compile probes, org API 68, Dec 2026)

Not in the public docs. The service wraps it; use this table only when writing a new caller.

| Item | Signature / values |
|---|---|
| Executor | `RevSalesTrxn.PlaceSalesTransactionExecutor.execute(...)`, **static**, with 5-, 6- and 7-argument overloads (an 8-argument call is ambiguous) |
| 5-arg | `execute(GraphRequest, PricingPreferenceEnum, ConfigurationExecutionEnum, ConfigurationOptionsInput, String)`. The meaning of the last `String` is undocumented; pass `null` |
| 6-arg (used) | 5-arg + `CatalogRatesPreferenceEnum` |
| 7-arg | 5-arg + `TaxPreferenceEnum` + one unidentified parameter |
| Returns | `PlaceSalesTransactionResponse`: `isSuccess`, `salesTransactionId`, `errorResponse` (items: `errorCode`, `message`, `referenceId`), `trackerId` (null: the call is synchronous), `statusUrl` |
| Graph | `new RevSalesTrxn.GraphRequest(String graphId, List<RecordWithReferenceRequest>)` |
| Record | `new RevSalesTrxn.RecordWithReferenceRequest(String referenceId, RecordResource)` |
| Resource | `new RevSalesTrxn.RecordResource(SObjectType, String method[, Id id])`; fields go in `fieldValues` (`Map<String,Object>`) |
| Enums | `PricingPreferenceEnum.{Force, Skip, System}`, `ConfigurationExecutionEnum.{Skip, System, Force}` (**not** `ConfigurationInputEnum`), `CatalogRatesPreferenceEnum.{Skip, Fetch}` |
| Options | `ConfigurationOptionsInput`: `validateProductCatalog`, `validateAmendRenewCancel`, `executeConfigurationRules`, `addDefaultConfiguration` |
| Dates | ISO strings only |
| References | `'@{refQuote.id}'` works as in REST |
| Tests | The real call can't be relied on in tests; use the service's stub seam |

## 8c. Automated UI tests
Lightning flow radio buttons need a click on the **label text**, not the input element.

## 9. Build lessons for custom catalogs
1. Copy the catalog's `QuantityScaleMethod` and `DoesBundlePriceIncludeChild` onto bundle links. Never hard-code `Proportional`.
2. Don't set `MinQuantity` on bundle components; it locks quantities in the line editor.
3. `configurationMethod: Skip` doesn't enforce CML rules.
4. Write term dates to `RLM_EndDate__c` / `RLM_TermMonths__c`, never to the standard `Quote.EndDate`.
5. Look up selling models by name; never hard-code their Ids.

## v2.2 (Dec 2026)
- **In-org pricing is the default:** new `QB_SalesTransactionService` and label `QB_Pricing_Use_Callout`. RC-30 no longer depends on RC-10.
- **Currency:** the flow's price lookups and the builder filter by the opportunity currency, and the builder stamps it on the quote. Fixes mixed currencies and "price book entry currency code is different" in multi-currency orgs. Single-currency orgs: `strip_currency.py`; the classes adapt on their own.
- **Approval hint** matches the QuantumBit thresholds (adds 35% → VP and the Finance note for payment terms).
- **Tests:** stage and currency read from the org; null assert message fixed (`'msg: ' + res.errorMessage`). 15/15 pass in the source demo org.
- Expected totals for 3- and 4-default `QB-COMPLETE` bundles.

