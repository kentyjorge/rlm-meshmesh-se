> **#Standard** · Part of the RC-00 Standard set (A3, step A3-proposal). **v3 (Dec 2026): two-stage design.** Stage 1 always gives the org the approved **QB_Customer_Quote**; Stage 2 optionally adds a customer-branded copy that shares the same data contract.

# RC-50 Quoting · Quote Document Template: QB_Customer_Quote Base, Then Customer Brand

## Overview
RC-50 builds one standard proposal template, **QB_Customer_Quote**, the same way every time, from **golden assets** shipped with this recipe. When a demo needs a customer look, it makes a **clone** of QB_Customer_Quote and changes only its appearance: logo, colours and seller details (and optionally the legal text). Every customer template therefore has identical placeholders and mapper logic.

| | Stage 1: QB base (always) | Stage 2: customer brand (optional) |
|---|---|---|
| When | Every RC-50 run, every demo type | Only when the demo needs a customer look |
| Source | Golden assets in this recipe | QB_Customer_Quote and its mappers, as built by Stage 1 in the same org |
| Output | `QB_Customer_Quote`, `QBCustomerQuoteExtract`, `QBCustomerQuoteTransform` | `<PFX>_Customer_Quote`, `<PFX>CustomerQuoteExtract`, `<PFX>CustomerQuoteTransform` |
| Changes allowed | None: deploy the approved layout as is | Logo, colours, seller block, optional Terms/Definitions text. **Never** placeholders or mapper logic |
| In Create Proposal | QB_Customer_Quote | QB_Customer_Quote and `<PFX>_Customer_Quote` |

| Demo type | RC-50 run |
|---|---|
| Standard QuantumBit demo | Stage 1 only (RC-K7: use QB_Customer_Quote as is) |
| Custom customer demo | Stage 1, then Stage 2 with the customer's branding |
| Org that already has QB_Customer_Quote | Stage 1 via path B or C (often "already current": nothing to deploy), then Stage 2 if needed |

**Proven in** the source demo org (Dec 14, 2026). The golden files are exported from there. The active template in that org is byte-identical to the approved Word file `QB_Customer_Quote (3).docx`, so that org needs no Stage 1 deploy. The mapping originated in `Customer_Quote` v3 in an older reference org; don't rebuild from there.

