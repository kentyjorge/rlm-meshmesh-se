# SOW Writer & SOW Document (Quote Statement of Work with AI)

## Overview
Installs the statement-of-work tooling built for the source Revenue Cloud demos:

- **SOW Document**: a "Statement of Work" tab on the Quote with 12 sections.
  - Narrative sections are rich text, each with AI drafting through Prompt Builder.
  - Generated sections are built from the quote lines: overview facts, scope by solution area using the product's SOW Scope, labor and rate cards, partner-delivered scope, managed services with tier SLAs, bill of materials and pricing summary.
  - Saving writes one SOW Section record per quote section and assembles `Quote.SOW_Body__c`. Export PDF files the PDF on the quote.
- **SOW Writer**: a single rich-text editor for `Quote.SOW_Body__c` with insertable templates, `[Label]` merge tokens, Save and Export PDF.
- **Field AI SOW**: an Einstein field-completion prompt on `Quote.SOW_Body__c` that writes a full detailed SOW from the quote header, Project Context and labor lines. A quote trigger compacts the saved HTML.
- **Configuration**: 26 SOW templates (Field set and Standard set), 8 merge tokens and 12 section definitions.

The source org verified the package on 2026-12-10: check-only deploy clean, 23/23 tests passing, coverage 82–100%.

### Files in this recipe
| File | Content |
|---|---|
| `sow-metadata-bundle.json` | All 87 source files (Apex, LWCs, trigger, objects/fields, custom metadata, prompt templates, permission set, tab, `package.xml`, `sfdx-project.json`), packed as `{path: content}`. Unpack in Step 2. |
| `sow-templates.json` | 26 `SOW_Template__c` records, in tree-import format |
| `sow-merge-fields.json` | 8 `SOW_Merge_Field__c` records, in tree-import format |

## Prerequisites

### Required Connections
- Salesforce org (salesforce-core connection) with System Administrator access. Alias below: `{{ORG_ALIAS}}`.

### Other Requirements
- Revenue Cloud quotes (Quote, QuoteLineItem; product catalogs and line attributes for the generated sections).
- **Einstein generative AI and Prompt Builder enabled.** Both prompt templates use the default OpenAI GPT-4o mini model. Without them, the metadata deploys, but AI Draft and the field completion return errors.
- Optional base Revenue Cloud quote fields, read only if present: `Quote.RLM_Payment_Terms__c`, `Quote.RLM_Prepared_By__c`, `Quote.RLM_TermMonths__c`. They are included in the bundle; drop them from the deploy if the target org already has them with different definitions.
- `python3` and the Salesforce CLI in the workspace.
- Use the **metadata** skill for deploy patterns and the **salesforce-browser** skill for the page-layout step.

## Steps

### Step 1: Pre-flight checks
```bash
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT Name FROM ApexClass WHERE Name IN ('SowWriterController','SowDocumentController','SowQuoteFacts','SowLaborHtml','SowLaborLines')"
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT Name, TableEnumOrId FROM ApexTrigger WHERE TableEnumOrId = 'Quote'"
sf sobject describe --sobject Quote --target-org {{ORG_ALIAS}} --json | python3 -I -c "import json,sys,re; [print(f['name'], f['type']) for f in json.load(sys.stdin)['result']['fields'] if re.search('SOW_Body__c|Project_Context__c|RLM_Payment_Terms__c|RLM_Prepared_By__c|RLM_TermMonths__c', f['name'])]"
sf org list metadata --metadata-type GenAiPromptTemplate --target-org {{ORG_ALIAS}} --json | python3 -I -c "import json,sys; [print(r['fullName']) for r in json.load(sys.stdin)['result'] if any(k in r['fullName'].lower() for k in ('sow','statement'))]"
```
Stop and ask the user if any of these already exist with different content: the classes, a Quote trigger that also edits `SOW_Body__c`, the fields, or the prompts. Deploying overwrites same-named components.

