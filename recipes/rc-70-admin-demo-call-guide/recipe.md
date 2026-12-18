# Revenue Cloud Admin Demo Call Guide

## Overview
This recipe produces a Word **call guide** for a customer admin or technical demo of Revenue Cloud (RLM) in a specific org. It covers the standard setup and lifecycle topics, plus the customer's custom components. Use it when a presenter needs, for each topic:

- a **talk track** (what to say);
- a **click path** with real demo records;
- an **under-the-hood** table (objects, flows, Apex, APIs).

It also answers deep-dive questions such as "how does our custom UI call pricing?" or "which flows and APIs run amendments?".

The work is read-only research followed by document generation. **The org is not changed.**

**Worked example:** `demo-guide-spec.example.json` is a short fictional example (Acme Corp on the QuantumBit demo org) showing every block type.

## Prerequisites

### Required connections
- A Salesforce org connection (salesforce-core) for the customer's Revenue Cloud org. Read access to metadata and data is enough. In commands below it is `{{ORG_ALIAS}}`.

### Other requirements
- `python3` with `python-docx`, `pypdf`; LibreOffice (`soffice`), `pdftoppm` (poppler). Check with:
  ```bash
  python3 -c "import docx, pypdf; print('ok')"; which soffice pdftoppm
  ```
- Local copies of the customer's custom Apex/LWC source, if any (`{{CUSTOM_CODE_DIRS}}`). If you don't have them, retrieve the classes and LWCs from the org into your own folder.
- Use the **docx** skill for Word conventions if needed, and the **metadata** skill for retrieve patterns.

### Placeholders
| Placeholder | Meaning | Example |
|---|---|---|
| `{{CUSTOMER}}` | Customer name | Acme Corp |
| `{{ORG_ALIAS}}` | Org alias | salesforce-sxa5ab |
| `{{TOPICS}}` | Ordered topic list from the user | catalogs, categories, product setup, bundle structure, pricing, price schedules, pricing procedure, asset creation, amendment flow, asset update |
| `{{CUSTOM_QUESTIONS}}` | The user's deep-dive questions | custom UI pricing; amendments/renewals + custom grouping; property/group objects; Browse Catalog flow |
| `{{CATALOG_ID}}` | Customer catalog Id | 0ZSgK000000IR1lWAG |
| `{{APP_NAME}}` | App where the custom record pages are assigned | Revenue Cloud |
| `{{QUOTE_FLEXIPAGE}}` | Quote record page | RLM_Quote_Record_Page |
| `{{OUT_DIR}}` | Your research folder | /workspace/Atlas/demo-research |
| `{{WORK_DIR}}` | Your build folder | /workspace/Atlas/demoguide |

## Steps

### Step 1: Scope with the user
Ask with AskUserQuestion before doing any research:
1. **Format**: Word doc (recommended), Markdown, or both.
2. **Section style**: talk track + click path + tech notes (recommended), tech reference only, or talk track only.
3. **Demo records**: should the guide name specific records? (Recommended: yes.)

Confirm `{{TOPICS}}` (in order) and `{{CUSTOM_QUESTIONS}}` from the user's message. Reply with a short opinion: the order should follow setup → pricing → lifecycle, and each deep-dive question becomes an appendix linked from its topic.

### Step 2: Quick discovery (yourself)
```bash
# Quick actions on lifecycle objects (custom buttons show up here)
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName, MasterLabel, SobjectType, Type FROM QuickActionDefinition WHERE SobjectType IN ('Quote','Opportunity','Contract','Asset')"

# Quote page dynamic actions + components (standard actions like BrowseCatalog only appear here)
rm -rf {{OUT_DIR}}/qpage && sf project retrieve start -m "FlexiPage:{{QUOTE_FLEXIPAGE}}" --target-org {{ORG_ALIAS}} --target-metadata-dir {{OUT_DIR}}/qpage --unzip
F=$(find {{OUT_DIR}}/qpage -name "*.flexipage"); grep -n "<value>\|<componentName>" $F

# Active flows, written to a file first (large orgs break pipes), then filtered
sf data query --target-org {{ORG_ALIAS}} -q "SELECT ApiName, Label, ProcessType, TriggerType, TriggerObjectOrEventLabel FROM FlowDefinitionView WHERE IsActive = true" --json > {{OUT_DIR}}/flows.json
python3 - <<'EOF'
import json, re
for r in json.load(open('{{OUT_DIR}}/flows.json'))['result']['records']:
    s = r['ApiName'] + ' ' + r['Label']
    if re.search(r'RLM|Amend|Renew|Quote|Contract|Discover|Catalog|Product|Pric|Order|Asset', s, re.I):
        print(r['ApiName'], '|', r['Label'], '|', r['ProcessType'], '|', r['TriggerType'], '|', r.get('TriggerObjectOrEventLabel'))
EOF
```
Add the customer's prefix (e.g. `ENT_`) to the regex. Exclude unrelated industry flows (Field Service, FSC, Health, etc.).

