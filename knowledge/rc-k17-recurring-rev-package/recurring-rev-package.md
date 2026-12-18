# Recurring Revenue Package (ARR, TCV and Multi-Year Revenue on a Quote)

Reference for MeshMesh. Describes the recurring-rev-package Salesforce DX project: what it does, its components, how it is set up, and what is still missing.
Source: a private project (README, tooling and metadata). Field prefix: RRV_. Deployed to a fresh test org on API 68.0 on 2026-11-09 as step 6 of the build pack.

## Purpose

From a Revenue Cloud Quote, a user clicks the Run ARR Calcs quick action. A flow reads the quote lines and writes ARR, TCV, year-by-year revenue and one-time revenue back to custom currency fields on the quote.
The logic is all Flow. There is no Apex.

## User flow

1. The user opens a Quote record page that shows the Run ARR Calcs quick action.
2. The quick action starts the screen flow RRV_Run_ARR_Calcs.
3. The screen flow calls the autolaunched subflow RRV_Calculate_Quote_ARR with the quote id.
4. The subflow reads the quote's line items, calculates the values, and updates the quote.
5. The screen flow shows a confirmation.

Nothing runs automatically. The values go stale if lines change, until someone runs the action again.

## Components

### Flows
- RRV_Run_ARR_Calcs (screen flow): the quick action entry point. Calls the subflow and shows a confirmation.
- RRV_Calculate_Quote_ARR (autolaunched): the calculation. In order:
  - Loop 0 finds the earliest line StartDate and stores it as varQuoteStart.
  - Loop 1 classifies lines as New, Renewed, Upsell or Churn and adds up TCV.
  - Loop 2 puts lines into the Year 1, 2 and 3 windows.
  - A formula (frmAvgARR) averages the year buckets.
  - A query on lines with no BillingFrequency adds up non-recurring revenue.
  - A query on lines whose RLM_Product_Family__c contains "Services" feeds the services subtotal.
  - One update writes everything to the Quote.

### Custom fields on Quote (all Currency, precision 18, scale 2)
- RRV_Total_ARR__c: weighted-average ARR across the non-zero year buckets.
- RRV_New_ARR__c: lines where StartQuantity is null or 0.
- RRV_Renewed_ARR__c: lines where Quantity equals StartQuantity and StartQuantity is above 0.
- RRV_Upsell_Amount__c: (Quantity - StartQuantity) x annualized unit price, where Quantity is above StartQuantity.
- RRV_Churn_Amount__c: (StartQuantity - Quantity) x annualized unit price, where Quantity is below StartQuantity.
- RRV_Total_Contract_Value__c: sum of NetTotalPrice across recurring lines.
- RRV_Year1_ARR__c, RRV_Year2_ARR__c, RRV_Year3_ARR__c: ARR from lines overlapping months 1-12, 13-24 and 25-36 from the quote start.
- RRV_NonRecurring_Rev__c: sum of NetTotalPrice for one-time lines (null BillingFrequency).

### Quick action
Quote.RRV_Run_ARR_Calcs: type Flow, label "Run ARR Calcs", points at the RRV_Run_ARR_Calcs flow. No feed item is created.

### Profile
Admin.profile-meta.xml: field permissions for the RRV fields. This is a profile deploy, so it changes the Admin profile in the target org.

## Calculation rules

Annualization multiplier by BillingFrequency: Monthly 12, Quarterly 4, SemiAnnual 2, Annual 1 (also the default).
Line ARR = NetUnitPrice x Quantity x multiplier.

Classification:
- New: StartQuantity null or 0.
- Renewed: Quantity = StartQuantity and StartQuantity > 0.
- Upsell: Quantity > StartQuantity and StartQuantity > 0.
- Churn: Quantity < StartQuantity (the fall-through case).

