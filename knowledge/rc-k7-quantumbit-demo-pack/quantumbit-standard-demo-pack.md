# RC-K7 Knowledge · QuantumBit Standard Demo Pack

**Used by:** A0 (spec pre-fill when `demo.type = standard`), A2 (verify-and-augment catalog), A3 (RC-30, RC-50, RC-52), A4 (storyline), A5 (RC-22, RC-40, RC-41).
**Companion file:** `quantumbit-demo-spec.json`, an overlay A0 merges onto `demo-spec.template.json` for a standard demo.
**Revenue Cloud line:** RLM v68.0 (Winter '27 / Release 264).

## Sources and how to read this doc

| Tag | Meaning |
|---|---|
| **[doc]** | The user's *QuantumBit Catalog, Products, and Branding* reference (built from the QuantumBit repo data plans, no live org) |
| **[org]** | Verified read-only in the QuantumBit reference demo org, Dec 2026 (queries and metadata retrieve, no changes) |
| **[org≠doc]** | The org differs from the doc. The org value is what a real QuantumBit demo org looks like after use; always re-check the **target** org |

**Golden rule:** a standard demo org already *is* QuantumBit. In standard mode, agents **verify and reuse**. They create only what a selected recipe adds, and never re-create the catalog, price book, bundles, theme or approval flow.

## 1. What a standard QuantumBit org already has

| Area | Baseline | Source |
|---|---|---|
| Catalogs | `CAT-QB-HW` QuantumBit Hardware, `CAT-QB-SFT` QuantumBit Software, `CAT-QB-SRV` QuantumBit Services (all Sales) | [doc] [org] |
| ~~Extra catalog~~ | `QBD_CAT` QuantumBit Quantum Cloud was seen on Dec 11 but is **not baseline**: it came from the separate QB Admin Demo build, whose reset deletes it (see section 10) | [org, later removed] |
| Categories | 18 QB categories, all navigational; Network Adapter under PCIe; software categories sorted 10–100 | [doc] [org] |
| Products | ~319 `Product2` (doc: 314/316); 278 selling-model options; 105 category assignments | [org≠doc] |
| Selling models | One-Time, Evergreen Monthly / Quarterly / Semi-Annual / Annual, Term Monthly, Term Based - Quarterly / Semi-Annual, Term Annual (all Active, term 1) | [doc] [org] |
| Price book | **Standard Price Book** only; ~1,870 entries in 7 currencies (USD corporate; AUD CAD CHF EUR GBP JPY) | [doc] [org] |
| Adjustment schedules | Standard Attribute Based Adjustment (active), Standard Bundle Based Adjustment (active), Standard Price Adjustment Tier (inactive) | [doc] [org] |
| Classifications | 18; `PC-QB-SOFTWARE` is Draft, the rest Active | [doc] [org] |
| Attributes | 39 attribute definitions, 18 attribute categories, 6 ramp segments | [doc] [org] |
| Bundles (named) | `QB-QRack-750`, `QB-BDL-R750`, `QB-BDL-SRVC`, `QB-BDL-STND`, `QB-COMPLETE`, plus OmniRack DC42 (`PROD-455868158`) | [doc] [org] |
| Pricing procedures | `RLM_DefaultPricingProcedure` (+ discovery, rating, recalc, distribution, PRM DISTI) and org-added `QuantumBitPCM`, `QuantumBitBundle`, `QuantumBitComplete`, `Server2` | [doc] [org] |
| Decision tables | 45 active, including `RLM_ProductQualification`, `RLM_ProductCategoryQualification`, `RLM_Channel_Program_Level_Partner`, `RLM_CostBookEntries` | [org] |
| Approvals | `RLM_Quote_Smart_Approval` **Active** (ApprovalWorkflow), with the data subflow `RLM_Quote_Approval_Data`; see RC-K12 | [doc] [org] |
| Quote fields | `RLM_Payment_Terms__c` (Net 30/45/60/90), `RLM_TermMonths__c`, `RLM_EndDate__c`, `RLM_Approval_Level__c`, `RLM_Approval_Status__c`, `RLM_Discount_Percent__c`, seller-address fields | [org] |
| Quote actions | `RLM_Create_Proposal`, `RLM_Submit_for_Approval` (Quote); `RLM_New_Quote`, `RLM_CreateQuoteFromRenewalOpp`, `RLM_ConsolidateRenewalOpportunities` (Opportunity) | [org] |
| Lifecycle flows | `RLM_CreateContractFromQuote`, `RLM_CreateOrdersFromQuote`, `RLM_Submit_Order_on_Activation`, `RLM_ARC_Assets`, `RLM_Auto_Renew`, `RLM_CreateQuoteFromRenewalOpp` (all Active) | [org] |
| Document templates | `RLM_QuoteProposal`, `RLM_QuoteProposal_CS`, `RLM_Sales_Proposal_Document`, `RLM_InvoiceTemplate` (Active) | [org] |
| Data | ~99 accounts, ~243 opportunities, **0 orders, 0 lifecycle assets**, 2 draft quotes, 1 draft contract | [org] |

### Not present in a baseline org (the recipes add these)

| Missing | Added by | Source |
|---|---|---|
| RevCloud self-org callout stack (`RevCloud`, `SelfOrgOAuthEC`, `SelfOrgNC`) | RC-10 | [org] |
| Product discovery classes (`RLM_ProductDiscoveryService`, `RLM_DiscoveryPbeService`, …) | **Gap G-08**. RC-32/RC-35 stop if they're missing (see RC-K11) | [org] |
| `Product2.SOW_Scope__c`, family `Labor` | RC-52 prep (section 6) | [org] |
| Clause sets and category | **0 `DocumentClauseSet` rows** (doc lists 20 from the CLM plan). RC-40 builds its **own** category `QB_Commercial_Terms` and set. Never use `QBD_Commercial_Terms`: it belongs to the QB Admin Demo build, and that build's reset deletes it (section 10) | [org≠doc] |
| Quote clause checkboxes (`Auto_Renewal_Clause__c`, `Include_Limitation_Clause__c`) | RC-40 / A5 | [org] |
| Guided Quote button (`QB_Guided_Quote`, `RepriceQuoteAction`, `QB_GuidedQuoteBuilder`) | RC-30; the standard `quotingAI` subflows it uses are already present | [org] |
| Lifecycle-managed assets and orders | RC-00S storyline | [org] |

## 2. Branding (reference; RC-50 v3 no longer needs it for standard demos)

| Property | Value | Source |
|---|---|---|
| Active theme (`LightningExperience.settings` → `activeThemeName`) | **QuantumBitSLDSv2** (label "QuantumBit SLDSv2") | [doc] [org] |
| Branding set | `LEXTHEMINGQuantumBitSLDSv2` | [doc] [org] |
| `BRAND_COLOR` | `#0176D3` | [doc] [org] |
| `HEADER_BACKGROUND_COLOR` | `#FFFFFF` | [doc] [org] |
| `BRAND_IMAGE` | `/file-asset/RLM_quantumBit_rectangle?v=1` → content asset `RLM_quantumBit_rectangle` | [doc] [org] |
| Square logo | content asset and static resource `RLM_quantumBit_logo_sq` (product `DisplayUrl`) | [doc] [org] |
| Other assets in org | `RLM_quantumBit_banner`, `RLM_QuantumBit`, `quantumBit_rectangle_clean`, `Q_Logo` | [org] |
| Older theme (not active) | `QuantumBit` / `LEXTHEMINGQuantumBit`, `BRAND_COLOR #173a67` | [doc] [org] |

**Standard demos (v2.2):** RC-50 Stage 1 deploys QB_Customer_Quote as is, with its own QuantumBit logo and colours, so no branding is resolved. The table above is still useful for RC-81 branding and as a reference.

**Previous method (RC-50 v2, kept for reference):**
1. Retrieve `Settings:LightningExperience`, read `activeThemeName`, then retrieve that theme and its `brandingSet`.
2. Take `BRAND_COLOR` as `brandColor`/`primaryColor`, and the `BRAND_IMAGE` asset name as the logo.
3. Write them to `proposal.branding.resolved`. If the active theme isn't QuantumBitSLDSv2, use what the org says, not this table.
4. **Custom demo:** the user provides the assets, or they are sourced from the website. Never use the org theme.

## 3. Catalog highlights for demo scripts (USD list, Standard Price Book) [org]

| Story | SKU | Product | Selling model → price |
|---|---|---|---|
| Software core | `QB-DB` | QuantumBit Database | Term Annual 12,000 |
| API | `QB-API` | Additional API | Term Annual 15,000 · Term Monthly 1,500 · Evergreen Monthly 2,000 |
| API | `QB-API-PROD` / `QB-API-PREP` | Additional API Prod / Pre-Prod | Term Annual 3,240 |
| API usage | `QB-API-REQT` | API Access Requests (AEH) | Term Annual 45 · Term Monthly 5 |
| Automation | `QB-AUT-CRED` | Additional Automation QB Credits | Term Annual 25 · Term Monthly 2 |
| Data | `QB-DAT-GRPH` | Additional QB DataGraph (500M) | Term Annual 25,000 |
| Gen AI | `QB-GEN-AI-LIC` | QuantumBit Generative AI License | Term Annual 149.99 |
| Subscription | `TEST-SUB` | QuantumBit Subscription | Term Annual 360 · Term Monthly 30 · Evergreen Annual 420 |
| Maintenance | `QB-SUPP-2000` | Software Maintenance | Term Annual 5,400 (fixed price [doc]) |
| HW maintenance | `QB-SUPP-1000` / `QB-SUPP-1005` | Silver / Gold Hardware Maintenance | Term Annual 25,000 / 30,000 |
| Training | `QB-TRN-ESSNTLS` / `QB-TRN-FUND` | Essentials / Fundamentals Training | One-Time 8,500 / 6,500 |
| Services | `QB-SRV-SOW` | Professional Services Scope of Work | One-Time 25,000 |
| Services | `QB-SRV-OG-PSH` | Professional Services Daily Rate | One-Time 250 |
| Hardware | `QB-NovaX150` / `QB-VegaX200` | QB-Accel GPUs | One-Time 9,800 / 15,000 |
| Hardware bundle | `QB-BDL-R750` / `QB-QRack-750` | PowerSwerve R750 / Q-Rack 750 | One-Time 3,899 / 3,980 |
| Rack bundle | `PROD-455868158` | QuantumBit - OmniRack DC42 Series | One-Time 78,495 |

`QB-BDL-CRTL` (Business Critical) and `QB-BDL-ENTR` (Enterprise) sit in the Bundle category but are **not** typed Bundle and have no price entries. Don't quote them. [org]

## 4. Bundles [org]

| Bundle | Groups (min–max) | Defaults |
|---|---|---|
| `QB-COMPLETE` QuantumBit Complete Solution (Software catalog; Term Annual/Monthly, Evergreen Monthly, One-Time at 0) | Software · Add-Ons · Consumption (1–1) · Training · Services · Maintenance & Support | `QB-API-REQT` ×100, `QB-API-MGMT`, `QB-DB`, `QB-SRV-OG-PSH` ×250 |
| `QB-BDL-STND` QuantumBit Starter | Training (1–1) · Maintenance (1–1) | `QB-TRN-ESSNTLS`, `QB-SUPP-1000` |
| `QB-BDL-SRVC` QuantumBit Services Project | Engineering Resources · Project Management · Solution Architecture | `QB-SRV-PMN` ×8 (**required**), `QB-SRV-SAT` ×8 |
| `QB-BDL-R750` PowerSwerve R750 | Processor · Memory Capacity · Hard Drive · Network Adapter (each 1–1) | E5-2667, 8GB, 1TB NLSAS, X710 Direct Attach |
| `QB-QRack-750` Q-Rack 750 | Computing → Processor (1–2), Cooling (1–2) · Memory · Storage → Hard Drives, SSD (0–4) · PCIe → GPUs, I/O, Networking · Power Supply | Heat sink, 32GB, PowerSafe 2000D |
| OmniRack DC42 (`PROD-455868158`) | Standard Components (10 sub-bundles, all default) | All |

**Bundle rules for agents:** a bundle must be `Type = Bundle` on insert [doc]. In standard mode, A2 never edits these bundles; RC-20B only adds a *new* demo bundle when the spec asks for one.

## 5. Partners (RC-22) [doc] [org]

| Account | Type (org) | Program |
|---|---|---|
| Robot Resellers | Reseller (doc: Partner) | Reseller Program; tiers Platinum 15 / Gold 10 / Silver 5 / Bronze 2 (`RLM_Discount_Rate__c`) [doc] |
| Cloud Distributors | Partner | **Distributor Program** [org≠doc] |

**Partner pricing (RC-22 v2, on by default):** Cloud Distributors **30%**, Robot Resellers **20%** (Type Reseller, but `IsPartner = true`; the loader keys on `IsPartner`), default 20%, `includeTypePartner = false` (it would pick up Foster Partners, Northbridge Health Partners and Probe Partner ZZ in the source demo org).
- The context already has `PartnerAccount__c` → `Quote.PartnerAccountId`, plus the line attributes `PartnerDiscountPercent` and `PartnerUnitPrice`, so skip the context step.
- **Routing:** `RLM_Quote_Pricing_Procedure_Plan` sends quotes whose partner has a billing address to `RLM_PRM_DISTI_Pricing_Procedure` (channel discount, e.g. 10%). Both QuantumBit partners have billing addresses. In the source demo org the **place-API path still applied V2** (30% → 252 on 360) and the DISTI channel table was empty. **Test the UI reprice path too**; if it shows 10%, use a demo partner with no billing address (RC-22 Step 1b).
- **The source demo org (Dec 15):** `RLM_DefaultPricingProcedure` V2 "(Partner Pricing)" active (by deploy), matrix V1 enabled. An orphaned runtime version ("… (QBD Partner Pricing)") from an 11 Dec attempt had to be deleted first.

## 6. Services and labor (RC-52 prep) [org]

Labor products (Family **Services**; RC-52 detects labor by Family **Labor** or by the classification `PC-QB-PS-RESOURCES`):
`QB-SRV-IMP` Implementation Engineer · `QB-SRV-ISE` Integration Specialist Engineer · `QB-SRV-DNE` Data Normalization Expert · `QB-SRV-QAE` Quality Assurance Engineer · `QB-SRV-MEE` Module Extension Engineer · `QB-SRV-PMN` Project Manager · `QB-SRV-PD` Program Director · `QB-SRV-SAT` Solutions Architect · `QB-SRV-OG-PSH` / `QB-SRV-OG-AC-PSH` / `QB-SRV-OG-PM-PSH` daily rates.

Scope products (need `SOW_Scope__c` text): `QB-SRV-SOW`, `QB-BDL-SRVC`, `QB-SRV-QSE` Quick Start Enablement, `QB-SRV-AS` Advisory Services, `QB-INST-1000` Installation and Assembly, training SKUs.

**Required metadata and data before RC-52 runs (A3):**
1. Deploy the `Product2.SOW_Scope__c` long text area field. It is absent in a baseline org.
2. Fill `SOW_Scope__c` on the scope products above (text in `quantumbit-demo-spec.json` → `proposal.sow.servicesProducts`).
3. Labor detection:
   - **Default (classification):** RC-52 treats a line as labor when its product's Family is `Labor` **or** its classification is `SOW_LABOR_CLASSIFICATION` = `PC-QB-PS-RESOURCES`. Leave Family as `Services`.
   - **Don't** change Family to `Labor`: RC-40's Professional Services clause fires on services lines. RC-40 now treats `Services` and `Labor` the same, but changing data is unnecessary.
4. Point `SowQuoteFacts` constants at `CAT-QB-SRV` / `PC-QB-SRVC-SERVICES` and the service attributes `ATTR-QB-PS-ENGOPTIONS`, `ATTR-QB-PSRESOURCELOCATION`, `ATTR-QB-PS-NOTES` [doc].

## 7. RC-30 Guided Quote (QuantumBit), captured from a live demo org

RC-30 deploys the QuantumBit **Guided Quote** flow (`QB_Guided_Quote`, Opportunity action "Guided Quote") as is. Its rules [org, reference demo org, Dec 2026]:

| Question | Effect |
|---|---|
| Solution area: Integration and API (default) / Infrastructure | Infrastructure stops with a hint to use New Quote and the Hardware catalog |
| Scope: Specific (default) / Holistic | Holistic adds `QB-COMPLETE` with its default components (`QB-API-REQT` ×100, `QB-DB`, `QB-API-MGMT`) |
| Automation and workflow? | Yes adds `QB-FLO-STRT` ×1 (Term Annual 24,000) |
| API usage High / Medium / Low | Default API quantity 10 / 5 / 1 |
| Government client? | `QB-API-GOVT` (1,450) instead of `QB-API` (15,000) |
| Term and discount | Start = first of next month, 12 months, discount on every priced line, then a forced reprice |

**Lines come from:** the standard `quotingAI` subflows (present in baseline QB orgs) plus `RepriceQuoteAction`. Since v2.2 the reprice runs **in-org** through `QB_SalesTransactionService` (`RevSalesTrxn`), so no RC-10 is needed; the label `QB_Pricing_Use_Callout = true` switches back to `SelfOrgNC`. `QB_GuidedQuoteBuilder` applies the same rules for agents and the storyline. Price lookups use the opportunity currency (multi-currency orgs).

**Approval hint on the Confirm screen:** 15%+ Manager; 25%+ Manager → Director; 35%+ Manager → Director → VP; plus Finance when payment terms aren't Net 30 (matches section RC-K12 §1).

**Example (Holistic + automation + High + 25%):** year 1 = **114,375** when `QB-COMPLETE` has 3 default components. `QB-API` takes the volume tier at 10 units (10,000), then the 25% discount. **Orgs differ:** the source demo org has **4** defaults (adds Professional Services Daily Rate `QB-SRV-OG-PSH` × 250), giving 7 lines and about USD 161,250 (AUD 230,614.88 on an AUD account). Specific / Medium / 10% on a USD opportunity = **USD 45,000** (`QB-API` × 5 at tier 10,000).

## 8. Storyline (RC-00S), approved by the user (Dec 2026)

| Account (existing) | Scenes |
|---|---|
| **Coralbay Technologies** (Customer, Technology) | S1 Guided Quote (Integration, Holistic, automation, High API usage, 36 months, 15% discount) → S2 ramp ("Build Ramp Schedule", 3 yearly segments) → S3 clauses (Net 45, auto-renew) → S4 approval: the 15% discount plus Net 45 should trigger **Manager + Payment Terms** (confirm the org's approval-level thresholds, RC-K12) → S5 + S6 **one click** of Close Won & Create Order (RC-60 v3 creates and activates the contract, 1 / Annual, then the order; approve first) → S7 activate order → assets → S8 amend with **Amend Contract** (RC-64.1, all assets) (+`QB-GEN-AI-LIC` ×25) → S9 renew |
| **Sakura Systems** (Customer, Technology) | Configurator quote on `QB-COMPLETE` + `QB-BDL-SRVC`, then S3 → S7. Shows bundles, the services SOW (RC-52) and the merged-lines proposal (RC-51) |

**With the Click Path on (the RC-00 default):**
- Both accounts are built three times: live, `ZZ Rehearsal <name> <n>` and `ZZ Capture <name> <n>`.
- **Coralbay Technologies is the fresh account:** an open opportunity only. Its scenes (S1–S6) are walked live in the browser on the capture set and recorded in the presenter workbook.
- **Sakura Systems is the established account:** its scenes run through activated assets via the API in every set. Amend and renew (S8, S9) are walked live on its capture copy.

The contract always comes before the order (inside RC-60 v3). Both accounts already exist in the org; the storyline reuses them and adds opportunities tagged `DEMO-STORY`.

## 9. Standard-mode behavior by recipe

| Recipe | Standard-mode rule |
|---|---|
| RC-02 | Run all defaults (D-01..D-03 and D-06 in Wave 1, D-04/D-05 in Wave 4) |
| RC-83 | Deploy as is; place on `RLM_Account_Record_Page` Assets tab after the storyline |
| RC-20 | **Verify and augment.** Check the 3 core catalogs, selling models and price entries exist (`expectedResults`). Add only spec-listed extras under the demo prefix. Never re-create QB products |
| RC-20S | Still run: pricing sync plus a discovery index rebuild after any catalog change (RC-K11) |
| RC-22 | Section 5: end to end (table, recipe mapping, V2 by deploy, test both paths) |
| RC-30 | Deploy `QB_Guided_Quote` as is (section 7); `guidedSelling.variant = qb-flow` |
| RC-31 | Action label "Build Ramp Schedule"; 6 ramp segments already exist |
| RC-40 | Create the category `QB_Commercial_Terms` (QuantumBit Commercial Terms) and the clause set from the spec's clause list. Never reuse `QBD_*`. Payment terms field `RLM_Payment_Terms__c` already exists, so don't re-create it |
| RC-41 | Flow `RLM_Quote_Smart_Approval`; rules digest from RC-K12 |
| RC-30 | (also) In-org pricing; no RC-10. Expect the 4-default total where the org has 4 `QB-COMPLETE` defaults |
| RC-50 | **Stage 1 only:** QB_Customer_Quote from the golden assets, as is (path current when the org's file is byte-identical: the source demo org). No branding step |
| RC-43 | Layouts `QB_ApprovalWorkItem_Slack` and `QB_Quote_Slack`; Slack beat is talk track unless the workspace is connected |
| RC-80 | After the storyline; recalculate, then refresh the dashboard |
| RC-64.1 | Default Amend Contract button on the Contract page (no RC-63); replaced by RC-64 if amend-by-groups is chosen |
| RC-62 | Renewal quotes are named "<Opportunity> - Renewal <start date>" (v2.1) |
| RC-52 | Section 6 first |
| RC-60/61/62 | RC-60 v3 creates and activates the contract itself (`createContract` exists in QB orgs), renewal 1 / Annual; `RLM_CreateOrdersFromQuote` runs as its subflow. RC-K9 has the order of operations |

## 10. Varies by org (check, don't assume)

The Wave 0 org check records these in `spec.orgTruth`. Recipes read the recorded values.

| Item | What was seen in the source demo org (Dec 2026) | Rule |
|---|---|---|
| `QBD_*` items: `QBD_CAT` catalog, QBD-* products, `QBD_Commercial_Terms` category, "QBD …" records | Created by the separate **QB Admin Demo** build (prefix `QBD`, Site = 'QBD Admin Demo'). Its reset deletes them. They came and went during the day | **Not baseline.** Never build on them; never delete them (other agents own them) |
| Opportunity stages | `Qualification, Discovery, Proposal/Quote, Negotiation, Closed Won, Closed Lost`. **No `Prospecting`** | Use `orgTruth.firstOpenStage` (here `Qualification`) wherever a recipe or loader defaults to Prospecting |
| Opportunity types | `New Business, Add-On Business, Services, Existing Business` | `lifecycle.upsellType` must be one of them |
| Currency | Corporate USD, user default USD, but accounts and new opportunities defaulted to **AUD** (an RLM default-currency flow) | Set `CurrencyIsoCode` explicitly on the account, opportunity and quote (`orgTruth.corporateCurrency`), and pick price entries in that currency. A mismatch fails with "The price book entry currency code is different than the one assigned to the Quote", and the quote header is left behind |
| `QB-BDL-SRVC` defaults | 7 labor SKUs ×8 when placed with default configuration (section 4 lists the required/default flags as read) | Expect the configurator's defaults; don't hard-code the component list |
| Shipped template mappers | `RLM_QuoteProposal` uses `RLMQuoteExtractBasic` / `RLMQuoteTransformBasic`; all 4 shipped RLM mappers were **inactive** | RC-50 discovers the mapper names from the template; activate mappers, then the template |
| Shipped template colours | Legacy navy `#173A67` also appears inside VML attributes (`strokecolor="#173a67"`) | RC-50's colour replace covers VML attributes |
| QB_Customer_Quote | Active (version 2) and byte-identical to the approved v3 Word file; mappers 70 / 68 items | RC-50 Stage 1 = nothing to deploy there; other orgs pick path A/B/C |
| `createContract`, `RevSalesTrxn` | Both available (API 68) | `orgTruth.createContractActionAvailable`, `revSalesTrxnAvailable` |
| `Contract.RenewalTermUnit` | Months, Quarterly, Semi-Annual, Weekly, Annual (no "Years") | 1-year renewal = RenewalTerm2 1 + `Annual` |
| Activated ZZ-TEST contracts | 00000102–00000104 remain from RC-60 testing (can't be deleted; tagged in Description) | Ignore them; never reuse them in a storyline |
| Order alignment | `QB_Close_Won_Create_Order` v4 + `QB_Order_Align_To_Quote_Contract` v2: order start = contract start = quote start; renewals get a new contract | Expect the order to show today's date for a few seconds |
| Org "today" | The org time zone was a day ahead of UTC (Dec 16 vs Dec 15) | Use quote dates in scripts |
| Leftover activated test records | Account "ZZ-TEST LC Spike": contracts 00000108–00000113, orders 00000113 and 00000115; account with contracts 00000102–00000104 | Can't be deleted; never use them in a storyline |
| Demo org defaults (RC-02) | The source demo org's New Quote flow fills currency, partner (Primary Reseller) and distributor; Quote page uses standard Create Contract + Initiate Sync; Opportunity page button order and Contract field | Applied by RC-02 D-01..D-05; the partner fields ship with newer templates only (D-01 skips otherwise) |
| Pricing procedure ranks (RC-02 D-06) | Default Pricing V1 rank 1, V2 rank 2; DISTI `RLM_PRM_DISTI_Pricing_Procedure_V1` ships as version 2 / rank 1 in newer templates (source demo org) | Rule: rank = version. D-06 sets it; RC-22's builder gives V2 rank 2 |
| Account asset timeline (RC-83) | Account page `RLM_Account_Record_Page`, Assets tab; a `ChartJs` static resource may already exist | Keep an existing 3.x/4.x ChartJs; needs storyline assets |
| Callout permission set | The admin's own `SelfOrgAuth` grants the `SelfOrgOAuthEC` principal (Configured); test callout 200 | RC-10 reuses any permission set that grants the principal (`orgTruth.calloutPrincipal`); deploy `SelfOrg_OAuth_Callout_Access` only if none exists |
| Apex test enforcement | Trial orgs skip tests on deploy even though `IsSandbox = false` | Always deploy with `RunSpecifiedTests` and require ≥75% coverage anyway |
| Credential writes | Connected App deploy needs your approval; Auth Provider deploy is blocked on this connection | RC-10 gives manual Auth Provider steps when blocked |

