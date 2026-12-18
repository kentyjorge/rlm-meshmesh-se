# RC-83 Analytics · Account Asset Portfolio Timeline

> **Numbering:** first published as "RC-81". Renumbered **RC-83** on Dec 15, 2026, because RC-81 is *ARR & SKU Insights* and RC-82 is *Billing & Finance Cockpit*. **#Standard** in the RC-00 master runbook: owner A4, Wave 3, after the storyline orders have created assets.

## Overview
Adds an **Account Asset Portfolio Timeline** chart to the **Assets** tab of the Account record page in a Revenue Cloud (RLM) org. For the account's assets it shows:

- **Total Current MRR:** the sum of MRR across asset state periods that cover today.
- **Active Assets:** the number of the account's assets that have state periods.
- **A timeline chart,** one series per asset (labelled with the product name), over a fixed window of 12 months back to 12 months forward. It has:
  - a **Metric** switch: MRR or Quantity;
  - a **View** switch: stepped **Line** or stacked **Bar**;
  - a dashed **Today** marker;
  - a **Filter Assets by Name** box (matches asset or product name).

Ramp steps, amendments, renewals and co-termed adds all appear as steps, because the chart reads each asset's **Asset State Periods**.

It isn't a Salesforce report. A small Apex service queries the account's assets and their state periods, and the component draws them with **Chart.js v4.5.1** (MIT licence), stored as a static resource.

![Header and KPIs](asset-portfolio-header.png)
![Timeline](asset-portfolio-chart.png)

## Prerequisites

### Required Connections
- A Salesforce org connection with Revenue Cloud (Revenue Lifecycle Management) enabled.

### Other Requirements
- **Assets with Asset State Periods.** Lifecycle-managed assets are created from orders; ramped deals create one state period per ramp year.
- A Lightning **Account record page** with a Tabs component, ideally with an Assets tab. Any region works if there is no tab.
- **API version.** The source is saved at **67.0**. If the target org rejects it ("Invalid api version"), lower `<apiVersion>` in the four `-meta.xml` files and `sourceApiVersion` in `sfdx-project.json` to the org's maximum. The code uses nothing version-specific.
- No custom fields, flows or other components are needed.

### Placeholders
| Placeholder | Meaning |
|---|---|
| `{{ORG_ALIAS}}` | Target org alias |
| `{{ACCOUNT_FLEXIPAGE}}` | DeveloperName of the Account record page (for example `RLM_Account_Record_Page`) |
| `{{PERMSET}}` | Permission set that should grant Apex access for non-admin users |

## Files in this recipe
| File | Purpose |
|---|---|
| `rlmAccountAssetPortfolio.js`, `.html`, `.css`, `.js-meta.xml` | The Lightning web component. It targets Account record pages and has the label "Account Asset Portfolio Timeline". |
| `RLM_AccountAssetPortfolioService.cls` (+ meta) | `global with sharing` Apex class. The method `@AuraEnabled(cacheable=true) getAccountAssetTimeline(Id accountId)` returns the account's assets and their state periods (start, end, quantity, MRR). |
| `RLM_AccountAssetPortfolioServiceTest.cls` (+ meta) | 3 tests (populated timeline, empty account, null account). **100% coverage** in the source org. |
| `ChartJs.js`, `ChartJs.resource-meta.xml` | Static resource `ChartJs` (Chart.js 4.5.1 UMD build, `text/javascript`, Public cache) |
| `flexipage-snippet.xml` | `itemInstances` block for placing the component in the page XML |
| `package.xml`, `sfdx-project.json` | Manifest (4 components) and project file |
| `asset-portfolio-header.png`, `asset-portfolio-chart.png` | Screenshots from the source org |

## Steps

