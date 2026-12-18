# Recipe: Merged (Rolled-Up) Quote Lines in a Generated Document

Collapse repeated quote lines into one document row when they share the **same product and the same net unit price**. Quantity and total are summed, and the row shows how many lines it represents. Lines of the same product at different prices stay separate.

Built and proven on a customer demo org (Revenue Cloud, Release 264, API v68.0). Every file needed to rebuild it ships alongside this recipe. The files sit **flat** next to this guide; the table at the end says where each one goes in an SFDX project.

| | |
|---|---|
| Products | Revenue Cloud (Quotes), Document Generation, OmniStudio Data Mappers (OmniDataTransform), Apex |
| Result | 22 quote lines rendered as 8 document rows (quote 00000046) |
| Effort | About 1 hour to deploy and adapt; the Word file is the slowest part |

## When to use this

Use it when a quote document should read like an order form, not a line dump. That fits quotes with ramp segments, groups (one line per property or site), or repeated add-ons, where the same product appears many times at the same price.

Don't use it when the document must show each line individually, for example per-group subtotals or per-line dates. In that case use the standard line repeat block on QuoteLineItem.

## How it works

The key design decision: **the merge is not done in the Word template or in the data mappers.** Document Generation's data mappers can't group and sum rows reliably. Instead, Apex keeps a small custom object of pre-merged rows in sync with the quote, and the template simply lists those rows.

```
QuoteLineItem change (insert / update / delete / undelete)
        │
        ▼
QLM_MergedLineTrigger (after triggers, QuoteLineItem)
        │  only when Quantity, NetUnitPrice, NetTotalPrice, Product2Id or SortOrder changed
        ▼
QLM_MergedLineService.rebuildSafely(quoteIds)
        │  query lines → merge → delete old rows → insert new rows (savepoint; never blocks the save)
        ▼
QLM_QuoteLineMerger.mergeLines()          ← the grouping algorithm
        │  key = Product2Id | NetUnitPrice rounded to 4 dp
        ▼
Quote_Merged_Line__c  (one row per quote + product + price)
        │
        ▼  user clicks "Create Proposal" on the Quote
Document generation job  (DataRaptorInput = {"Id": <QuoteId>})
        │
        ▼
QLMMergedLinesExtract  (Extract data mapper)  → Quote + child Quote_Merged_Line__c → MergedLine[]
        │
        ▼
QLMMergedLinesTransform (Transform data mapper) → pass-through to template tokens
        │
        ▼
Word template: {{#MergedLine}} … {{/MergedLine}} repeats one table row → DOCX → PDF
```

## The five components

| # | Component | Type | File(s) |
|---|---|---|---|
| 1 | `Quote_Merged_Line__c` | Custom object + 10 fields | `Quote_Merged_Line__c.object-meta.xml` + 10 `*.field-meta.xml` |
| 2 | `QLM_QuoteLineMerger` | Apex (`global`, `Callable`) | `QLM_QuoteLineMerger.cls` + test |
| 3 | `QLM_MergedLineService` | Apex (`without sharing`, invocable) | `QLM_MergedLineService.cls` + test |
| 4 | `QLM_MergedLineTrigger` | Apex trigger on QuoteLineItem | `QLM_MergedLineTrigger.trigger` |
| 5 | `QLMMergedLinesExtract` / `QLMMergedLinesTransform` + `QLM_Merged_Lines_Test` | 2 OmniDataTransforms + DocumentTemplate | `QLMMergedLines*_1.rpt-meta.xml`, `QLM_Merged_Lines_Test_1.dt-meta.xml`, plus the Word file (see `word-template.md`) |

### 1. Custom object `Quote_Merged_Line__c`

Auto-number name `QML-{000000}`, sharing ReadWrite.

