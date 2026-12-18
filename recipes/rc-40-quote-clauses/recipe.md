# Quote Clauses Setup and Workflow (Revenue Cloud)

## Overview
Builds a quote clause library in a Revenue Cloud (RCA / Revenue Lifecycle Management) org and automates which clauses land on each quote. You end up with:
- a clause category and a clause set;
- a set of active, terms-eligible clauses;
- two quote checkboxes the rep can tick;
- an invocable Apex class that holds the clause rules;
- two record-triggered flows that run it whenever a quote is created, its terms change, or a services line is added.

Optionally, the quote document's data mappers print the quote's clauses under a "Special Terms" section. That step is documented only and not built automatically.

Worked example (customer demo, Nov 2026). Full text is in `clause-library.example.json`.

| Clause | Added to the quote when |
|---|---|
| Data Security and Protection | Always |
| Limitation of Liability | Quote checkbox `{{LIMITATION_FIELD}}` is checked |
| Automatic Renewal | Quote checkbox `{{AUTORENEW_FIELD}}` is checked |
| Professional Services | Any quote line whose product Family is `Services` or `Expert Services` |
| Payment Terms (Net 30) | `{{PAYMENT_TERMS_FIELD}}` = Net 30 |
| Payment Terms – Net 45 | `{{PAYMENT_TERMS_FIELD}}` = Net 45 |

Rules the automation follows:
- It never adds a clause that is already on the quote.
- It keeps clauses a rep added by hand.
- It only removes the Net 30 or Net 45 clause, and only one that it added itself (`Reason = 'Auto-added by {{PREFIX}} clause rules'`), after the payment terms change.

## Prerequisites

### Required Connections
- **Salesforce org** (salesforce-core connection) with System Administrator access. Revenue Cloud must be enabled, with Quote Terms / Document Clauses available: the `DocumentClauseSet`, `DocumentClause` and `QuoteClause` objects exist. Alias below: `{{ORG_ALIAS}}`; always pass it literally, because shell variables for the alias are rejected.

### Other Requirements
- **Payment terms field:** a picklist on Quote. The example uses `RLM_Payment_Terms__c` with values Net 30, Net 45, Net 60 and Net 90. If the org has none, create one before Step 3, or drop the payment-terms rules.
- **API version 68.0 or later** for the Apex and flows. QuoteClause isn't available to Apex on lower versions.
- **Production org deploys** need `--test-level RunSpecifiedTests` with 75% or more coverage.
- **Values to collect** (or reuse the worked example):
  - `{{PREFIX}}`, a short code such as `AX`;
  - category label and developer name;
  - clause set name;
  - the clause list (name, description, text, rule);
  - quote checkbox API names;
  - the users who get the permission set.
- **Tooling:** use the metadata skill for deploy patterns, and the salesforce-browser skill only for the optional UI checks and the document-template step.

Supporting files in this recipe:

| File | Purpose |
|---|---|
| `clause-library.example.json` | Worked example: category, set, clause defaults, the 6 clauses with text and rules, quote fields |
| `QC_Commercial_Terms.clauseCatgConfiguration-meta.xml` | Clause category metadata (no `<language>` element) |
| `Quote.Include_Limitation_Clause__c.field-meta.xml`, `Quote.Auto_Renewal_Clause__c.field-meta.xml` | The two quote checkboxes |
| `QC_Quote_Terms.permissionset-meta.xml` | Field access to the two checkboxes |
| `QC_SyncQuoteClauses.cls` (+ meta) | Invocable clause rules (fail-safe, idempotent) |
| `QC_SyncQuoteClausesTest.cls` (+ meta) | 4 tests, 98% coverage in the source org |
| `QC_Quote_Clauses_On_Quote_Save.flow-meta.xml` | After-save Quote flow with an entry formula |
| `QC_Quote_Clauses_On_Services_Line.flow-meta.xml` | After-create QuoteLineItem flow |

Rename the `QC_` prefix in file names, API names and labels to `{{PREFIX}}_` consistently before deploying, and edit the clause names and rules in the Apex class to match the clause list.

## Steps