### Step 2: Unpack the metadata into a project folder
Copy `sow-metadata-bundle.json` from the recipe folder (e.g. `.refs/sow-writer-document-build/`) into a new empty working folder, then:
```bash
mkdir -p ~/sow-build && cd ~/sow-build
cp .refs/sow-writer-document-build/sow-metadata-bundle.json .
python3 -I -c "
import json,os
b=json.load(open('sow-metadata-bundle.json'))['files']
for p,c in b.items():
    os.makedirs(os.path.dirname(p) or '.', exist_ok=True)
    open(p,'w',encoding='utf-8').write(c)
print('unpacked',len(b),'files')"
find force-app -type f | wc -l   # expect 85
```

### Step 3: Validate, then deploy
```bash
sf project deploy start --dry-run --source-dir force-app --target-org {{ORG_ALIAS}} --test-level RunSpecifiedTests --tests SowWriterControllerTest --tests SowDocumentControllerTest --tests SowLaborHtmlTest --tests SowLaborLinesTest --wait 30
sf project deploy start --source-dir force-app --target-org {{ORG_ALIAS}} --test-level RunSpecifiedTests --tests SowWriterControllerTest --tests SowDocumentControllerTest --tests SowLaborHtmlTest --tests SowLaborLinesTest --wait 30
```
If the single deploy fails on dependency order, deploy in this sequence:
1. `force-app/main/default/objects`, then `customMetadata`.
2. `classes`, `triggers` and `lwc`.
3. `genAiPromptTemplates`.
4. `permissionsets` and `tabs`.

Confirm the results:
```bash
sf apex run test --target-org {{ORG_ALIAS}} --class-names SowWriterControllerTest --class-names SowDocumentControllerTest --class-names SowLaborHtmlTest --class-names SowLaborLinesTest --result-format human --wait 15
```
Expect 23 passing tests.

### Step 4: Grant access
```bash
sf org assign permset --name SOW_Writer --target-org {{ORG_ALIAS}}            # current user
# other demo users: add --on-behalf-of user@example.com
```
Users also need the standard Prompt Builder / Einstein generative AI user permission set to run AI Draft.

### Step 5: Load templates and merge fields
```bash
cp .refs/sow-writer-document-build/sow-templates.json .refs/sow-writer-document-build/sow-merge-fields.json .
sf data import tree --files sow-templates.json --target-org {{ORG_ALIAS}}
sf data import tree --files sow-merge-fields.json --target-org {{ORG_ALIAS}}
sf data query --target-org {{ORG_ALIAS}} -q "SELECT Template_Set__c, COUNT(Id) n FROM SOW_Template__c GROUP BY Template_Set__c"   # Field 12, Standard 14
```
Query first if re-running; importing twice creates duplicates. A merge token resolves `[Name]` in template text to the quote field path in `Quote_Field__c`. Relationship paths like `QuoteAccount.Name` are supported.

### Step 6: Add the "Statement of Work" tab to the Quote page
Use App Builder, with the salesforce-browser skill:
1. Open the Quote record page in use (`SELECT DeveloperName FROM FlexiPage WHERE EntityDefinitionId='Quote'`).
2. Add a tab named **Statement of Work** to the main tab set.
3. Drag the custom component **SOW Document** into it.
4. Save and activate.

Alternatively, retrieve the page, add a `flexipage:tab` (title "Statement of Work") whose body facet contains `<componentName>sowDocument</componentName>`, and redeploy.

Optional:
- **SOW Writer:** add **SOW Writer** to the page for the field-completion flow, e.g. in its own tab or with a visibility filter.
- **Field AI SOW:** in the target org, open Prompt Builder and confirm `Field_Statement_of_Work` is active. Reps use the Einstein sparkle on the Statement of Work field (edit mode) to generate the SOW.

### Step 7: Adapt to the new demo (if it is not the source demo)
The generated sections in `SowQuoteFacts.cls` use the source demo constants:
- `CATALOG_CODE = 'DEMO-CAT'`
- Line attribute codes `DEMO_SERVICE_TIER`, `DEMO_START_TIME`, `DEMO_TIME_ZONE`, `DEMO_DELIVERY_PARTNER`, `DEMO_DISTRIBUTOR`
- `AREA_ORDER` solution areas
- Category codes `DEMOCAT-PROCURE*` and `DEMOCAT-RESOURCES-*`
- Partner SKUs that start with `P-`