### Step 1: Pre-flight checks
```bash
# Name collisions (an existing ChartJs static resource is the most likely)
sf data query --target-org {{ORG_ALIAS}} -q "SELECT Name, ContentType, BodyLength FROM StaticResource WHERE Name = 'ChartJs'"
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT Name FROM ApexClass WHERE Name LIKE 'RLM_AccountAssetPortfolio%'"
sf org list metadata --target-org {{ORG_ALIAS}} --metadata-type LightningComponentBundle | grep -i rlmAccountAssetPortfolio

# Data to chart
sf data query --target-org {{ORG_ALIAS}} -q "SELECT Asset.AccountId, Asset.Account.Name, COUNT(Id) n FROM AssetStatePeriod GROUP BY Asset.AccountId, Asset.Account.Name ORDER BY COUNT(Id) DESC LIMIT 5"

# Account record page in use
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName FROM FlexiPage WHERE EntityDefinitionId = 'Account'"
```
If a `ChartJs` static resource already exists:
- **Chart.js 3.x or 4.x:** keep it. Leave `staticresources` out of the deploy and remove its `<types>` block from `package.xml`. The component only needs `window.Chart`.
- **Chart.js 2.x or another library:** don't overwrite it. Rename this resource (for example `ChartJs4`). Update the file names, the `package.xml` member, and the import in `rlmAccountAssetPortfolio.js` (`@salesforce/resourceUrl/ChartJs4`).

### Step 2: Set up the project
```bash
mkdir -p asset-portfolio/force-app/main/default/{lwc/rlmAccountAssetPortfolio,classes,staticresources} && cd asset-portfolio
cp <recipe>/sfdx-project.json <recipe>/package.xml .
cp <recipe>/rlmAccountAssetPortfolio.* force-app/main/default/lwc/rlmAccountAssetPortfolio/
cp <recipe>/RLM_AccountAssetPortfolioService*.cls* force-app/main/default/classes/
cp <recipe>/ChartJs.js <recipe>/ChartJs.resource-meta.xml force-app/main/default/staticresources/
```

### Step 3: Validate, then deploy
```bash
sf project deploy validate --target-org {{ORG_ALIAS}} --manifest package.xml --test-level RunSpecifiedTests --tests RLM_AccountAssetPortfolioServiceTest
sf project deploy start    --target-org {{ORG_ALIAS}} --manifest package.xml --test-level RunSpecifiedTests --tests RLM_AccountAssetPortfolioServiceTest
```
The manifest deploys the static resource, Apex and LWC together; the platform resolves the order.

### Step 4: Add the chart to the Account page
**Option A: Lightning App Builder (simplest)**
1. Open any account, then Setup gear › **Edit Page**.
2. Click the **Assets** tab inside the Tabs component (add a tab if needed).
3. Drag **Account Asset Portfolio Timeline** (under Custom) to the top of the tab, then **Save**. Activate the page if prompted.

**Option B: metadata**
```bash
sf project retrieve start --target-org {{ORG_ALIAS}} --metadata FlexiPage:{{ACCOUNT_FLEXIPAGE}}
```
1. In the page XML, find the Tabs component's tab whose title is `Standard.Tab.assets`, and note its `body` value (the facet name).
2. Paste the `<itemInstances>` block from `flexipage-snippet.xml` first inside that facet's `<flexiPageRegions>`.
3. Deploy the page:
   ```bash
   sf project deploy start --target-org {{ORG_ALIAS}} --source-dir force-app/main/default/flexipages/{{ACCOUNT_FLEXIPAGE}}.flexipage-meta.xml
   ```

Retrieve the page fresh right before editing. Deploying a stale copy overwrites other people's changes.

### Step 5: Access for non-admin users
Users need access to the Apex class and read access to Asset and Asset State Period (the class runs `with sharing`). Add the class to an existing permission set:
```xml
<classAccesses>
    <apexClass>RLM_AccountAssetPortfolioService</apexClass>
    <enabled>true</enabled>
</classAccesses>
```
Alternatively: Setup › Permission Sets › {{PERMSET}} › Apex Class Access › add `RLM_AccountAssetPortfolioService`.

## Verification
1. Open an account returned by the Step 1 data query and go to the **Assets** tab.
2. Check that:
   - **Total Current MRR** and **Active Assets** show;
   - the chart draws one stepped line per asset;
   - the **Today** marker is in the middle of the window;
   - switching Metric to **Quantity** and View to **Bar** redraws the chart;
   - typing a product name in the filter narrows the series.
3. **Cross-check Total Current MRR** with this query:
   ```bash
   sf data query --target-org {{ORG_ALIAS}} -q "SELECT SUM(Mrr) FROM AssetStatePeriod WHERE Asset.AccountId = '<ACCOUNT_ID>' AND StartDate <= TODAY AND (EndDate >= TODAY OR EndDate = null)"
   ```
   Small differences can occur around midnight, because the component uses the browser's local date.