### Step 0: Check the org and record the before state
Run these checks:
```bash
sf data query --target-org {{ORG_ALIAS}} -q "SELECT COUNT() FROM DocumentClauseSet"
sf data query --target-org {{ORG_ALIAS}} -q "SELECT Id, Name, Status FROM DocumentClauseSet WHERE Name = '{{CLAUSE_SET_NAME}}'"
sf data query --target-org {{ORG_ALIAS}} -q "SELECT Id, MasterLabel, DeveloperName FROM ClauseCatgConfiguration" --use-tooling-api
sf sobject describe --sobject Quote --target-org {{ORG_ALIAS}} --json   # confirm {{PAYMENT_TERMS_FIELD}} exists and its picklist values
sf data query --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName, ProcessType FROM FlowDefinitionView WHERE TriggerObjectOrEventLabel IN ('Quote','Quote Line Item') AND IsActive = true"
```
- If a clause set with the same purpose already exists, stop and ask the user whether to extend it.
- Save the record counts and the list of existing Quote and QuoteLineItem flows to a backup folder with a README. The build only adds records and metadata.

### Step 1: Deploy the clause category (metadata only)
Clause categories can't be inserted as records. They're `ClauseCatgConfiguration` metadata, and the deploy adds a value to the clause set **Category** picklist.
```xml
<?xml version="1.0" encoding="UTF-8"?>
<ClauseCatgConfiguration xmlns="http://soap.sforce.com/2006/04/metadata">
    <masterLabel>{{CATEGORY_LABEL}}</masterLabel>
    <usageType>ContractClauseCategory</usageType>
    <description>{{CATEGORY_DESCRIPTION}}</description>
</ClauseCatgConfiguration>
```
Save it as `force-app/main/default/clauseCatgConfigurations/{{CATEGORY_DEV_NAME}}.clauseCatgConfiguration-meta.xml`. **Do not add a `<language>` element**; the deploy fails with it.
```bash
sf project deploy start --source-dir force-app/main/default/clauseCatgConfigurations --target-org {{ORG_ALIAS}} --wait 20
sf data query --target-org {{ORG_ALIAS}} -q "SELECT Id, MasterLabel FROM ClauseCatgConfiguration WHERE DeveloperName = '{{CATEGORY_DEV_NAME}}'" --use-tooling-api
# record the Id -> {{CATEGORY_ID}} (prefix 0zM). DocumentClauseSet.Category takes the 15-CHARACTER form of this Id:
# the 18-character Id is rejected as a bad picklist value (customer run, Dec 2026).
```

### Step 2: Create the clause set and clauses (Draft, then Active)
Write the values **straight into the clause text**, e.g. "within 30 days". Do not create merge tokens (`DocumentClauseContentToken`): clauses with content tokens are **not eligible for quote terms** (`IsEligibleForTerms = false`) and can't be added to quotes. Save this as `build/02_clauses.apex`, fill the SPEC from the clause list, and run it.
```apex
// ===== SPEC =====
String CATEGORY = '{{CATEGORY_ID}}'.left(15);              // 15-char Id only; 18-char is rejected
String SET_NAME = '{{CLAUSE_SET_NAME}}';
Date VALID_FROM = Date.newInstance(2026, 1, 1);           // on or before the earliest quote you will test
// name => {description, content}
Map<String, List<String>> spec = new Map<String, List<String>>{
    '{{CLAUSE_NAME_1}}' => new List<String>{'{{CLAUSE_DESCRIPTION_1}}', '{{CLAUSE_TEXT_1}}'}
};
// ===== END SPEC =====
List<DocumentClauseSet> sets = [SELECT Id, Status FROM DocumentClauseSet WHERE Name = :SET_NAME LIMIT 1];
DocumentClauseSet cs = sets.isEmpty() ? new DocumentClauseSet(Name = SET_NAME, Category = CATEGORY, DefaultLanguage = 'en_US') : sets[0];
if (cs.Id == null) insert cs;

Map<String, DocumentClause> existing = new Map<String, DocumentClause>();
for (DocumentClause d : [SELECT Id, Name, Status FROM DocumentClause WHERE DocumentClauseSetId = :cs.Id]) existing.put(d.Name, d);
List<DocumentClause> toInsert = new List<DocumentClause>();
for (String nm : spec.keySet()) {
    if (existing.containsKey(nm)) continue;
    toInsert.add(new DocumentClause(Name = nm, DocumentClauseSetId = cs.Id, Description = spec.get(nm)[0], Content = spec.get(nm)[1],
        Language = 'en_US', Status = 'Draft', Format = 'Non_Formatted', Version = 1, ValidStartDate = VALID_FROM, IsAlternateClause = false));
}
insert toInsert;                                           // must be Draft; inserting as Active is rejected
System.debug('TXDONE set=' + cs.Id + ' created=' + toInsert.size());
```
Then activate the clauses in a **separate run**. Activating in the same transaction as the insert fails with "can only edit a clause set with the Draft status". Save this as `build/02b_activate.apex`:
```apex
String SET_NAME = '{{CLAUSE_SET_NAME}}';
List<DocumentClause> toActivate = new List<DocumentClause>();
for (DocumentClause d : [SELECT Id FROM DocumentClause WHERE DocumentClauseSet.Name = :SET_NAME AND Status = 'Draft'])
    toActivate.add(new DocumentClause(Id = d.Id, Status = 'Active'));
update toActivate;
System.debug('TXDONE activated=' + toActivate.size());
```
```bash
sf apex run --target-org {{ORG_ALIAS}} -f build/02_clauses.apex --json
sf apex run --target-org {{ORG_ALIAS}} -f build/02b_activate.apex --json
```
`DocumentClauseSet.Status` **isn't writable**. A new set starts as Draft and becomes Active by itself once its clauses are activated, so don't try to update it.

