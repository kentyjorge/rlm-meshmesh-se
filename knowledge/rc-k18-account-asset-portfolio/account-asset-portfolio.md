# Account Asset Portfolio (Account-Level Asset Timeline on a Revenue Cloud Account)

Reference for MeshMesh. Describes the alm-account-project Salesforce DX project: what it does, its components, how it is set up, and what is still missing.
Source: a private project, built in a QuantumBit demo org. API version 67.0.

## Purpose

The standard Managed Asset Viewer in Revenue Cloud charts one asset at a time, from its AssetStatePeriod records.
This project adds one chart on the Account record page that shows the account's whole asset portfolio over time, built from every asset's AssetStatePeriod records.
It is part of Customer Asset Lifecycle Management (CALM) work in Transaction Management.

The chart component is adopted from the community project aaronlong78/RLM_AssetPortfolio_LWC. It replaced an earlier custom SVG component (almAccountMrrChart), which has been deleted from the source org and from the local files.

## User flow

1. The user opens an Account record page that has the Account Asset Portfolio Timeline component. On the source org this is the RLM Account Record Page.
2. The component calls the Apex method with the account id and loads the Chart.js library from a static resource.
3. The chart shows one stepped line per asset, for the trailing 12 months and the next 12 months, with a dashed Today line.
4. The user can switch between Line and stacked Bar, switch the metric between MRR and Quantity, and filter assets by name.
5. The summary tiles show Total Current MRR and Active Assets.

## Components

### Apex
- RLM_AccountAssetPortfolioService (global with sharing).
  - getAccountAssetTimeline(accountId), @AuraEnabled(cacheable=true): returns a PortfolioResponse with two lists.
    - assets: id, name, productName (from Product2.Name), for every Asset on the account.
    - points: one per AssetStatePeriod with a start date: assetId, startDate and endDate as yyyy-MM-dd strings (endDate is null when the period is open-ended), quantity, mrr. Ordered by StartDate.
  - A null account id or an account with no assets returns an empty response.
  - Dates are formatted by hand (toIsoDate) rather than with format().
  - The queries use the default with-sharing behavior. They do not use WITH USER_MODE or stripInaccessible, so field-level security is not enforced by the class.
- RLM_AccountAssetPortfolioServiceTest: 3 tests. A populated timeline (2 assets, 4 points, one open-ended period, date format checks), an empty account, and a null account id. The fixture sets AssetStatePeriod.Amount because it is required on insert. The upstream project shipped no tests.

### Lightning Web Component: rlmAccountAssetPortfolio
- Master label "Account Asset Portfolio Timeline". Exposed on the Lightning record page for the Account object only.
- Takes recordId from the page and wires the Apex method to it.
- Loads Chart.js with loadScript from the ChartJs static resource.
- Controls: Line/Bar toggle, Metric picker (MRR or Quantity), asset name filter.
- Total Current MRR sums every period where StartDate is on or before today and EndDate is on or after today or null. Dates are compared as yyyy-MM-dd strings against a local today.
- The MRR/Quantity toggle exists because many periods on the source org have Mrr = 0 while Quantity is always set, so an MRR-only chart looks flat.
- The currency label is hardcoded as USD.

### Static resource: ChartJs
The bundled Chart.js library, about 204 KB.

### FlexiPage: RLM_Account_Record_Page
The Account record page from the source org, with rlmAccountAssetPortfolio placed on it. Deploying it overwrites that page in the target org, so use it with care outside the source org.

### Manifest
manifest/package.xml lists the two Apex classes, the LWC bundle, the ChartJs static resource and the flexipage, at version 67.0.

## Inputs and outputs

- Inputs: the Account id from the record page, and the account's Asset and AssetStatePeriod records.
- Outputs: a chart and two summary tiles on the Account page. It is read-only and writes nothing.

## Setup order of operations

1. Make sure Transaction Management is enabled in the org, and that AssetStatePeriod data exists. The RevenueLifecycleManagement AppUsageAssignment must exist for the asset lifecycle to generate it.
2. Deploy: `sf project deploy start --manifest manifest/package.xml --target-org <alias> --wait 15`
3. Run the tests: `sf apex run test --tests RLM_AccountAssetPortfolioServiceTest --target-org <alias> --result-format human --wait 10`
4. Grant users Apex class access to RLM_AccountAssetPortfolioService and read on Asset, AssetStatePeriod and Product2. No permission set ships with the project.
5. In an org other than the source org, skip the flexipage from the deploy and add the component to the Account record page in Lightning App Builder instead.

## Dependencies

- A Revenue Cloud org with Transaction Management, and the Asset and AssetStatePeriod objects (AssetStatePeriod is read-only, API v50+).
- Product2, for product names.
- The Chart.js static resource, which ships with the project.
- sf CLI v2. Optional dev tooling in the project: jest, eslint, prettier, husky.
- No flows, external services or named credentials.

## Status and history

- 2026-08-10, session 1: scaffolded; built a custom Apex controller and SVG chart; deployed to the source org.
- 2026-08-10, session 2: the custom chart looked flat because many periods have Mrr = 0, not because of a code defect. Switched to the community component, added a 3-test class, swapped it onto the Account page, and deleted the old component from the source org.
- 2026-08-10, session 3: added the Line/Bar toggle.
- 2026-08-10, session 4: fixed the window to 12 months back and 12 forward; removed the Total Current Quantity tile; rearranged the tiles.
- 2026-08-10, session 5: Total Current MRR now counts only periods active today. This added EndDate to the Apex response.
- Last recorded deploy: the source org, with 3 of 3 tests passing, per the project README.
- On the source org the data was 146 AssetStatePeriod records, about $122K total MRR, 96 with nonzero MRR. Windy City Recreation (56 periods) is the suggested test account.

## Known gaps and open items

- The chart has not been checked in a browser on an account with data. This is the project's own next step.
- No permission set ships. A user without Apex class access gets an error.
- The Apex class does not enforce field-level security.
- The currency label is hardcoded to USD.
- There is no Contract-level view. That is listed as an optional next step.
- The flexipage is a full copy of the the source org Account page, so deploying it elsewhere overwrites that org's page.
- The project is not part of the build pack's build-manifest.json.

## Sources

The project README, sfdx-project.json, manifest/package.xml, the Apex service and test class, the LWC meta file and the flexipage reference. For the LWC JavaScript, HTML and CSS I only searched for key lines (the wire, loadScript, the USD label, the getters), and did not read them in full.

## Not verified here

Nothing was run against an org. Behavior described here comes from the README and a read of the Apex code. The chart behavior (window, toggles, KPI math) is taken from the README's session notes, not from reading the whole component.