In the source org, Harborview Financial Group showed 11 assets with Total Current MRR of USD 8,946.67. The cross-check query returned exactly 8,946.67. Ramp steps and co-termed adds appeared as steps at Dec 2027.

## Troubleshooting

### Issue: The card shows "Unable to load asset data. Please refresh the page."
The Apex call failed. Usually the user lacks Apex class access (Step 5) or read access to Asset or Asset State Period. Check the browser console for the logged error.

### Issue: The card renders but the chart area is empty
- **No asset state periods:** the account has no assets with state periods (assets not created through orders).
- **Outside the window:** all periods fall outside the 25-month window (12 months back to 12 forward).
- **Chart.js didn't load:** look in the console for `[Portfolio] Chart.js load error`. The static resource name must be `ChartJs`, or match the renamed import. It must be a Chart.js 3+ UMD build that defines `window.Chart`.

### Issue: The component isn't listed in App Builder
It only appears on **Account** record pages. Check that the LWC deployed and that `isExposed` is true in its meta file.

### Issue: Deploy fails with "Invalid api version"
Lower `apiVersion` in the meta files and `sourceApiVersion` (see Prerequisites).

### Issue: The test fails on insert in the target org
The test inserts an Account, two Assets and AssetStatePeriods (with Amount set, which the source org required). If the target org has validation rules or required fields on these objects, adjust the test setup.

## Review notes (source org, 15 Dec 2026)
The component works as designed. Points to know when demoing or extending it:

| # | Behavior | Impact or option |
|---|---|---|
| 1 | Currency is fixed: the KPI says "USD" and the axis and tooltips use "$". | Fine for USD orgs. For other currencies, change the labels in `rlmAccountAssetPortfolio.js`. |
| 2 | After an asset's last state period ends, the line carries its last value forward instead of dropping to 0. | Expired or cancelled assets still appear flat to the right of their end date. Optionally emit a zero point at `endDate` in `buildChartData`. |
| 3 | **Active Assets** counts assets that have any state period, not only those active today. | Rename the label, or apply the same "covers today" test used for Total Current MRR. |
| 4 | The Apex queries have no LIMIT. | Fine for typical accounts. Very large accounts (thousands of state periods) could approach heap or view-state limits. |
| 5 | The data call is cacheable, so the chart updates after a page refresh, not live. | Expected in Lightning. Refresh the page after creating an order or amendment. |
| 6 | The palette has 8 colours that repeat. | Accounts with more than 8 assets reuse colours; the legend and filter help. |

## Rollback
1. Remove the component from the Account page (App Builder › delete › Save), or redeploy the page without the snippet.
2. Deploy a destructive change for `LightningComponentBundle:rlmAccountAssetPortfolio`, `ApexClass:RLM_AccountAssetPortfolioServiceTest`, `ApexClass:RLM_AccountAssetPortfolioService` and, if you added it, `StaticResource:ChartJs`.

## Related recipes
- **RC-31 Quoting · Ramp Lines Builder:** ramped quotes create the yearly state periods this chart steps through.
- **RC-61 and RC-62 Lifecycle:** renewals and amendments add state periods that appear as steps.
- **RC-80 Analytics · Revenue Dashboards:** account- and portfolio-level ARR movement, ACV and usage dashboards.
- **RC-81 Analytics · ARR & SKU Insights:** ARR bridge and SKU reports (a separate recipe that formerly shared this number).
- **RC-60 Lifecycle · Close Won, Contract & Create Order:** creates the orders, and so the assets, this chart shows.

## Review (Dec 15, 2026)
- Validate-only deploy to a second test org (the source org) **succeeded**. The service tests **pass, with 100% coverage**.
- **ChartJs** static resource: the source org already has an identical one (Chart.js 4.5.1, 208,522 bytes); Step 1's check covers it.
- No clash with RC-80, RC-81 or RC-82: none of them ships a ChartJs resource or uses these names.
- The QuantumBit Account page is `RLM_Account_Record_Page`. RC-02 doesn't touch the Account record page, so placing the component doesn't conflict with its page tidy.

## Version history
- **v1.1 (Dec 15, 2026):** renumbered RC-83 and made #Standard in RC-00; review notes.
- **v1.0 (Dec 15, 2026):** first published as RC-81.