Check the result:
```bash
sf data query --target-org {{ORG_ALIAS}} -q "SELECT Name, Status, Version, IsEligibleForTerms FROM DocumentClause WHERE DocumentClauseSet.Name = '{{CLAUSE_SET_NAME}}' ORDER BY Name"
# every row: Status Active, IsEligibleForTerms true
```

### Step 3: Add the quote checkboxes, permission set and page placement
1. Copy the two field files to `force-app/main/default/objects/Quote/fields/` as `{{LIMITATION_FIELD}}.field-meta.xml` and `{{AUTORENEW_FIELD}}.field-meta.xml`, with labels "Include Limitation Clause" and "Auto Renewal Clause". Both are Checkbox, default false.
2. Copy the permission set as `force-app/main/default/permissionsets/{{PREFIX}}_Quote_Terms.permissionset-meta.xml`, with read and edit on both fields.
3. Deploy, then assign the permission set to every user who quotes or approves:
```bash
sf project deploy start --source-dir force-app/main/default/objects/Quote/fields --source-dir force-app/main/default/permissionsets --target-org {{ORG_ALIAS}} --wait 20
sf org assign permset --name {{PREFIX}}_Quote_Terms --target-org {{ORG_ALIAS}} --on-behalf-of {{USERNAME_1}} --on-behalf-of {{USERNAME_2}}
```
4. Add both fields to the quote record page, the Lightning page used by the quote app (the example used `RLM_Quote_Record_Page`), and to the Quote page layout:
   1. Retrieve both.
   2. Back them up.
   3. Add the two fields next to the payment terms field.
   4. Redeploy.

   Never overwrite a page someone else changed since your retrieve.

### Step 4: Deploy the clause rules (Apex)
Flow can't read or write `QuoteClause`, so the rules live in an invocable Apex class that the flows call. Copy `QC_SyncQuoteClauses.cls` and its test, then rename them to `{{PREFIX}}_SyncQuoteClauses`. Edit only:
- the clause-name constants (`SEC`, `LOL`, `AR`, `PS`, `N30`, `N45`), which must match the clause names exactly, en dash included;
- the `wanted` rules in `sync()`;
- the checkbox and payment-terms field API names;
- `AUTO_REASON`.

Keep these parts unchanged:
- the `try/catch` in `syncFromFlow`, so a clause problem never blocks a quote save, approval or pricing;
- the product Family lookup, which reads `Product2.Family` in Apex. Don't filter the formula field `RLM_Product_Family__c` in SOQL; that throws "Variable does not exist: tmpVar1" when run from a flow and fails every quote save;
- the duplicate check and the "only remove what we added" rule.