## Files in this recipe
| File | What it is |
|---|---|
| `golden-QB_Customer_Quote.docx` | **Approved layout (v3).** Page header with logo, "Proposal", Quote # and Expires, blue rule; Bill To / Ship To; seller block; Quote No., Amount, Date, Expires, Partner (only when the quote has a partner); one table per line group with a navy band (or one flat table); parent lines shaded, bundle children indented with a dash; Subtotal and Grand Total; Terms and Conditions, Special Terms (quote clauses), Definitions, Signatures (with e-sign markers) |
| `golden-QBCustomerQuoteExtract_1.rpt-meta.xml` | Extract mapper, **70 items** (Customer_Quote v3's 63 + Account Billing Country, Quote Shipping Street/City/State/Postal Code/Country, Quote Subtotal) |
| `golden-QBCustomerQuoteTransform_1.rpt-meta.xml` | Transform mapper, **68 items** (61 + 7 pass-throughs; Subtotal as Currency). The Quote Date item (`CreatedDate`) is **enabled** (disabled in the source, which printed a blank date) |
| `golden-QB_Customer_Quote.dt-meta.xml` | Template settings: usage `Revenue_Lifecycle_Management`, mapping `OmniDataTransform` (JSON), server-side, Word output, mapper names |
| `check_template.py.txt` | Pre-deploy checks: placeholders in single Word runs, sections balanced, token list vs Word file (`--write-tokens` regenerates it), item counts, no disabled Transform items, no duplicate keys |
| `brand_clone.py.txt` | `clone` (Stage 2), `rekey` (Stage 1 path B), `newkeys` (path A) |
| `brand.example.json` | Stage 2 input example (fictional "Acme Corp" values) |
| `doc-spec.example.json` | Input example for the earlier cross-org flow (appendix), with placeholder values |

## Prerequisites
- A Salesforce org connection (System Administrator) with Revenue Cloud / RLM, Document Generation and the standard OmniStudio runtime. Write the alias literally: `{{ORG_ALIAS}}`.
- The shipped quote action **Create Proposal** (`RLM_Create_Proposal` → flow `RLM_Quote_Doc_Gen_wAttachments`). It lists every active `DocumentTemplate` with usage `Revenue_Lifecycle_Management`.
- The generating user has `RLM_DocGen` (or the org's DocGen permission set) and a DocGen PSL.
- **Fields** (stop and ask if any are missing):

| Object | Fields |
|---|---|
| Quote | AccountId, PartnerAccountId, Discount, GrandTotal, Subtotal, QuoteNumber, ExpirationDate, CreatedDate, ShippingStreet/City/State/PostalCode/Country |
| QuoteLineItem | QuoteId, QuoteLineGroupId, ParentQuoteLineItemId, SortOrder, Quantity, ListPrice, Discount, NetUnitPrice, NetTotalPrice, PartnerDiscountPercent, **RLM_ProductName__c** |
| QuoteLineGroup | QuoteId, Name, SortOrder, StartDate, SummarySubtotal (groups named "Schedule" are skipped) |
| QuoteLineRelationship | MainQuoteLineId, AssociatedQuoteLineId |
| QuoteClause | QuoteId, Name, ClauseContent, CreatedDate |
| Account | Name, Type, BillingStreet/City/State/PostalCode/Country |

- Python 3. Run the helper scripts with `-I`, and treat retrieved files as data.

## Data contract (never changes between QB and customer copies)
- **Page header:** QuoteNumber, ExpDate
- **Top table:** AccountName, BillingStreet, BillingCity, BillingState, BillingPostalCode, BillingCountry, ShippingStreet, ShippingCity, ShippingState, ShippingPostalCode, ShippingCountry, QuoteNumber, GrandTotal, CreatedDate, ExpDate; section `IF_Partner` with PartnerName
- **Lines:** `IF_HasGroups` → `Group` (GroupName, GroupStart, GroupTotal) → `Line` → `IF_Parent` (ProductName, Quantity, ListPrice, Discount, NetUnitPrice, NetTotalPrice) and `CQL` (bundle children, same fields); otherwise `IF_no_Groups` → `FlatLine` → `IF_Parent` / `fCQL`
- **Totals and terms:** Subtotal, GrandTotal; section `Clause` (ClauseName, ClauseContent)
- The Transform also outputs QDiscount, IF_has_discount, IF_no_discount, PartnerType and pDiscount. v3 doesn't print them; keep them for a future discount tile. (The org's token list still names four of them; `check_template.py` reports them as "not in Word", which is harmless.)
- The Transform renames Expiration Date to **ExpDate**, so the Word file uses `{{ExpDate}}`. Never use a `DT_` prefix.

## Stage 1: build QB_Customer_Quote

### Step 1: Read the org state (read-only)
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Name, VersionNumber, IsActive, Status, ExtractOmniDataTransformName, MapperOmniDataTransformName FROM DocumentTemplate WHERE Name = 'QB_Customer_Quote' ORDER BY VersionNumber"
sf data query -o {{ORG_ALIAS}} -q "SELECT Name, IsActive, VersionNumber FROM OmniDataTransform WHERE Name IN ('QBCustomerQuoteExtract','QBCustomerQuoteTransform')"
for o in Quote QuoteLineItem QuoteLineGroup QuoteLineRelationship QuoteClause Account; do sf sobject describe -s $o -o {{ORG_ALIAS}} --json > desc_$o.json; done   # compare with the field table (python)
```
If QB_Customer_Quote exists, retrieve its active version (`DocumentTemplate:QB_Customer_Quote_<n>`) and both mappers into `current/`, then compare:
```bash
cmp current/force-app/main/default/documentTemplates/QB_Customer_Quote_<n>.dt <recipe>/golden-QB_Customer_Quote.docx && echo "Word file is current"
python3 -I check_template.py current/.../QB_Customer_Quote_<n>.dt --extract current/.../QBCustomerQuoteExtract_1.rpt-meta.xml --transform current/.../QBCustomerQuoteTransform_1.rpt-meta.xml --expect-extract 70 --expect-transform 68
```

| Org state | Path |
|---|---|
| No QB template or mappers | **A** |
| Template and mappers exist but differ (counts, disabled items, a clone of a shipped template) | **B** |
| Mappers pass (70/68, none disabled) and only the Word file differs | **C** |
| Word file identical and mappers pass | **Nothing to deploy.** Record "QB_Customer_Quote already current" in the ledger and go to Step 4 |

### Step 2: Prepare the files and check them
```bash
W=<work>/rc50; D=$W/force-app/main/default; mkdir -p $D/omniDataTransforms $D/documentTemplates && cd $W
echo '{"packageDirectories":[{"path":"force-app","default":true}],"sourceApiVersion":"66.0"}' > sfdx-project.json
cp <recipe>/golden-QB_Customer_Quote.docx $D/documentTemplates/QB_Customer_Quote_1.dt
cp <recipe>/golden-QB_Customer_Quote.dt-meta.xml $D/documentTemplates/QB_Customer_Quote_1.dt-meta.xml   # then set <uniqueName>QB_Customer_Quote_1</uniqueName>, <versionNumber>1</versionNumber>
```
- **Path A:** `python3 -I brand_clone.py newkeys <recipe>/golden-QBCustomerQuoteExtract_1.rpt-meta.xml $D/omniDataTransforms/QBCustomerQuoteExtract_1.rpt-meta.xml`, and the same for the Transform. The source record Ids on the items can stay; a fresh org tolerates them (proven in a customer-brand run).
- **Path B:** `python3 -I brand_clone.py rekey <golden> current/<same mapper> $D/omniDataTransforms/<same file>` for each mapper. It gives each item the target item's record Id (matched by field, formula and sequence), new global keys, and keeps the target's header settings (output file name, security flag). Items without a match lose their Id and are created.
- **Path C:** only the `.dt` and its meta. Keep the existing version's `uniqueName` pattern; the deploy creates version N+1.

Then:
```bash
python3 -I check_template.py $D/documentTemplates/QB_Customer_Quote_1.dt --meta $D/documentTemplates/QB_Customer_Quote_1.dt-meta.xml --extract $D/omniDataTransforms/QBCustomerQuoteExtract_1.rpt-meta.xml --transform $D/omniDataTransforms/QBCustomerQuoteTransform_1.rpt-meta.xml --expect-extract 70 --expect-transform 68
sf project deploy start -o {{ORG_ALIAS}} -d force-app --dry-run -w 20
```
Both must pass.

### Step 3: Deploy and activate (mappers first)
- **Path B/C only:** first set the active template version to `IsActive = false, Status = 'Draft'` ("Inactive" is not a valid status). Path B also deactivates both mappers.
- Deploy the mappers, then the template:
```bash
sf project deploy start -o {{ORG_ALIAS}} -d force-app/main/default/omniDataTransforms -w 20
sf project deploy start -o {{ORG_ALIAS}} -d force-app/main/default/documentTemplates -w 20
```
- Everything lands **inactive / Draft**. Activate the mappers, then the newest template version (Apex in Appendix A, Steps 5–6). The previous template version becomes **Archived**.
- Confirm:
  - item counts in the org are exactly **70 / 68** (fewer = dropped items; more = duplicates);
  - both mappers are active;
  - exactly one template version is Active;
  - the template file sits in the DocGen content library, shared to all users (`ContentDocumentLink.LinkedEntity.Type` = `058`).
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT OmniDataTransformation.Name, COUNT(Id) n FROM OmniDataTransformItem WHERE OmniDataTransformation.Name IN ('QBCustomerQuoteExtract','QBCustomerQuoteTransform') GROUP BY OmniDataTransformation.Name"
```

### Step 4: Two-quote test (Create Proposal)
Run **Create Proposal** → QB_Customer_Quote on:
- (a) a **bundle quote with clauses and a discount**;
- (b) a **quote with a partner** (`Quote.PartnerAccountId` set).

Generation, polling and the PDF download are in Appendix A, Step 8. Check:
- the logo, and the blue rules under the page header and the four section headings;
- Bill To / Ship To, Quote Date and Expires;
- the Partner line (quote b only);
- bundle children indented with a dash;
- Grand Total equal to the quote's;
- Terms and Conditions, Special Terms and Definitions present;
- e-sign markers present;
- no raw `{{…}}` left.

Reference results (source demo org):

| Quote | Result |
|---|---|
| Coralbay Technologies 00000031 | 34.03% discount, **$442,000** grand total, bundle children, two special terms |
| Harbor View Hotels 00000078 | Partner "Cloud Distributors", Quote Date 12/14/2026, **$97,422** grand total |

In an RC-00 run, use the storyline quotes instead (Coralbay for a, a partner quote for b), and record the PDFs' ContentVersion Ids in the ledger.

## Stage 2: customer-branded copy (optional)

### Step 5: Inputs
Customer prefix (e.g. `AC`); a wide PNG logo with a transparent background; brand colours (primary/dark, accent, optional light); seller details (company, tagline, address, business number); optional replacement Terms and Definitions text. Take them from the brief, or from the customer's website **confirmed with the user** before use.

### Step 6: Clone
Retrieve the **active** QB_Customer_Quote and both QB mappers from the same org (Stage 1 output), or use the golden files directly when Stage 1 deployed them unchanged. Point `brand.json` at them (see `brand.example.json`), then:
```bash
python3 -I brand_clone.py clone brand.json
```
The script:
1. renames the template, the mapper names inside the template, the mapper name on every item, and the unique names (`_1`);
2. gives every item a new global key and **removes the item record Ids**, so the new mappers don't point at the QB records;
3. sets the template meta to Draft (it deploys inactive anyway);
4. re-brands only these surfaces:

| Element | Where | QB value | Replaced with |
|---|---|---|---|
| Logo | Page header, inline image, 549 × 101 px (≈ 1.80 × 0.33 in) | QuantumBit logo | Your PNG at the same height, width from its aspect ratio; image description updated. It's inline, so no position shift is needed |
| "Proposal" and "QuantumBit Solutions" | Page header, top table | #4C94D8 | `colors.primary` |
| Section rules | Header rule; Terms, Special Terms, Definitions, Signatures (paragraph bottom borders, 0.75 pt) | #4F81BD | `colors.accent` |
| Group band | First row of each group table | #182352 | `colors.dark` |
| Column header row | Line tables | #7F7F7F, white text | `colors.neutral` (or keep) |
| Shading | Parent rows #F4F6F8; Bill To band and Grand Total #EFEFEF | light greys | `colors.light` (or keep) |
| Seller block | Top table, right column | QuantumBit Solutions / A Smartbyte Company / Techno Drive, Suite 800, 250 2nd Street SW, Chicago, IL 60640, United States / Business # 834181141RT0001 | `text` map (exact run text → new text) |
| Legal text | Terms and Conditions, Definitions | Generic MSA text | Keep, or add the paragraphs to `text` |

Colours are replaced case-insensitively, with or without `#`, in the body, header, footer and styles. The script prints how many old colours remain (must be **none**) and how many text replacements hit.

### Step 7: Check, deploy, activate, test
```bash
python3 -I check_template.py force-app/main/default/documentTemplates/<PFX>_Customer_Quote_1.dt --meta …dt-meta.xml --extract …<PFX>CustomerQuoteExtract_1.rpt-meta.xml --transform …<PFX>CustomerQuoteTransform_1.rpt-meta.xml --expect-extract 70 --expect-transform 68
```
Then deploy and activate as in Step 3 (path A, new names). Confirm **both** QB_Customer_Quote and `<PFX>_Customer_Quote` appear in Create Proposal, and run the two-quote test on the customer template. Validated end to end with a throwaway prefix in the source demo org (validate-only deploy, Dec 2026).

## Known gotchas
| Issue | Handling |
|---|---|
| Deploys land inactive / Draft | Activate after deploy: mappers first, then the template. Use `Draft`, never `Inactive` |
| Redeploy creates a new template version | Set the old version to Draft first, then activate the new one; the old one becomes Archived |
| Same-named mappers in source and target | Path B (`rekey`) |
| Blank Quote Date | The CreatedDate Transform item was disabled; the golden Transform has it enabled. `check_template.py` fails on any disabled item |
| Placeholders split by Word | Merge the runs so each placeholder is one run (`check_template.py` lists them) |
| Tables too wide after pasting from another document | Scale table and column widths to the text width (9,360 twips with 1-inch margins) |
| Divider lines | Paragraph bottom borders, not floating shapes; shapes inside repeating sections render unreliably |
| Subtotal higher than Grand Total | Subtotal is the pre-discount Quote Subtotal; expected on discounted quotes |
| Negative discount on uplift or ramp quotes | Comes from Quote Discount; present it as is |
| PDF download for review | Base64 through Apex debug output (Appendix A, Step 8.3); a direct download is blocked |
| Shipped RLM templates use different, often inactive mappers | Not used by v3. If you must brand a shipped template, read its mapper names from the template (Appendix A, Step 0b) |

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

## Verification
- `check_template.py` passes on what you deployed.
- Org counts 70 / 68; both mappers active; one Active template version per template.
- Create Proposal lists QB_Customer_Quote (and `<PFX>_Customer_Quote` after Stage 2).
- `DocumentGenerationProcess.Status = Success` for both test quotes, with the checks in Step 4.

## Version history
- **v3 (Dec 2026):** two-stage design; golden assets from the source demo org; `check_template.py`, `brand_clone.py`; spec `proposal.template` replaces `proposal.clone`.
- v2: cross-org clone and rebrand of any template (Appendix A).

---

# Appendix A: legacy cross-org clone flow (v2)
Use this only to copy a template that is **not** QB_Customer_Quote from another org. Its activation (Step 5), version swap (Step 6), demo data (Step 7) and Create Proposal / PDF steps (Step 8) also apply to v3.

### A. Steps

#### Step 0: Discover (read-only, both orgs)
```bash
# Source: find the template; note the ACTIVE version and its two mapper names
sf data query -o {{SOURCE_ORG}} -q "SELECT Id, Name, VersionNumber, IsActive, Status, Type, UsageType, TokenMappingType, TokenMappingMethodType, DocumentGenerationMechanism, ExtractOmniDataTransformName, MapperOmniDataTransformName FROM DocumentTemplate WHERE Name LIKE '{{SOURCE_TEMPLATE}}%'"
sf org list metadata -m DocumentTemplate -o {{SOURCE_ORG}} --json | python3 -I -c "import json,sys;[print(r['fullName']) for r in json.load(sys.stdin)['result']]"
sf org list metadata -m OmniDataTransform -o {{SOURCE_ORG}} --json | python3 -I -c "import json,sys;[print(r['fullName']) for r in json.load(sys.stdin)['result']]"
# Target: collisions must be 0
sf org list metadata -m OmniDataTransform -o {{TARGET_ORG}} --json | python3 -I -c "import json,sys;print([r['fullName'] for r in json.load(sys.stdin)['result'] if r['fullName'].startswith('{{TARGET_PREFIX}}')])"
sf data query -o {{TARGET_ORG}} -q "SELECT COUNT() FROM DocumentTemplate WHERE Name='{{TARGET_TEMPLATE}}'"
```
- Metadata full names carry a version suffix: `SRC_Customer_Quote_1`, `SRCCustomerQuoteExtract_1`. Ignore `...Copy<digits>_1` mappers and draft versions; retrieve the **active** version.
- `DocumentTemplate` has no `TargetObject` column; use `TargetTokenObject`. Describe the object if a column is rejected.

#### Step 0b (no source org): reuse a shipped template
Shipped RLM templates (for example `RLM_Sales_Proposal_Document`, `RLM_QuoteProposal`) are already active, and Create Proposal lists them. To brand one, retrieve it plus **the mappers it actually names**. Read them from the template; don't assume them:
```bash
sf data query -o <TARGET_ORG> -q "SELECT Name, ExtractOmniDataTransformName, MapperOmniDataTransformName, Status FROM DocumentTemplate WHERE Name LIKE 'RLM%' AND IsActive = true"
```
In QuantumBit orgs, `RLM_QuoteProposal` uses `RLMQuoteExtractBasic` / `RLMQuoteTransformBasic`; only `RLM_Sales_Proposal_Document` uses `RLMQuoteProposalExtract` / `RLMQuoteProposalTransform`. The shipped mappers are often **inactive** (all four were, in a Dec 2026 run). The shipped template still generates, but activate your cloned mappers in Step 5. Then continue from Step 1 with source = target org. Clone it; never edit the shipped template in place.

#### Step 1: Retrieve the source into an isolated project
```bash
mkdir -p {{WORK}}/src/force-app && cd {{WORK}}/src
echo '{"packageDirectories":[{"path":"force-app","default":true}],"sourceApiVersion":"66.0"}' > sfdx-project.json
sf project retrieve start -o {{SOURCE_ORG}} -m "DocumentTemplate:{{SOURCE_TEMPLATE}}_{{SOURCE_VERSION}}" -m "OmniDataTransform:{{SOURCE_EXTRACT}}_1" -m "OmniDataTransform:{{SOURCE_TRANSFORM}}_1"
```
You get `documentTemplates/<T>_1.dt` (the .docx binary), `<T>_1.dt-meta.xml` (token list, mapper names, usage type) and two `omniDataTransforms/*.rpt-meta.xml` files.

#### Step 2: Check every field the extract reads exists in the target
Parse the extract items (`inputObjectName`, `inputFieldName`, `filterValue`) and list the objects and fields. For the source/target template they are:

| Object | Fields |
|---|---|
| Quote | Id, AccountId, PartnerAccountId, Discount, GrandTotal, QuoteNumber, ExpirationDate, CreatedDate |
| QuoteLineItem | QuoteId, QuoteLineGroupId, SortOrder, Discount, ListPrice, NetUnitPrice, NetTotalPrice, Quantity, PartnerDiscountPercent, ParentQuoteLineItemId, **RLM_ProductName__c** |
| QuoteLineGroup | QuoteId, Name, SortOrder, SummarySubtotal, StartDate (groups named like 'Schedule' are filtered out) |
| QuoteLineRelationship | MainQuoteLineId, AssociatedQuoteLineId |
| QuoteClause | QuoteId, Name, ClauseContent, CreatedDate |
| Account | Name, Type, BillingStreet, BillingCity, BillingState, BillingPostalCode |

```bash
for o in Quote QuoteLineItem QuoteLineGroup QuoteLineRelationship QuoteClause Account; do sf sobject describe -s $o -o {{TARGET_ORG}} --json > /tmp/d_$o.json; done
# then python: compare each object's field names against the table above; any MISSING field = stop and ask (create it, or remove the mapper item and its token)
```

#### Step 3: Rename into a target project (new global keys)
```bash
mkdir -p {{WORK}}/ac/force-app/main/default/{documentTemplates,omniDataTransforms}
# copy + rename files: <SOURCE_TEMPLATE>_1.dt -> {{TARGET_TEMPLATE}}_1.dt (+ -meta.xml), <SOURCE_EXTRACT>_1.rpt-meta.xml -> {{TARGET_EXTRACT}}_1.rpt-meta.xml, same for transform
```
```python
# python3 -I rename.py <target default dir>
import sys, re, uuid, glob
d = sys.argv[1]
RENAME = {"{{SOURCE_EXTRACT}}": "{{TARGET_EXTRACT}}", "{{SOURCE_TRANSFORM}}": "{{TARGET_TRANSFORM}}", "{{SOURCE_TEMPLATE}}": "{{TARGET_TEMPLATE}}"}
for f in glob.glob(d + '/omniDataTransforms/*.xml') + glob.glob(d + '/documentTemplates/*.xml'):
    x = open(f).read()
    for a, b in RENAME.items(): x = x.replace(a, b)
    x = re.sub(r'<globalKey>[^<]+</globalKey>', lambda m: f'<globalKey>{uuid.uuid4()}</globalKey>', x)   # never reuse source keys
    open(f, 'w').write(x)
```
Do not touch the token list, formulas or field paths.

#### Step 4: Rebrand the Word file (python, no Word needed)
1. **Inventory first.** List `word/media/*` and their use (`word/_rels/*.rels` → `r:embed`). Count colour hex values across `word/*.xml` (`w:color`, `w:fill`, `srgbClr`) to find the accent and light shading. Grep for the source brand name, which also appears in image `descr` alt text. In AX: `image2.png` = header logo (200×200, anchored), `image1/3.png` = orange icons, `#FB5F27` accent, `#FFE1D6` shading. The header divider is theme `accent1` (`#4F81BD`) in `word/theme/theme1.xml`.
2. **Logo.** The header slot is square, but customer logos are usually wide. Make a **light** version: dark-background pixels become transparent, white wordmark becomes dark `#1A1A1A`, and the brand-colour pixels stay. Crop it to the bounding box, then in `word/header1.xml`:
   - set `<wp:extent>` and `<a:ext>` to height `365760` EMU (0.4 in), with width = height × logo aspect ratio
   - because the anchor's `posOffset` is the **left** edge, shift `positionH posOffset` left by `(newCx - oldCx)` and `positionV posOffset` down by `(oldCy - newCy)/2`, otherwise the logo is clipped at the page edge
   - replace the old brand name in `descr`
3. **Icons.** Recolour pixels where `r > g + 40` to the brand colour, keeping alpha.
4. **Colours.** Replace the accent and shading hex values in every `word/*.xml`, and set theme `<a:accent1><a:srgbClr val=...>` to the brand colour. Hex values also hide in **VML attributes** (`strokecolor="#173a67"`, `fillcolor="#…"`, `color="#…"`) and appear with or without `#` and in any case. Use a case-insensitive pattern that covers all of them, e.g. `re.sub(r'(?i)(#?)173a67', r'\g<1>0176D3', xml)`, and recount afterwards.
5. Re-zip with the original entry order (`zipfile`, `ZIP_DEFLATED`, write each `ZipInfo` back). Validate with `python-docx` (`docx.Document(path)`) and confirm 0 occurrences of the old colours and brand name.

```python
# core of the rebrand (example values)
import zipfile, io, re
from PIL import Image
BRAND = (0x1F, 0x6F, 0xEB)
def light_logo(path, scale=4):
    L = Image.open(path).convert('RGBA'); L = L.resize((L.width*scale, L.height*scale), Image.LANCZOS); p = L.load()
    for y in range(L.height):
        for x in range(L.width):
            r, g, b, a = p[x, y]; mx = max(r, g, b)
            p[x, y] = (*BRAND, mx) if mx - min(r, g, b) > 60 else (0x1A, 0x1A, 0x1A, mx)
    L = L.crop(L.getbbox()); o = io.BytesIO(); L.save(o, 'PNG'); return o.getvalue(), L.size
```

#### Step 5: Deploy, then activate (data mappers first)
```bash
cd {{WORK}}/ac
sf project deploy start -o {{TARGET_ORG}} -d force-app/main/default/omniDataTransforms
sf project deploy start -o {{TARGET_ORG}} -d force-app/main/default/documentTemplates
```
Both deploy **inactive**, and the template deploys as `Draft`, even though the meta says `isActive true`. A template status of `Inactive` is invalid; an unactivated template is `IsActive = false, Status = 'Draft'`. Activate them with anonymous Apex:
```apex
List<OmniDataTransform> m = [SELECT Id FROM OmniDataTransform WHERE Name IN ('{{TARGET_EXTRACT}}','{{TARGET_TRANSFORM}}')];
for (OmniDataTransform x : m) x.IsActive = true; update m;
DocumentTemplate t = [SELECT Id FROM DocumentTemplate WHERE Name = '{{TARGET_TEMPLATE}}' ORDER BY VersionNumber DESC LIMIT 1];
t.IsActive = true; t.Status = 'Active'; update t;
```
Check that the file sits in a **content library**, so non-admins can generate. `ContentDocumentLink.LinkedEntity.Type` should be `058` (a library), the same as the shipped templates:
```bash
sf data query -o {{TARGET_ORG}} -q "SELECT LinkedEntity.Type, Visibility FROM ContentDocumentLink WHERE ContentDocumentId IN (SELECT ContentDocumentId FROM DocumentTemplateContentDoc WHERE DocumentTemplate.Name='{{TARGET_TEMPLATE}}')"
```

#### Step 6: Re-deploying after a change creates a NEW version
An active template can't be edited, so set it to `IsActive=false, Status='Draft'` first, then redeploy. The redeploy creates **version N+1 as Draft**, while version N keeps the old file. Then swap:
```apex
List<DocumentTemplate> ts = [SELECT Id, VersionNumber FROM DocumentTemplate WHERE Name='{{TARGET_TEMPLATE}}' ORDER BY VersionNumber];
DocumentTemplate prev = ts[ts.size()-2], cur = ts[ts.size()-1];
prev.IsActive = false; prev.Status = 'Draft'; update prev;   // 'Inactive' is NOT a valid Status; the platform archives it
cur.IsActive = true;  cur.Status = 'Active'; update cur;
```
Expect the previous version to end as `Archived`.

#### Step 7: Prepare demo data so every block renders
- **Partner block** (`IF_Partner`): set `Quote.PartnerAccountId` to an existing Partner account (Type Partner, IsPartner true). This doesn't affect pricing or approvals.
- **Expiration Date** in the header: set `Quote.ExpirationDate`.
- **Special terms** (`Clause`): add `QuoteClause` rows if you want to show them.
- **Grouped layout** (`IF_HasGroups`): quotes with QuoteLineGroups (for example yearly ramp groups from a guided quote) render one section per group. Quotes without groups use the flat layout.

#### Step 8: Test through Create Proposal (browser)
The OmniStudio Apex namespace (`omnistudio.DRGlobal`) isn't available on the standard runtime, so test the way a rep would:
1. Open `/lightning/r/Quote/<QuoteId>/view` → **Create Proposal** → the **Document Template** combobox → choose `{{TARGET_TEMPLATE}}` → **Next**.
2. Poll the generation request; the first run took about 2–3 minutes and later ones about 30–60 s:
```bash
sf data query -o {{TARGET_ORG}} -q "SELECT Id, Status, ResponseText FROM DocumentGenerationProcess ORDER BY CreatedDate DESC LIMIT 1"
# Status InProgress -> Success; ResponseText = "<docx ContentVersionId>,<pdf ContentVersionId>"
```
3. **Download the PDF.** Direct REST download of `VersionData` is blocked through the proxy (403), and a text download corrupts the binary. Pull it base64-encoded through Apex debug output in 20,000-char chunks, then decode. Note that the log HTML-escapes `|` as `&#124;`:
```apex
ContentVersion v = [SELECT VersionData FROM ContentVersion WHERE Id = '<pdf ContentVersionId>'];
String s = EncodingUtil.base64Encode(v.VersionData);
Integer n = 0; for (Integer i = 0; i < s.length(); i += 20000) { System.debug('B64|' + n + '|' + s.substring(i, Math.min(i + 20000, s.length()))); n++; }
System.debug('B64END|' + n);
```
```python
# python3 -I: run the apex with --json, then
l = json.load(open('/tmp/b64.json'))['result']['logs'].replace('&#124;', '|')
parts = {int(m.group(1)): m.group(2) for m in re.finditer(r'B64\|(\d+)\|([A-Za-z0-9+/=]+)', l)}
open(out, 'wb').write(base64.b64decode(''.join(parts[i] for i in sorted(parts))))
```
4. Read the PDF and check the items in Verification. If something is off (logo clipped, wrong colour, blank field), fix it in the work copy and redo Steps 6 and 8.
5. Test on two quotes: a simple quote with a partner, and a bundle quote with groups. Generated files attach to the quote; tell the owner of any quote you didn't create.

### Verification
- `OmniDataTransform` rows for both target mappers have `IsActive = true`.
- `DocumentTemplate {{TARGET_TEMPLATE}}`: exactly one version `Active`, `UsageType = Revenue_Lifecycle_Management`, with the target mapper names.
- The template appears in the Create Proposal **Document Template** list.
- `DocumentGenerationProcess.Status = Success` with two ContentVersion ids (docx and pdf).
- The PDF shows:
  - the customer logo, fully visible
  - brand colours, with no source colours left
  - customer name and address
  - the Partner block when PartnerAccountId is set
  - Discount % and Grand Total equal to the quote
  - one row per quote line, with bundle children indented ("—") under the parent and included entitlements at $0
  - group sections when QuoteLineGroups exist
  - no literal `{{…}}` tokens
- Reference results from the source run: a partner quote at 65% ($13,125) and a 3-year bundle ramp quote ($135,459) matched their quotes exactly.

### Troubleshooting

#### Issue: Deployed template and mappers are inactive / template is Draft
**Cause:** The deploy ignores `isActive`/`status` for these records.
**Fix:** Activate them with Apex (Step 5), mappers first.

#### Issue: After redeploying, the old document still generates
**Cause:** The redeploy created version N+1 as Draft, and version N is still active.
**Fix:** Swap versions (Step 6).

#### Issue: `bad value for restricted picklist field: Inactive` on DocumentTemplate.Status
**Fix:** Use `Status='Draft'` with `IsActive=false`. The platform archives the old version.

#### Issue: Logo cut off at the right edge of the header
**Cause:** A wider extent grows rightwards from an anchor positioned for a narrow square.
**Fix:** Shift `positionH posOffset` left by the width increase (Step 4.2).

#### Issue: A divider or line keeps the old colour
**Cause:** It uses a theme colour (`accent1`), not a hex in document.xml.
**Fix:** Change `<a:accent1>` in `word/theme/theme1.xml`.

#### Issue: Discount tile shows a negative % (for example -5.399%)
**Cause:** The template prints `Quote.Discount`. Level/ramp uplifts make it negative.
**Fix:** Present it as is, or change the transform formulas `IF_has_discount` / `IF_no_discount` to test `QDiscount > 0` instead of `ISNOTBLANK(QDiscount)`.

#### Issue: `omnistudio.DRGlobal` compile error when testing the mappers from Apex
**Cause:** Standard OmniStudio runtime, with no managed namespace.
**Fix:** Test through Create Proposal (Step 8).

#### Issue: PDF download returns 403, or the PDF is corrupt
**Fix:** Use the base64-through-Apex method (Step 8.3).

#### Issue: Expiration Date or Partner blank in the PDF
**Cause:** No data on the quote. The tokens are fine.
**Fix:** Step 7.

### Notes
- Naming: `<PREFIX>_Customer_Quote` for the template, and `<PREFIX>CustomerQuoteExtract` / `<PREFIX>CustomerQuoteTransform` for the mappers (no underscore, matching the source convention).
- The source org is only retrieved from. Record the source template version you copied.
- This template's useful patterns are its conditional sections (`IF_Partner`, `IF_HasGroups`/`IF_no_Groups`, `IF_Parent`, `IF_has_discount`). They are driven by Transform formulas such as `IF(ISNOTBLANK(PartnerName),true,false)`, so the Word file needs no logic.
- Rollback: deactivate and delete the template (all versions) and both mappers. Clear any demo data you set (PartnerAccountId, ExpirationDate). Delete generated files from the test quotes.
- Related: the Revenue Cloud Demo Orchestrator (step A3-proposal, mode `clone`) and its branding pattern (logo and colours).