Year windows run from varQuoteStart: Year 1 to 12 months, Year 2 to 24, Year 3 to 36. A line counts in a year if StartDate is before the window end and EndDate is after the window start.
Total ARR = (Y1 + Y2 + Y3) / number of non-zero year buckets. A one-year deal reports Year 1 as Total ARR. A three-year deal reports the average.

## Inputs and outputs

- Inputs: the Quote id, and the quote's QuoteLineItem records (BillingFrequency, StartQuantity, Quantity, NetUnitPrice, NetTotalPrice, StartDate, EndDate, RLM_Product_Family__c).
- Outputs: the 10 RRV currency fields and Quote.RRV_Services_Subtotal__c, updated on the quote.

## Setup order of operations

1. Make sure QuoteLineItem.RLM_Product_Family__c exists. It is a text field used in a Contains "Services" filter. No definition for it is checked in anywhere in the workspace. It was created for the 2026-11-09 deploy as a formula, TEXT(Product2.Family), matching how field-demo-project documents it.
2. Make sure Quote.RRV_Services_Subtotal__c exists. The flow writes to it. It is defined in a line-editor project, not here. It was deployed from that definition on 2026-11-09.
3. Deploy the package: `./scripts/deploy-all.sh <target-org> --only recurring-rev-package --skip-setup` from the build pack, or `sf project deploy start --source-dir force-app` from the nested project folder.
4. Add the RRV_Run_ARR_Calcs quick action to the Quote page layout or Lightning record page by hand. The project deploys no layout or flexipage.

The deploy is all or nothing. If either field in steps 1 and 2 is missing, the flows fail with "field integrity exception" and none of the other components are created. RRV_Run_ARR_Calcs then also fails, with a message that its subflow does not exist.

## Dependencies

- A Revenue Cloud org with Quote and QuoteLineItem, including BillingFrequency, StartQuantity and NetUnitPrice.
- QuoteLineItem.RLM_Product_Family__c (not in source control).
- Quote.RRV_Services_Subtotal__c (from a line-editor project).
- Related work: a line-editor project deploys after this package. Its flows read RRV_Total_ARR__c, RRV_NonRecurring_Rev__c and RRV_Total_Contract_Value__c.
- No Apex, external services, named credentials or permission sets.
- Target only sandbox, scratch or Developer Edition orgs. The README says never to deploy to production.

## Status and history

- Earlier sessions (per the project README): built and verified on the source org; deployed to another demo org as a dependency of a line-editor project, where the missing RLM_Product_Family__c blocked the first deploy.
- 2026-11-09: deployed to a fresh test org (a fresh org) through the build pack. The first attempt failed on a stale path in build-manifest.json, now fixed. The second failed on the missing RLM_Product_Family__c. After that field and RRV_Services_Subtotal__c were deployed, the package deployed cleanly: 10 fields, 2 flows, 1 quick action, 1 profile change.

## Known gaps and open items

- RLM_Product_Family__c has no .field-meta.xml in source control, so each fresh org needs it created by hand or the deploy fails. Same for RRV_Services_Subtotal__c, which lives in another project.
- The quick action is not placed on any page layout by the package.
- Only the Admin profile gets field permissions. Other users need a permission set, and none ships here.
- The flow runs on demand only. Nothing recalculates when lines change.
- The flow's own Services Subtotal and the field RRV_Services_Subtotal__c belong to different projects, so this package cannot be deployed standalone to an org that lacks that field.
- Net line values come from NetUnitPrice and NetTotalPrice, so results depend on pricing having run on the quote.

## Sources

The project README, the two flow files, the Quote field files, the quick action file and the profile in the source project, plus a line-editor project's README for the dependency notes. The deploy results are from the 2026-11-09 run against a fresh test org.

## Not verified here

The calculation was not run. The flows deployed, but nobody has clicked Run ARR Calcs on a quote in a fresh test org and checked the numbers. The calculation rules above come from the project README and a read of the field descriptions, not from reading every flow element.
RLM_Product_Family__c as a formula is an assumption taken from other projects' notes. The field in the org may have been created differently by hand.