The tool still works on any catalog. Lines fall under "Additional Services", labor is detected by product family `Labor`, and recurring lines go to Managed Services. For a polished demo:
- Edit those constants to the new catalog and attribute codes, then redeploy (tests use their own data).
- Edit the `SOW_Section_Draft` prompt text: replace the source company voice and service list with the new company.
- Fill `Product2.SOW_Scope__c` on the demo's service products; it is the text used in the Scope of Work section.
- Adjust the Standard template bodies (and the TIER:* SLA templates) to the new company's language.

## Verification
1. Open a quote with several lines and go to **Statement of Work**. Twelve sections load. Generated sections show tables; narrative sections show template text with merge tokens filled (customer name, quote number).
2. Click AI draft on Executive Summary. HTML text returns within a few seconds.
3. Click **Save**:
   ```bash
   sf data query --target-org {{ORG_ALIAS}} -q "SELECT COUNT() FROM SOW_Section__c WHERE Quote__c='{{QUOTE_ID}}'"   # 12
   sf data query --target-org {{ORG_ALIAS}} -q "SELECT SOW_Body__c FROM Quote WHERE Id='{{QUOTE_ID}}'"            # starts with <h1>Statement of Work</h1>
   ```
4. Click **Export PDF**. A new PDF appears in the quote's Files.
5. (Field) In edit mode on Statement of Work, run the Einstein generation. A detailed SOW with a labor table appears.

## Troubleshooting

### Issue: "The AI did not return a draft" or AI Draft errors
**Cause:** Einstein generative AI or Prompt Builder is off, the user lacks the Prompt Builder user permission, or `SOW_Section_Draft` is not active.
**Fix:** enable Einstein generative AI, assign the Prompt Template User permission set, and open Prompt Builder to confirm the template is active.

### Issue: Export PDF says "Resolve before exporting: After-hours line … is missing a start time or time zone"
**Cause:** a labor line marked after-hours (SKU ends with `-AH`) has no `DEMO_START_TIME` / `DEMO_TIME_ZONE` attribute values. This is a blocking warning by design.
**Fix:** fill the attributes on the quote line, or remove the after-hours line.

### Issue: Merge tokens stay as `[Customer Name]` etc.
**Cause:** the merge-field record is missing or inactive, its `Quote_Field__c` path is invalid, or the quote value is blank. Blank values intentionally leave the token. Quotes created from an opportunity often have no Quote Account; SOW Document falls back to the account for [Customer Name].
**Fix:** check `SOW_Merge_Field__c` records (tab "SOW Merge Fields") and the quote values.

### Issue: "You do not have permission to edit the statement of work"
**Cause:** the user lacks edit access to `Quote.SOW_Body__c` or the SOW objects.
**Fix:** assign the `SOW_Writer` permission set (Step 4).

### Issue: Saving in SOW Document replaced text written by SOW Writer or the field prompt
**Cause:** all three write `Quote.SOW_Body__c`. SOW Document assembles the field from its sections on every save.
**Fix:** expected. Use one tool per quote. The component flags an existing "legacy" body before the first save.

### Issue: Scope of Work lists everything under "Additional Services" with no descriptions
**Cause:** the catalog isn't the source one, and products have no SOW Scope text.
**Fix:** Step 7. Fill `Product2.SOW_Scope__c`, and set the catalog and category constants.

## Notes
- `QuoteSowHtml` (before insert/update on Quote) compacts `SOW_Body__c` whenever it changes, in every quote flow. Keep this in mind if another automation writes that field.
- `QuoteLineItem.RLM_Product_Family__c` is a formula (`TEXT(Product2.Family)`). Labor is detected where it equals `Labor`.
- The SOW Writer component is not placed on any page in the source org; SOW Document superseded it. The source demo relied on the field-completion prompt plus the Field template set.
- In the source org, 15 of 161 quotes had a Statement of Work and 5 quotes used the sectioned SOW Document (84 section records). The managed services products carry SOW Scope text, so their Scope of Work section reads cleanly.