The test class uses `SeeAllData=true` because clauses can't be created in a test context. Deploy after Step 2, so the active clauses exist when the tests run:
```bash
sf project deploy start --source-dir force-app/main/default/classes --target-org {{ORG_ALIAS}} --test-level RunSpecifiedTests --tests {{PREFIX}}_SyncQuoteClausesTest --wait 30
# expect 4/4 passing; coverage >= 75% (98% in the source org)
```

### Step 5: Deploy the two flows
1. Rename both flows to the prefix and set `<actionName>` to the class name from Step 4.
2. Keep `<status>Active</status>`.
3. Keep the trigger settings:
   - **On Quote Save:** object `Quote`, `RecordAfterSave`, `CreateAndUpdate`. Entry formula `OR(ISNEW(), ISCHANGED({!$Record.{{PAYMENT_TERMS_FIELD}}}), ISCHANGED({!$Record.{{LIMITATION_FIELD}}}), ISCHANGED({!$Record.{{AUTORENEW_FIELD}}}))`, so the flow doesn't run on every quote edit. It passes `$Record.Id` to the Apex action.
   - **On Services Line:** object `QuoteLineItem`, `RecordAfterSave`, `Create`. It passes `$Record.QuoteId`.
```bash
sf project deploy start --source-dir force-app/main/default/flows --target-org {{ORG_ALIAS}} --wait 20
sf data query --target-org {{ORG_ALIAS}} -q "SELECT Definition.DeveloperName, VersionNumber, Status FROM Flow WHERE Definition.DeveloperName LIKE '{{PREFIX}}_Quote_Clauses%'" --use-tooling-api
```
Every later change goes into a **new flow version**; back up the active version first.

### Step 6 (optional, document only): Print the clauses on the quote document
Don't automate this step; the template file is usually owned and uploaded by the presenter. To show quote clauses in a generated quote document:
1. Open the quote document's **Extract** data mapper. Add an extract step for `QuoteClause` where `QuoteId` = the quote Id.
2. Map `Name` → `Clause:ClauseName` and `ClauseContent` → `Clause:ClauseContent`.
3. Add the same two paths to the **Transform** mapper as pass-throughs.
4. In the Word template, add a "Special Terms" repeating section over `Clause` that prints `ClauseName` (as a heading) and `ClauseContent`.
5. Activate the mappers and a new template version, then generate a test document from a quote with clauses.

Rules learned:
- Data mapper names **can't contain underscores**.
- Redeploying a mapper creates "Copy" backups and a new template version, which starts as Draft.
- Never rename a mapper node that an existing uploaded template already uses (e.g. `Clause`); the template's tags stop resolving.

### Step 7: Add or change clauses later
- Active clauses can't be edited, and a clause already used on quotes can't go back to Draft. New wording means a new clause, or a new version created as Draft and then activated.
- To add a clause to an existing **Active** set:
  1. Set the set to Draft.
  2. Insert the clause as Draft.
  3. Activate the clause.
  4. Set the set back to Active.

  Clauses are only activated while their set is Draft.
- Add the new clause name to the Apex constants and rules, deploy with tests, and leave the flows unchanged.

## Verification
1. **Library:** the Step 2 query returns every clause as Active, v1, `IsEligibleForTerms = true`. Confirm no tokens remain:
   ```bash
   sf data query --target-org {{ORG_ALIAS}} -q "SELECT COUNT() FROM DocumentClauseContentToken WHERE DocumentClause.DocumentClauseSet.Name = '{{CLAUSE_SET_NAME}}'"   # 0
   ```
2. **Automation on a test quote.** Create a Draft quote on a test opportunity with payment terms Net 30, then check:
   ```bash
   sf data query --target-org {{ORG_ALIAS}} -q "SELECT Name, Reason FROM QuoteClause WHERE QuoteId = '{{TEST_QUOTE_ID}}' ORDER BY Name"
   ```
   - On create: Data Security and Protection and Payment Terms.
   - Check both checkboxes: Limitation of Liability and Automatic Renewal are added.
   - Change payment terms to Net 45: the Net 45 clause is added and the auto-added Net 30 clause is removed.
   - Add a line whose product Family is Services: Professional Services is added.
   - Save again with nothing changed: no duplicates.