| Field | Type | Purpose |
|---|---|---|
| `Quote__c` | Lookup(Quote), relationship `Merged_Lines`, delete = SetNull | Parent link the extract filters on |
| `Product__c` | Lookup(Product2), delete = SetNull | Source product (null if the line had no product) |
| `Product_Name__c` | Text(255) | Name shown in the document |
| `Quantity__c` | Number | Summed quantity |
| `Unit_Price__c` | Currency | Net unit price (the merge key), numeric |
| `Total__c` | Currency | Summed net total, numeric |
| `Unit_Price_Display__c` | Text(40) | Preformatted price, e.g. `$0.207` |
| `Total_Display__c` | Text(40) | Preformatted total, e.g. `$1,234.50` |
| `Line_Count__c` | Number(18,0) | How many quote lines were merged |
| `Sort__c` | Number | Row order within the quote (1..n) |

Why both numeric and display fields: the data mappers pass values through as-is, so money is formatted in Apex. The numeric twins exist for reporting and sorting.

### 2. The merge algorithm (`QLM_QuoteLineMerger`)

- **Input:** a payload map with `AllLine`, a list of maps with `Product2Id`, `ProductName`, `Quantity`, `NetUnitPrice`, `NetTotalPrice` and `SortOrder`.
- **Output:** the same map with `MergedLine` (list) and `MergedLineCount`. `AllLine` is removed.
- **Merge key:** `Product2Id` (or `ProductName` if there's no Id) + `|` + `NetUnitPrice` rounded **HALF_UP to 4 decimals**. Four decimals rather than two because per-unit prices can be fractions of a cent. At two, $0.207 and $0.21 would wrongly merge.
- **Per row:** `Quantity` and `NetTotalPrice` are summed, and `LineCount` is incremented.
- **Order:** products by their first appearance on the quote (`SortOrder`), then price low to high within a product.
- **Money format:** `$` + thousands separators + 2 decimals, extended to 3 or 4 only when needed (`$9.00`, `$0.207`, `$0.1725`, `-$5.00`).
- **Output keys per row:** `ProductName`, `NetUnitPrice` (display), `Quantity` (plain string), `NetTotalPrice` (display), `LineCount`, plus `NetUnitPriceValue`, `QuantityValue` and `NetTotalPriceValue` (numbers).
- **Dual use:** it implements `Callable` (`call(action, {input, output})`), so it can also run as a data-mapper preprocessor directly on an `AllLine` payload. The reference build doesn't use that path; it uses the stored-rows path below.

### 3. The sync service (`QLM_MergedLineService`)

- `rebuild(Set<Id> quoteIds)` queries every QuoteLineItem on those quotes, ordered by `SortOrder, Id`. It builds `Quote_Merged_Line__c` records through the merger, **deletes the quote's existing merged rows, and inserts the new ones**.
- `rebuildSafely(...)`, called from the trigger, wraps `rebuild` in a savepoint and only logs on failure, **so a merge bug can never block a quote save**.
- `rebuildInvocable(List<Id>)` is exposed as the flow action **"Rebuild Quote Merged Lines"**. Use it for backfills or to refresh before generating.
- `without sharing`, so rows rebuild correctly regardless of who edits the quote.
- **Dependency:** the product name is read from `QuoteLineItem.RLM_ProductName__c` first, falling back to `Product2.Name`. In an org without that custom field, remove it from the query and the name expression (two places).

### 4. The trigger (`QLM_MergedLineTrigger`)

`after insert, after update, after delete, after undelete` on QuoteLineItem. It collects the affected QuoteIds and calls `rebuildSafely`. On update it **skips** lines where none of Quantity, NetUnitPrice, NetTotalPrice, Product2Id or SortOrder changed. That matters because Revenue Cloud pricing updates quote lines constantly, so without the guard the rebuild would run on every touch.

Pricing writes NetUnitPrice and NetTotalPrice after the pricing step. Because those fields are in the change check, merged rows refresh automatically once a reprice finishes.

### 5. Data mappers, template, and launch

**Extract `QLMMergedLinesExtract`** (Type Extract, JSON in and out):

| Seq | Object | Filter | Output path |
|---|---|---|---|
| 1 | `Quote` | `Id = Id` (from the input JSON) | `Quote` |
| 2 | `Quote_Merged_Line__c` | `Quote__c = Quote:Id` | `Quote:QML` |

Output mappings:
- `Quote:Id` → `QuoteId`
- `Quote:QuoteNumber` → `QuoteNumber`
- `Quote:GrandTotal` → `GrandTotal` (format Currency)
- `Quote:QML:Product_Name__c` → `MergedLine:ProductName`
- `Quote:QML:Quantity__c` → `MergedLine:Quantity`
- `Quote:QML:Line_Count__c` → `MergedLine:LineCount`
- `Quote:QML:Unit_Price_Display__c` → `MergedLine:NetUnitPrice`
- `Quote:QML:Total_Display__c` → `MergedLine:NetTotalPrice`
- `Quote:QML:Sort__c` → `MergedLine:Sort`

**Transform `QLMMergedLinesTransform`** (Type Transform) passes each field straight through: `QuoteId`, `QuoteNumber`, `GrandTotal` and the five `MergedLine:*` fields. `Sort` is dropped, because row order already comes from record order.

**DocumentTemplate `QLM_Merged_Lines_Test`** (unique name `QLM_Merged_Lines_Test_1`):
- `type = MicrosoftWord`, `usageType = Revenue_Lifecycle_Management`, `documentGenerationMechanism = ServerSide`
- `tokenMappingType = JSON`, `tokenMappingMethodType = OmniDataTransform`
- `extractOmniDataTransformName = QLMMergedLinesExtract`, `mapperOmniDataTransformName = QLMMergedLinesTransform`
- `tokenList = QuoteNumber,GrandTotal,MergedLine:ProductName,MergedLine:Quantity,MergedLine:LineCount,MergedLine:NetUnitPrice,MergedLine:NetTotalPrice`
- `status = Active`, `isActive = true`

**Launch:** the Quote's **Create Proposal** quick action (`Quote.RLM_Create_Proposal`) runs the flow `RLM_Quote_Doc_Gen_wAttachments`. The flow lists DocumentTemplates with `UsageType = Revenue_Lifecycle_Management`, so a new template appears in its picker automatically. Its Apex action `RLM_DocumentGenerationCreate` inserts a `DocumentGenerationProcess` with these settings:
- `Type = GenerateAndConvert`
- `DocumentTemplateId` = the chosen template
- `DocumentInputType = DocumentTemplate`
- `DocGenApiVersionType = Advanced`
- `ReferenceObject` = the Quote Id
- `DataRaptorInput = {"Id": "<QuoteId>"}`

That last value is why the extract's first step filters `Id = Id`. The job produces a DOCX and a PDF attached to the quote.

## Build steps (new org or new object)

1. **Prerequisites.** Revenue Cloud with Document Generation enabled, OmniStudio data mappers available, and the `RLM_Quote_Doc_Gen_wAttachments` flow (or any flow that inserts a `DocumentGenerationProcess` as above).
2. **Rename (optional).** The files use the neutral `QLM_` prefix (quote line merge) and deploy as-is. To use your own prefix, rename each class or trigger and its file together. Then update the three cross-references: the service calls `QLM_QuoteLineMerger.mergeLines`, the trigger calls `QLM_MergedLineService.rebuildSafely`, and the tests reference both.
3. **Check the product-name field.** Keep `RLM_ProductName__c` or remove it (see component 3).
4. **Deploy the object, Apex and trigger:**
   ```bash
   sf project deploy start --target-org <alias> \
     --source-dir force-app/main/default/objects/Quote_Merged_Line__c \
     --source-dir force-app/main/default/classes \
     --source-dir force-app/main/default/triggers \
     --test-level RunSpecifiedTests \
     --tests QLM_QuoteLineMergerTest --tests QLM_MergedLineServiceTest
   ```
   First copy the files into an SFDX project using the "Goes in" column of the file table at the end.
5. **Backfill existing quotes.** The trigger only fires on change, so run the invocable once:
   ```apex
   QLM_MergedLineService.rebuild(new Map<Id, Quote>([SELECT Id FROM Quote WHERE Status = 'Draft']).keySet());
   ```
6. **Deploy the data mappers.** Put the two `.rpt-meta.xml` files in `force-app/main/default/omniDataTransforms/` and deploy them as `OmniDataTransform` metadata, or rebuild them in the Data Mapper designer from the tables above.
7. **Build the Word file and template.** Follow `word-template.md`. Upload it in Setup → Document Templates, or deploy a `DocumentTemplate` (`.dt` binary + `.dt-meta.xml`) with the token list and data-mapper names above, then activate it.
8. **Generate.** Open a quote → **Create Proposal** → pick the template → check the PDF.

## Adapting it

- **Different merge key.** Change one line in `mergeLines`: `String key = productKey + '|' + String.valueOf(price);`. For example, add a selling model or a date to keep those rows separate. Also add the new field to the service query and the raw map.
- **Price precision.** Change `setScale(4, ...)` in `mergeLines`, and the 2/3/4-dp logic in `money()`.
- **Orders or invoices.** Swap QuoteLineItem/Quote for OrderItem/Order in the service query, the trigger object and the lookup field, and point the extract at the new object. The merger class is object-agnostic.
- **Currency symbol.** `money()` hardcodes `$`. For multi-currency quotes, pass `CurrencyIsoCode` through and format per currency.
- **More columns.** Add a field to the object, set it in `buildRecords`, then add a mapping to both data mappers, the token list and the Word row.

## Verification

```sql
-- merged rows for a quote, in document order
SELECT Sort__c, Product_Name__c, Quantity__c, Line_Count__c, Unit_Price_Display__c, Total_Display__c
FROM Quote_Merged_Line__c WHERE Quote__c = '<QuoteId>' ORDER BY Sort__c

-- source lines to compare against (should sum to the same totals)
SELECT Product2.Name, Quantity, NetUnitPrice, NetTotalPrice FROM QuoteLineItem WHERE QuoteId = '<QuoteId>' ORDER BY SortOrder

-- generation jobs
SELECT Id, Type, Status, ReferenceObject, CreatedDate FROM DocumentGenerationProcess WHERE ReferenceObject = '<QuoteId>' ORDER BY CreatedDate DESC
```

Expected: `SUM(Total__c)` equals the sum of `NetTotalPrice` for the quote, `SUM(Line_Count__c)` equals the quote line count, and the same product appears on two rows only when its unit prices differ.

Worked example on quote 00000046. In the generated document, 22 lines became 8 rows. One product appeared twice, at $0.207 × 1 and $0.25 × 3, and another twice, at $0.115 and $0.30. After more lines were added (bundles), a later check showed 40 lines → 15 merged rows, with `SUM(Total__c)` = $82.30 = the sum of the quote's `NetTotalPrice`, and `SUM(Line_Count__c)` = 40. Both test classes pass (7 tests).

## Gotchas

1. **Unmapped tokens render blank, with no error.** Every `{{Token}}` in the Word file needs a matching output field from the data mappers. The sample file contains `{{AccountName}}`, `{{BillingStreet}}`, `{{BillingCity}}`, `{{BillingState}}`, `{{BillingPostalCode}}`, `{{SalesRep}}`, `{{CreatedDate}}` and `{{ExpirationDate}}`, but the extract doesn't map them, so they print empty ("QUOTE CREATED:" with no date). To fix it, add extract mappings from `Quote:Account.Name`, `Quote:BillingStreet` and so on, add pass-throughs in the transform, and add the names to `tokenList`.
2. **`tokenList` must name every token,** using `MergedLine:Field` for fields inside the repeat block.
3. **Data mappers show `IsActive = false` but still work.** The template calls them by name. Don't change that to try to "fix" a generation problem.
4. **Merged rows are deleted and reinserted on every relevant line change.** Their Ids aren't stable, so never reference them from other records.
5. **The trigger never surfaces errors.** If merged rows look stale, run `QLM_MergedLineService.rebuild(...)` directly in anonymous Apex to see the exception, then check debug logs for `Quote merged line rebuild failed`.
6. **Quotes that existed before deployment** have no merged rows until a line changes. Backfill them (build step 5).
7. **Prices too close to merge correctly.** Lines that differ only beyond the fourth decimal merge into one row. This is intentional; adjust the scale if your pricing needs more.
8. **Order comes from record insert order** (`Sort__c` 1..n). The transform doesn't re-sort, so keep the extract's child query in default order or add an explicit sort on `Sort__c`.
9. **Revenue Cloud pricing timing.** Merged rows refresh when pricing writes NetUnitPrice and NetTotalPrice. If a document is generated mid-reprice, it can show the previous prices. Reprice first, then generate.

- **Verified upstream (Release 264):**
  - Each document template references exactly **one Extract and one Transform** data mapper by name.
  - **Set the template to Draft before** replacing its .docx or changing mapper names or the output file name, then reactivate it after the edit. Editing `TargetOutputFileName` or `MapperOmniDataTransformName` while it's active isn't allowed.
  - **Generate a test document after every template or mapper change**; a successful save isn't proof.
- **Mapper pitfalls that fail silently:**
  - Extract `InputFieldName` uses colons (`Quote:Account:Name`), not dots.
  - Every mapper item needs an `OutputObjectName`; null causes empty output.
  - Duplicate object query items can make the whole Extract return nothing.
  - Image tokens take a ContentDocument Id (`069…`), not a ContentVersion Id, and need both `width` and `height`.
- Source: Revenue Cloud Base Foundations (Apache 2.0), document generation, reviewed 05fd64ac.

## Extension: a full customer quote (QLM_Customer_Quote)

The merged rows above can feed a complete, branded quote. In the source demo, a customer-supplied Word layout (`QLM_Customer_Quote.docx`) was combined with merged lines and a per-group appendix. The template was deployed and tested the same way as the *RLM Quote Document Template* recipe.

**Result:** a 40-line quote became a 5-page document with 15 summary rows, and a 150-line quote (11 multi-property groups) became 8 pages with 16 summary rows. Totals matched the quote exactly in both. The template is neutral: replace "Your Company, Inc.", the placeholder logo and the company constants in the transform (`CompanyAddress` … `CompanyEmail`) with your own.

### What the document contains
| Section | Source |
|---|---|
| Company block, renewal terms | Constants in the Transform (`defaultValue` on items with no input) |
| Bill To | Quote Bill To fields + Account.Name |
| Prepared For | Quote.ContactId → Contact (Name, Title, Email, Phone) |
| Quote details | CreatedDate, ExpirationDate, `RLM_TermMonths__c` (Word adds "months"), Owner User.Name, Opportunity.Name |
| Pricing Summary by Product (`{{#mergedLine}}`) | `Quote_Merged_Line__c`: name, quantity, line count, `Total__c` (Currency format, cents) |
| Subtotal / Discount / Total | Quote.Subtotal, Transform formula `Subtotal - GrandTotal`, Quote.GrandTotal (Currency) |
| Terms | First line's BillingFrequency (extract `LIMIT 1`), `RLM_Payment_Terms__c`, renewal constant, Quote.Description |
| Appendix A (`{{#Group}}` with nested `{{#Line}}`) | `Quote_Doc_Group__c` (new) + QuoteLineItems filtered by `QuoteLineGroupId = Quote:DG:Quote_Line_Group_Id__c` |

### New pieces
| Piece | What it does |
|---|---|
| `Quote_Doc_Group__c` (10 fields, prefixed `Quote_Doc_Group__c.*` here) | One row per QuoteLineGroup. `Header_Label__c` is the one-line header ("test 1 · 492 units · Aspen Grove Apartments, Flatirons Commons"); it shows only the name when the group has no properties. `Units__c` sums `Property__c.Total_Units__c` over the group's `Group_Property__c` links. `Property_Names__c` holds the names sorted and comma-joined. `Total_Display__c` is the line total in cents. |
| `QLM_MergedLineService` (updated) | `rebuild()` now also rebuilds doc groups. `rebuildGroupsSafely()` is for the new triggers. `buildGroupRecords()` is pure and test-covered. `QLM_QuoteLineMerger.money()` is now public. |
| `QLM_DocGroupPropertyTrigger`, `QLM_DocQuoteLineGroupTrigger` | Rebuild doc groups when property links change or a group is added, renamed, re-sorted or deleted. Both are fail-safe. The existing line trigger covers line changes. |
| `QLMCustomerQuoteExtract` / `QLMCustomerQuoteTransform` | 9 query steps / 42 tokens. They're generated by `build_mappers.py.txt` (fresh globalKeys every run). |
| `QLM_Customer_Quote_1.dt-meta.xml` + `QLM_Customer_Quote.docx` | Template definition and the prepared Word file. To deploy, rename the docx to `QLM_Customer_Quote_1.dt`. |
| Permission set `QLM_Quote_Merged_Lines` | Extended with object and field access for `Quote_Doc_Group__c`. New custom fields have no field-level security until granted, and SOQL fails with "No such column". |

### Preparing a customer Word file (`prep_docx.py.txt`)
Customer-authored templates usually need these fixes before DocGen can use them:
1. **Rejoin split tokens.** Word had split every token into runs (`{{` / `mergedLine` / `}}`). The script merges the runs of each `{{…}}` into the first run and keeps its formatting.
2. **Remove literal `$` before amounts.** The mapper's `Currency` format already adds `$`, so leaving it in the layout prints `$$`.
3. **Single-line group header.** Merge the header row into one `gridSpan` cell holding `{{#Group}}{{GroupHeader}}`. The Group block can span three rows (header, `{{#Line}}` row, total row); the shipped RLM templates use the same pattern.
4. **Validate.** Every token is whole, `#`/`/` pairs balance, and there's no `${{`.

### Deploy and activate (same as the template recipe)
Deploy the mappers, then the template. Both land inactive or Draft whatever the meta says (a template status of `Inactive` is invalid). Activate with Apex: mappers `IsActive = true`, then template `IsActive = true, Status = 'Active'`. If you start from a shipped template, read its real mapper names from `DocumentTemplate.ExtractOmniDataTransformName` / `MapperOmniDataTransformName`; e.g. `RLM_QuoteProposal` uses `RLMQuoteExtractBasic` / `RLMQuoteTransformBasic`. To change an active template, set it to `Draft`, redeploy (this creates version N+1), and activate the new version. The old version ends up `Archived`. Test through **Create Proposal** and poll `DocumentGenerationProcess`.

### Lessons from the build
- **Formulas:** `formulaExpression` plus a hand-written RPN `formulaConverted` (`var:Subtotal var:GrandTotal -`) worked when deployed from metadata. Text formulas were avoided; the word "months" lives in the Word file instead.
- **Constants:** a Transform item with `inputFieldName` = the token name, `defaultValue` = the text and no matching input produces the constant.
- **Money precision:** merged-line display text keeps up to 4 decimals (right for unit prices, odd for totals). Summary amounts and group totals use cents. Appendix line prices use `Currency`, so $0.207 shows as $0.21.
- **No discount** prints `-$0.00`. Optional polish: add an `IF_has_discount` section, as in the template recipe.

## Files in this reference

All files are stored flat next to this guide. Copy each into an SFDX project as shown.

| File | Goes in | What |
|---|---|---|
| `recipe.md` | — | This guide |
| `word-template.md` | — | Building the Word file: repeat block, tokens, upload |
| `QLM_QuoteLineMerger.cls` (+ `-meta.xml`) | `classes/` | Merge algorithm |
| `QLM_QuoteLineMergerTest.cls` (+ meta) | `classes/` | 4 tests: 10 lines at 3 prices; same product across groups and ordering; rounding, single-map and empty input; money and number helpers |
| `QLM_MergedLineService.cls` (+ meta) | `classes/` | Sync service and invocable |
| `QLM_MergedLineServiceTest.cls` (+ meta) | `classes/` | 3 tests: record building, empty/no-line rebuild, trigger rebuild on line changes |
| `QLM_MergedLineTrigger.trigger` (+ meta) | `triggers/` | QuoteLineItem trigger |
| `Quote_Merged_Line__c.object-meta.xml` | `objects/Quote_Merged_Line__c/` | Object definition |
| `Line_Count__c`, `Product_Name__c`, `Product__c`, `Quantity__c`, `Quote__c`, `Sort__c`, `Total_Display__c`, `Total__c`, `Unit_Price_Display__c`, `Unit_Price__c` (`.field-meta.xml`) | `objects/Quote_Merged_Line__c/fields/` | The 10 fields |
| `QLMMergedLinesExtract_1.rpt-meta.xml` | `omniDataTransforms/` | Extract data mapper |
| `QLMMergedLinesTransform_1.rpt-meta.xml` | `omniDataTransforms/` | Transform data mapper |
| `QLM_Merged_Lines_Test_1.dt-meta.xml` | `documentTemplates/` | Template definition (the `.dt` Word binary isn't included; build it per `word-template.md`) |

All "Goes in" paths are relative to `force-app/main/default/`.

### Extension files (also stored flat)
| File | Goes in | What |
|---|---|---|
| `Quote_Doc_Group__c.object-meta.xml` | `objects/Quote_Doc_Group__c/` | Group summary object |
| `Quote_Doc_Group__c.<Field>.field-meta.xml` (10) | `objects/Quote_Doc_Group__c/fields/<Field>.field-meta.xml` (drop the prefix) | Its fields |
| `QLM_DocGroupPropertyTrigger.trigger`, `QLM_DocQuoteLineGroupTrigger.trigger` (+ meta) | `triggers/` | Rebuild triggers |
| `QLMCustomerQuoteExtract_1.rpt-meta.xml`, `QLMCustomerQuoteTransform_1.rpt-meta.xml` | `omniDataTransforms/` | Customer quote data mappers |
| `QLM_Customer_Quote_1.dt-meta.xml` + `QLM_Customer_Quote.docx` | `documentTemplates/` (docx renamed to `QLM_Customer_Quote_1.dt`) | Customer quote template |
| `prep_docx.py.txt`, `build_mappers.py.txt` | scratch folder (save as `.py`, run with `python3 -I`) | Word preparation and mapper generator |


## v3 note: RC-50 two-stage templates (Dec 2026)
RC-50 now always builds **QB_Customer_Quote** from golden assets (Stage 1) and makes customer copies with `brand_clone.py` (Stage 2). To add merged lines to a customer quote, start from the Stage 2 copy, not from a shipped RLM template:
- Add the `MergedLine` section and its mapper items to the **customer copy only** (`<PFX>_Customer_Quote`). Never change QB_Customer_Quote or the golden mappers; they're the shared data contract.
- Run RC-50's `check_template.py` afterwards. The item counts are no longer 70 / 68, so pass your new counts with `--expect-extract` / `--expect-transform`.
- Keep the v3 layout rules: paragraph bottom borders for dividers, and table widths scaled to 9,360 twips.