### Step 3: Parallel research
Fill the placeholders in `research-briefs.md`, then:
- Spawn **three background research agents** with Briefs **A** (catalog, pricing, custom objects), **B** (lifecycle) and **C** (Browse Catalog). Send them in one message so they run at the same time. Each brief is read-only and writes only to its own `{{OUT_DIR}}` subfolder.
- While they run, do **Brief D** yourself (custom UI → pricing trace).
- Don't guess or predict agent results; wait for the completion notifications.

### Step 4: Close the gaps
Check each of these before writing:
```bash
# Several active pricing procedure versions? Same start date → Rank decides; tell the presenter to verify on a line's price waterfall
sf data query --target-org {{ORG_ALIAS}} -q "SELECT ApiName, VersionNumber, IsActive, Rank, StartDateTime, EndDateTime FROM ExpressionSetVersion WHERE ExpressionSet.ApiName = 'RLM_DefaultPricingProcedure' ORDER BY VersionNumber"

# Custom product-browse flows: which screen component do they use?
sf project retrieve start -m "Flow:<CustomDiscoverFlow>" --target-metadata-dir {{OUT_DIR}}/browse/custom --unzip --target-org {{ORG_ALIAS}}
grep -o "<extensionName>[^<]*" $(find {{OUT_DIR}}/browse/custom -name "*.flow") | sort -u
```
- Trace every custom LWC → Apex → standard action yourself. Verify every claim in code before putting it in the guide; inferred claims have been wrong (see Troubleshooting).
- If configuration is missing for a requested topic (for example, no tier schedule for the customer's products), ask the user how to handle it: show a generic example from another catalog, plan a separate build, or cover it conceptually.

### Step 5: Plan and get approval
Write the plan (planner tool) with:
- the outline: cover, agenda with timing, demo record cheat sheet, before-the-call checklist, one section per topic (talk track / click path / under-the-hood table / custom callout), and one appendix per deep-dive question;
- the demo records (with Ids);
- the gaps and how each is handled.

If the workspace's plan file is shared with other agents, back it up before writing your plan and restore it afterwards. End the turn and wait for **Begin Build**.

### Step 6: Build the spec and generate the document
1. Copy `demo-guide-spec.example.json` to `{{WORK_DIR}}/spec.json` and replace its content with your research. Keep the structure:
   - top level: `title`, `subtitle`, `meta`, `intro`, `footer`, `custom_label`, `blocks`.
   - block types: `heading`, `para`, `label`, `bullets`, `steps` (numbered; restarts at 1), `table` (optional `widths` in inches, total ≤ 6.9), `callout` (`style` info / note / custom), `topic` (`num`, `title`, `minutes`, `talk[]`, `click[]`, `tech{headers, rows}`, `custom[]`), `pagebreak`.
   - inline markup: `**bold**`, `` `code` ``. Put API names in backticks.
   - the recommended block order is shown in the example: cover blocks → Agenda table → cheat sheet table → "Before the call" callout → pagebreak → topics → pagebreak → Appendix A–D headings with tables and bullets.
2. Generate:
   ```bash
   cp build_demo_guide.py.txt {{WORK_DIR}}/build_demo_guide.py
   cd {{WORK_DIR}} && python3 build_demo_guide.py spec.json {{CUSTOMER}}_Admin_Demo_Guide.docx
   ```

Content rules:
- Name standard actions by their API names (`initiateAmendment`, `createOrdersFromQuote`, …) and say which flow calls them.
- Separate standard from custom: orange `custom` callouts (or `topic.custom`) hold anything built for the customer.
- Label anything inside managed components as "standard component; inferred".
- Put pre-call verification items (e.g. which procedure version runs) in the "Before the call" callout.

### Step 7: Render and review the layout
```bash
cd {{WORK_DIR}} && soffice --headless --convert-to pdf {{CUSTOMER}}_Admin_Demo_Guide.docx >/dev/null 2>&1
pdftoppm -r 50 -png -f 1 -l 3 {{CUSTOMER}}_Admin_Demo_Guide.pdf pg
python3 -c "import pypdf; print(len(pypdf.PdfReader('{{CUSTOMER}}_Admin_Demo_Guide.pdf').pages))"
```
Look at the PNGs:
- narrow columns that wrap ("1 0", "Mi n") need wider `widths` on that table;
- click-path numbers must restart at 1 in each topic;
- callouts should be shaded.

Fix the spec and regenerate.

### Step 8: Deliver
1. Try `showAssets` with `file://` URLs for the .docx (type `other`) and .pdf (type `pdf`).
2. If it fails with "outside the workspace directory", call `createReference` (category `reference`, subType `document`). Give file paths **relative to /workspace**, e.g. `./Atlas/demoguide/<file>.docx`. Paths relative to the current directory fail with "File not found", and `../` paths fail with "Path traversal".
3. Never upload to public file-sharing sites.

## Verification
- Every topic in `{{TOPICS}}` appears in order, with a talk track, numbered click path (restarting at 1), and an under-the-hood table.
- Every deep-dive question has an appendix, linked from its topic section.
- Every API, flow and Apex name in the guide appears in the research output or was checked in code. Inferred items are labelled.
- The PDF renders and the page count is reasonable (12–20 pages for 10 topics).
- The reference (or asset) exists and contains the .docx and the .pdf.

## Troubleshooting

### Issue: `jq: command not found`
**Cause:** jq isn't installed in the sandbox.
**Fix:** parse `--json` output with `python3 -c "import json,sys; ..."`.

### Issue: `BrokenPipeError` or truncated output when listing flows
**Cause:** large result piped straight into `head` or into Python.
**Fix:** write `--json` output to a file, then filter it with Python.

### Issue: Some flows can't be retrieved (`arcFlow`, `createAmendmentQuote`, `createRenewalQuote`, `runtime_industries_cfg__ProductConfig`)
**Cause:** they come from managed packages or namespaces.
**Fix:** describe them as standard templates. Find the org's own copies (e.g. `RLM_ARC_Assets`) and document those.

### Issue: The BrowseCatalog action isn't in QuickActionDefinition
**Cause:** it's a standard action. It appears only in the FlexiPage dynamic actions (`<value>BrowseCatalog</value>`).
**Fix:** read `Settings:ProductDiscovery` → `discoverProductsFlowNameOrgValue` to find the flow it runs.

### Issue: The ExpressionSetVersion query errors
**Cause:** wrong relationship path (e.g. `ExpressionSetDefinition.DeveloperName`).
**Fix:** use `WHERE ExpressionSet.ApiName = '<name>'`. Describe the object first if unsure.

### Issue: Two active pricing procedure versions with the same start date
**Cause:** a customer version was added beside V1.
**Fix:** state both in the guide, with steps for the customer version. Add a before-the-call check: open a quote line's price waterfall to see which version priced it.

### Issue: A claim from research was wrong
**Cause:** an inference, not a code check. In an earlier guide, the first draft said Clone Group used Place Sales Transaction; the code actually calls the REST Clone Sales Transaction API (`/connect/rev/sales-transaction/actions/clone`) through the named credential `SelfOrgNC`.
**Fix:** grep the controller for `HttpRequest`, `setEndpoint`, `callout:` and `PlaceSalesTransactionExecutor` before writing each row of the pricing table.

### Issue: Local source differs from the org
**Cause:** several people keep copies of the same classes.
**Fix:** check `ApexClass.LastModifiedDate` in the org. If in doubt, retrieve the class from the org and read that.

### Issue: Table column widths ignored (Word/LibreOffice)
**Cause:** python-docx cell widths alone aren't respected.
**Fix:** the generator sets `table.autofit = False`, writes `w:gridCol` widths and sets each cell's width. Keep `widths` totals at 6.9 inches or less.

### Issue: Numbered steps continue across sections (5, 6, 7 … in the second topic)
**Cause:** the Word "List Number" style shares one numbering sequence.
**Fix:** the generator writes manual numbers with a hanging indent for `steps` and topic click paths.

### Issue: `showAssets` rejects the file / `createReference` can't find it
**Fix:** see Step 8. Use createReference with paths relative to `/workspace`.

## Notes
- **Standard Revenue Cloud API map** (useful in tables):
  - Quote to order: `createOrdersFromQuote`, `createContract`, `submitOrder`, `createOrUpdateAssetFromOrder`.
  - Lifecycle: `initiateAmendment`, `initiateRenewal`, `initiateCancellation` (also transfer, swap, upgrade, downgrade, roll back).
  - Renewal opps: `getRenewableAssetsSummary`, `syncQuoteOpportunity`; `refreshDecisionTable`; platform event `CreateAssetOrderEvent`.
  - Quote line writes and pricing: Place Sales Transaction (Apex `RevSalesTrxn.PlaceSalesTransactionExecutor.execute`, REST `/connect/rev/sales-transaction/actions/place`).
  - Product Discovery actions: `getProducts`, `findProducts`, `getCategories`, `getRecommendedProducts`.
- When the user asks for recipes or guides about one feature (for example the quote line merge for documents), use the same research-then-document approach, with a Markdown output instead of Word.
- Related references: "Quote Line Merge in Document Generation (Guide)", "RC-60 Lifecycle · Close Won & Create Order", "RC-61 Lifecycle · Renewals, Amendment Upsell & Date Sync".