3. **Hand-added clauses survive.** Add a clause manually from the quote's Quote Terms, change the payment terms, and confirm the hand-added clause is still there.
4. **Fail-safe.** Save the quote through its whole lifecycle (Draft → Approved → Draft). Every save succeeds, and the approval and pricing flows aren't blocked.
5. **Tests:** `sf apex run test --target-org {{ORG_ALIAS}} --tests {{PREFIX}}_SyncQuoteClausesTest --wait 10` returns 4/4 passing.

## Troubleshooting

### Issue: Clause category deploy fails, or the category record can't be inserted
**Cause:** `ClauseCatgConfiguration` is metadata only, and it rejects a `<language>` element.
**Fix:** Deploy the XML from Step 1 without `<language>`. Use the Id returned by the tooling query as `DocumentClauseSet.Category`.

### Issue: Inserting a clause with Status = Active is rejected
**Fix:** Insert it as Draft, then update it to Active in a second DML (Step 2).

### Issue: A clause can't be added to quotes, or doesn't appear in Quote Terms (`IsEligibleForTerms = false`)
**Cause:** The clause has merge tokens (`DocumentClauseContentToken`).
**Fix:** Delete the tokens **one record at a time**; deleting them in a bulk script hit an internal server error. Then rewrite the text with the literal values. Check `IsEligibleForTerms = true`.

### Issue: "Variable does not exist: tmpVar1" / CANNOT_EXECUTE_FLOW_TRIGGER on every quote save, which also stops approvals
**Cause:** The Apex filtered the formula field `RLM_Product_Family__c` together with a bind variable in SOQL. Run from a flow, that fails.
**Fix:** Read `Product2.Family` and evaluate it in Apex, as in the supplied class. Keep the `try/catch` in the invocable so a clause failure is logged and never blocks the save.

### Issue: Duplicate clauses on the quote
**Fix:** The class checks existing `QuoteClause.DocumentClauseId` before inserting. Don't add a second flow or process that also creates clauses.

### Issue: The payment-terms clause isn't swapped when the terms change
**Cause:** The old clause wasn't added by the automation (a different `Reason`), so it's treated as hand-added and kept on purpose.
**Fix:** Remove it manually in Quote Terms, or keep `AUTO_REASON` consistent across versions.

### Issue: Apex compile error on QuoteClause, or the deploy is rejected for coverage
**Fix:** Use API version 68.0 in the class meta files. In production, deploy with `RunSpecifiedTests` and the test class, after the clauses exist.

### Issue: The generated document shows no clauses, or tags break after a mapper change
**Fix:** See Step 6. Don't rename mapper nodes the uploaded template uses; activate a new template version after changing mappers.

## Notes
- **Product family on the line flow (customer run, Dec 2026):** some orgs have no `QuoteLineItem.RLM_Product_Family__c` formula field. Before deploying `{{PREFIX}}_Quote_Clauses_On_Services_Line`, check with `sf sobject describe -s QuoteLineItem`. If the field is missing, change the flow's two entry conditions from `$Record.RLM_Product_Family__c` to `$Record.Product2.Family`.
- **Printing on the quote document:** a quote document whose extract maps `QuoteClause` (Name, ClauseContent) prints the clauses with no template change. The RLM Quote Document Template: Clone, Rebrand & Test recipe's `Clause` section does this under "SPECIAL TERMS". Existing quotes pick up clauses the next time a driving field (payment terms or the clause checkboxes) changes.
- **Rollback, in this order:**
  1. Deactivate the two flows.
  2. Delete the Apex class and test.
  3. Delete the auto-added `QuoteClause` records if wanted (filter on `Reason`).
  4. Delete the clauses (only possible if they're unused), then the clause set.
  5. Remove the category metadata.
  6. Remove the permission set and the two fields.
- **Related approvals.** In the source org, the Smart Approval process routes a quote to Legal when either clause checkbox is checked. Only the checkbox triggers Legal; a clause added by hand without the checkbox doesn't.
- **Language.** Keep clause text in plain sentences and put the variable parts (days, months, hours) in the text itself. That makes clauses easy to review and keeps them terms-eligible.
- **Source build.** customer demo org, November 2026. 6 clauses; 179 auto-added quote clauses at the time of capture; flows *QC Quote Clauses - On Quote Save* (v2) and *QC Quote Clauses - On Services Line* (v1).
