# RC-00 Orchestrator · Revenue Cloud Demo Master Runbook (Multi-Agent) v2.10

## Overview
This master recipe builds most of a Revenue Cloud (RCA / RLM) demo. It chains the RC-numbered recipe library and runs it with one orchestrator agent (A0) and five specialists (A1–A5):

> Demo data → Foundation → Catalog & Pricing → Quoting → Deal Desk → Documents → Order & Lifecycle

**How a run works:**
1. A0 shows you a **recipe menu**: pick a preset, then tick or untick recipes by group.
2. A0 adds the hard dependencies, checks that every chosen recipe is attached to the workbench, and asks you to confirm.
3. A0 freezes a single demo spec (`demo-spec.json`) and a shared ledger (`/workspace/shared/revcloud-demo/state.json`).
4. The specialists run in dependency-ordered waves. Each wave is unlocked by gates that close only when concrete checks pass.

Every child recipe runs **as written**. This runbook decides who runs what, when, with which inputs, and how success is proven.

### Hard rules (all agents, every run)
1. **The contract is always created before the order.** No agent, scene or script creates an order from a quote until a contract linked to that quote (`Quote.ContractId` or `Contract.SourceQuoteId`) is **Activated**.
2. **The self-org auth provider is always `RevCloud`.**
   - Only RC-10 creates callout credentials: Connected App `RevCloud`, Auth Provider `RevCloud`, External Credential `SelfOrgOAuthEC`, Named Credential `SelfOrgNC`, permission set `SelfOrg_OAuth_Callout_Access`.
   - RC-10 is needed only by RC-31 and RC-41 (and RC-30 in callout mode). RC-30 prices in-org by default (v2.2).
   - Every other recipe reuses that stack. Never create another auth provider.
3. **Quote and order lines are written only through Place Sales Transaction** (RC-11 helpers or the sales-transaction APIs). Never use direct QuoteLineItem/OrderItem DML.
4. **Never write the standard `Quote.EndDate`.** Use `Quote.RLM_EndDate__c` and `Quote.RLM_TermMonths__c`.
5. **One owner per shared component and per field.** Other recipes skip their copies (see "Ownership maps").

### Files in this recipe (stored flat)
| File | Purpose |
|---|---|
| `recipe.md` | This runbook |
| `menu.md` | Exact wording and logic of the run-time recipe menu (A0, Wave 0) |
| `recipe-registry.json` | Machine-readable catalogue: RC id, display name, slug, owner, wave, menu group, presets, `requires`, placeholder → spec map, outputs, checks |
| `demo-spec.template.json` / `demo-spec.example.json` | The single input / a complete worked example |
| `state-ledger.template.json` | Schema of the shared ledger |
| `placeholder-map.md` | Token tables for every recipe, plus the rename policy |
| `brief-A0-orchestrator.md` … `brief-A5-deal-desk.md` | Self-contained prompts, one per agent |
| `demo-script.template.md` | Presenter narrative ("Say" lines); the clicks live in the Click Path workbook |
| `gap-backlog.md` | Open and closed gaps, known issues |
| `click-path-scenes.md` | Scene library for the Click Path walk: steps, what to capture, known pitfalls (A0, Wave 4) |
| `build_click_path.py.txt` | Builds the presenter workbook from the capture (Marco style) |
| `click-path.capture.example.json` | Example capture, used to test the generator |
| `preflight.py.txt` | Read-only presenter check: PASS/WARN/FAIL per demo dependency |
| `org_truth.py.txt` | Wave 0 read-only org check, written to `spec.orgTruth` |
| `refresh_pricing.py.txt` / `rebuild_index.py.txt` | Presenter refresh scripts: pricing sync + decision tables; search index |

## Recipe library (attach the ones you select)
| RC | Group · Name | Slug (`.refs/<slug>/`) | Owner | #Standard |
|---|---|---|---|---|
| RC-01 | Data · Demo Org Seed Data | demo-org-seed-accounts-contacts-opportunities | A4 | #Standard |
| RC-02 | Foundation · Demo Org Defaults (spin-up clean-ups D-xx) | demo-org-defaults | A1 (Wave 1) + A0 (Wave 4 page tidy) | #Standard |
| RC-10 | Foundation · Self-Org OAuth (RevCloud) | revcloud-self-org-oauth-setup | A1 | #Standard (needed by RC-31, RC-41) |
| RC-11 | Foundation · Place Sales Transaction Commit Layer | rlm-pst-commit-foundation | A1 |  |
| RC-20 | Catalog · Products, Attributes & Level Pricing | rca-catalog-products-attributes-pricing | A2 |  |
| RC-21 | Catalog · Usage-Based Products | rlm-usage-based-product-setup | A2 |  |
| RC-22 | Catalog · Partner Pricing Lookup Table | rca-partner-pricing-decision-matrix | A2 | #Standard |
| RC-23 | Catalog · Bundles & Configuration Rules (CML) **[DRAFT]** | rc-23-bundles-configuration-rules | A2 |  |
| RC-24 | Usage · Usage Rating Run | rc-24-usage-rating-run | A4 (Wave 3, after RC-67) |  |
| RC-30 | Quoting · Guided Selling Quote Flow | guided-selling-quote-flow-revenue-cloud | A3 | #Standard (QuantumBit) |
| RC-31 | Quoting · Ramp Lines Builder | rlm-quote-ramp-lines-builder | A3 | #Standard |
| RC-32 | Quoting · Custom Product List (Configure-Before-Add) | rlm-custom-plp-configure-before-add | A3 |  |
| RC-33 | Quoting · Reconfigure Bundle Line | rlm-reconfigure-bundle-line | A3 |  |
| RC-34 | Quoting · Line Editor Row Actions | rlm-line-editor-row-actions | A3 |  |
| RC-35 | Quoting · Quote Group Workspace | rlm-quote-group-workspace | A3 |  |
| RC-36 | Quoting · AI Quoting Tools for MCP Clients (ramp, deal evaluation, playbooks) | rca-ai-quoting-tools | A3 |  |
| RC-40 | Deal Desk · Quote Clauses | rca-quote-clauses-setup-workflow | A5 | #Standard |
| RC-41 | Deal Desk · Quote Approval Tools for AI Agents | rca-quote-approval-agent-tools-revcloud | A5 | #Standard |
| RC-42 | Deal Desk · Approval Orchestration (add an approval chain) **[DRAFT]** | rc-42-approval-orchestration | A5 |  |
| RC-43 | Deal Desk · Approve in Slack (Slack Record Layouts) | rc-41-approve-in-slack-layouts (reference titled "RC-41 … Approve in Slack") | A5 | #Standard |
| RC-50 | Documents · Quote Template (QB_Customer_Quote base + customer brand) | rlm-quote-document-template-clone | A3 | #Standard (Stage 1 always; Stage 2 for custom demos) |
| RC-51 | Documents · Merged Quote Lines (+ Customer Quote) | merged-quote-lines-document-generation | A3 |  |
| RC-52 | Documents · SOW Writer & SOW Document | sow-writer-document-build | A3 | #Standard |
| RC-60 | Lifecycle · Close Won, Contract & Create Order (v5) | rlm-close-won-create-order-action | A4 | #Standard |
| RC-61 | Lifecycle · Renewals, Amendment Upsell & Date Sync | rlm-renewal-amendment-upsell-automation | A4 | #Standard |
| RC-62 | Lifecycle · Renewal Quote from Opportunity (v2) | rlm-renewal-quote-from-opportunity | A4 | #Standard |
| RC-63 | Lifecycle · Asset Groups | rlm-asset-groups-lifecycle | A4 |  |
| RC-64 | Lifecycle · Amend Contract by Asset Groups (requires RC-63; replaces RC-64.1) | rlm-amend-contract-by-groups | A4 |  |
| RC-64.1 | Lifecycle · Amend Contract: All Assets (default amend button) | rlm-amend-contract-all-assets | A4 | #Standard |
| RC-65 | Deal Desk · Negotiation Rounds (deep-clone rounds → sync the winner) | rc-65-negotiation-rounds | A5 (Wave 3, after RC-41 + RC-67) |  |
| RC-66 | Lifecycle · Fulfillment Run (follow and advance DRO plans) | rc-66-fulfillment-run | A4 (Wave 3, after RC-67) |  |
| RC-67 | Data · Transaction & Renewal History (quotes → orders → activated assets) | rc-67-transaction-renewal-history | A4 (Wave 3; before RC-84, RC-24) |  |
| RC-70 | Enablement · Revenue Cloud Admin Demo Call Guide | rc-admin-demo-call-guide | A0 (Wave 4, optional, read-only) | |
| RC-80 | Analytics · Revenue Dashboards (Revenue Insights, ACV Insights, Usage & Revenue) | rc-70-revenue-dashboards (reference titled "RC-70 …") | A4 (Wave 3) | #Standard |
| RC-81 | Analytics · ARR & SKU Insights | rc-70-revenue-insights-sku-dashboards (reference titled "RC-70 Revenue Insights & SKU Dashboards") | A4 (Wave 3) |  |
| RC-82 | Analytics · Billing & Finance Cockpit (needs Revenue Cloud Billing) | rc-82-billing-finance-cockpit | A4 (Wave 3) |  |
| RC-83 | Analytics · Account Asset Portfolio Timeline | rc-81-account-asset-portfolio-timeline (first published as "RC-81"; match by slug) | A4 (Wave 3) | #Standard |
| RC-84 | Billing · Billing Run (schedules → invoices → payments → credits) | rc-84-billing-run | A4 (Wave 3, after RC-67) |  |
| RC-85 | Billing · Collections Run (collection plans, promise to pay, dispute) | rc-85-collections-run | A4 (Wave 3, after RC-84) |  |

Numbering: RC-42 (approval orchestration, G-07) and RC-23 (bundles & rules, G-03) are **drafts** in v2.9: run only on request and validate before they become Standard. RC-65, RC-66, RC-85 and RC-K22–K28 shipped in v2.10. RC-25 (Promotions) stays reserved and optional. Some references still carry their old titles; always match by slug.

**Knowledge references:**

| RC | Name | Folder stem | Readers |
|---|---|---|---|
| RC-K1 | Product Data Model | `product-data-model-` | A2 (bundles) |
| RC-K2 | Pricing References (procedures, data model, decision tables) | `upload-` | A0, A2, A4 |
| RC-K3 | Pricing Procedure Aggregate to Quote Field | `pricing-procedure-aggregate-` | A2, A3 |
| RC-K4 | CML Writing & Best Practices | `cml-writing-and-best-practices-` | A2 (rules) |
| RC-K5 | Document Templates & Data Mappers | `document-templates-and-data-mappers-` | A3 |
| RC-K6 | SOW Writer Design (superseded by RC-52) | `sow-writer-` | A3 (background only) |
| RC-K7 | QuantumBit Standard Demo Pack (+ `quantumbit-demo-spec.json` overlay) | `rc-k7-quantumbit-standard-demo-pack` | A0 (standard pre-fill), A2, A3, A4, A5 |
| RC-K8 | Context Definitions | `rc-k8-context-definitions` | A1, A2, A3, A4 |
| RC-K9 | Assets & Lifecycle Data Model | `rc-k9-assets-and-lifecycle` | A0, A4 |
| RC-K10 | Sales Transaction API Patterns | `rc-k10-sales-transaction-api-patterns` | A1, A3, A4 |
| RC-K11 | Product Discovery & Indexing | `rc-k11-product-discovery-and-indexing` | A1, A2, A3 |
| RC-K12 | Approval Orchestration Design | `rc-k12-approval-orchestration-design` | A0, A4, A5 |
| RC-K19 | Billing: Setup Decisions & Operations | `rc-k19-billing` | A4 |
| RC-K20 | Usage, Rating & Rate Management | `rc-k20-usage-rating` | A2, A4 |
| RC-K21 | Asset Lifecycle in Depth | `rc-k21-asset-lifecycle-in-depth` | A0, A4 |
| RC-K22 | Ramped Quotes in Depth | `rc-k22-ramped-quotes` | A3, A4 |
| RC-K23 | Negotiation Rounds & Quote Cloning | `rc-k23-negotiation-rounds` | A5 |
| RC-K24 | Order Fulfillment (DRO) | `rc-k24-order-fulfillment-dro` | A4 |
| RC-K25 | Collections (Billing) | `rc-k25-collections` | A4 |
| RC-K26 | Salesforce Contracts (CLM) in Revenue Cloud | `rc-k26-salesforce-contracts` | A4, A5 |
| RC-K27 | Troubleshooting Triage | `rc-k27-troubleshooting` | all |
| RC-K28 | Revenue Cloud Business APIs (field-tested calls) | `rc-k28-revenue-cloud-apis` | A1, A3, A4 |
| RC-K29 | AI Tools & Playbooks: Design and Pairing | `rc-k29-ai-tools-and-playbooks` | A0, A3, A5 |

Knowledge folder names carry a random suffix. Resolve them with `ls /workspace/.refs | grep <stem>`. If an RC-K7–K12 doc isn't attached, fall back to the user's source upload named in the registry (`altSources` / `altStems`).

**Which knowledge to read (registry-driven):**
- **At phase start:** each agent reads the `knowledge` list on its registry entry (for example, RC-30 → RC-K7, RC-K10, RC-K11).
- **On an error:** it matches the message against `knowledgeTriggers`. For example:
  - "Invalid tag attribute name key" → RC-K8;
  - a product missing from browse → RC-K11;
  - amend/renew failures → RC-K9;
  - approval routing → RC-K12.

  It reads the referenced section before retrying.
- **In standard mode:** entries carry a `standardMode` rule, for example RC-20 verify-and-augment.
- **Precedence:** what the target org shows > RC-K doc > source upload.

**Sync note.** Recipes created inside a chat may not sync into another workbench automatically. A0's attachment check (menu step 1) catches this: re-attach the recipe, or drop it from the run.

## Prerequisites

### Required Connections
- **Salesforce org** (salesforce-core) with System Administrator access, on Revenue Cloud Advanced / RLM. Request it through the platform connection, never with credential placeholders, and use the same literal alias in every command.
- **Optional:** a second org (read-only), only for RC-50's legacy cross-org clone (Appendix A). The standard path uses the golden assets in RC-50.

### Org capabilities (checked in Wave 0)
| Capability | Needed by |
|---|---|
| Product Catalog Management, Product Discovery, Salesforce Pricing with an **active** pricing procedure | RC-20/21/22, RC-30, RC-32 |
| `RevSalesTrxn` Apex namespace (Place Sales Transaction), Quote Line Groups | RC-11, RC-30 (in-org pricing), RC-31, RC-32–35 |
| Standard action `createContract` (Contracts for Revenue Cloud) | RC-60 v3 |
| Slack workspace connected (Slack admin) | RC-43 live beat (otherwise talk track) |
| Assets with lifecycle management (AssetStatePeriod, AssetAction) | RC-63/64, RC-80/81 |
| Product Configurator (`runtime_industries_cfg__ProductConfig` active) | Bundles, RC-32/33/35 |
| Usage Management | RC-21 |
| Business Rules Engine lookup tables | RC-22 |
| Quote Terms (`DocumentClauseSet`, `DocumentClause`, `QuoteClause`), API 68+ | RC-40 |
| Active **ApprovalWorkflow** orchestration on Quote (`recordId`, `submitter`, `submissionComments`). QuantumBit orgs ship `RLM_Quote_Smart_Approval` (RC-K12) | RC-41 (otherwise gap G-07) |
| Document Generation + OmniStudio Data Mappers, flow `RLM_Quote_Doc_Gen_wAttachments` | RC-50/51 |
| Einstein generative AI + Prompt Builder | RC-52 AI drafting |
| Base RLM flows: `RLM_CreateOrdersFromQuote`, `RLM_CreateUpdateRenewalOpportunities`, `RLM_CreateContractFromQuote` (RC-K9) | RC-60/61 |

### Other Requirements
- Browser access for a few UI-only steps. Only one agent holds the browser at a time (`locks.browser`). Read the salesforce-browser guidance first.
- Each agent works only in its own folder: `/workspace/A<n>/` with its own SFDX project. **Never share a project folder.**

## Agents, waves and gates
| Agent | Mission | Recipes | Opens |
|---|---|---|---|
| A0 Orchestrator | Menu, intake, preflight, ledger, wave control, browser lock, end-to-end check, Click Path capture walk and presenter workbook, demo script | — | G0, DONE |
| A1 Foundation | RevCloud credential stack, PST layer | RC-10, RC-11 | G1 |
| A2 Catalog & Pricing | Catalog, level pricing, bundles + CML, usage, partner pricing, **sole owner of pricing sync and index rebuild** | RC-20, RC-21, RC-22 (+RC-K1/K4/K11) | G2, G2b, G2c |
| A3 Quote Experience | Guided quote, ramps, custom PLP, workspace / line editor, proposal document | RC-30–35, RC-50/51/52 | — |
| A4 Lifecycle | Seed data, lifecycle flows and quote fields, Renewal Quote v2, Close Won + contract + order, asset groups, storyline, revenue dashboards | RC-01, RC-60, RC-61, RC-62, RC-63, RC-64, RC-80, RC-81, RC-82, RC-83 | G3 |
| A5 Deal Desk | Clauses, approval agent tools, Approve in Slack | RC-40, RC-41, RC-43 | G4 |

```
W0  A0  menu → intake → preflight → ledger                                    → G0
W1  A1  RC-02 defaults D-01..D-03 → RC-10 (if RC-31/41) → RC-11             → G1
    A4  RC-01 → RC-61 flows + quote fields → RC-62 Renewal Quote v2 → RC-60 v3
        → RC-63 asset groups → RC-64
    A2  RC-20 → bundles/CML → RC-21 → RC-22 (after RC-01) → sync + index     → G2, G2b, G2c
W2  A3  RC-30 → RC-31 → RC-32 → RC-35 (or RC-33/34) → proposal (RC-50 | RC-51 | RC-52)
    A5  RC-40 → RC-41 → RC-43 (browser)                                       → G4
W3  A4  storyline: quote → ramp → clauses → approval (approve!) →
        Close Won & Create Order = CONTRACT (created + activated, 1/Annual) + order
        → activate order → assets (+ asset groups) → amend → renew            → G3
        → RC-80 / RC-81 recalculation and dashboard refresh; RC-82 seed + refresh; RC-83 timeline
W4  A0  RC-02 page tidy (D-04, D-05) → end-to-end check, Click Path walk + workbook, demo script, cleanup → DONE
```
- A gate is opened only by its owner, after its checks pass, with evidence written to `gates.<G>.evidence`.
- A phase whose recipe was not selected is `skipped`, and gates ignore skipped phases.
- G2b (bundles), G2c (partner pricing) and G4 (deal desk) are required only when those recipes are selected.

## Run modes
1. **Orchestrated (default).** A0 starts each specialist as a sub-agent, using its brief text plus the org alias, spec path, ledger path and open gates.
2. **Workbench peers.** You open one workbench task per brief, and agents coordinate only through the ledger and peer messages.
3. **Single agent.** One agent runs the briefs in order (A0 W0 → A1 → A4 W1 → A2 → A3 → A5 → A4 W3 → A0 W4). Gates still apply.

## Steps

### Wave 0: Menu, intake and preflight (A0)
1. **Org.** Use the connected org. If none is connected, request a salesforce-core connection; if several are, ask which one to use. Read `instanceUrl` and `username` from the org display.
   - Read the registry's `runNotes` (field reports from earlier runs).
   - Run the **org check** `org_truth.py` (read-only), and copy the result into `spec.orgTruth` at intake: open stages, types, currencies, product families, catalogs, clause categories, template mappers, active procedure versions.
2. **Recipe menu.** Follow `menu.md` exactly. The **"Standard set"** preset (the 17 #Standard recipes) is the recommended default:
   - attachment check, then preset, then group tweaks;
   - resolve dependencies, then show the summary and get your confirmation.

   Write the confirmed selection to `spec.modules` and `ledger.selection`.
3. **Intake.**
   - Copy `demo-spec.template.json` to `/workspace/shared/revcloud-demo/demo-spec.json` and fill only the sections of the selected recipes. One AskUserQuestion round, at most 4 questions; everything else defaults from `demo-spec.example.json`.
   - **First question: "Standard (QuantumBit) or custom demo?"** This sets `demo.type`.
     - **standard:**
       - A0 deep-merges **RC-K7 `quantumbit-demo-spec.json`** onto the spec (registry `standardPrefill`). That pre-fills the catalog (verify-and-augment), the RC-30 Guided Quote settings (`guidedSelling.variant = qb-flow`), partners, clauses, the approval digest, SOW scope and the storyline.
       - The proposal is **QB_Customer_Quote as is** (RC-50 Stage 1 from the golden assets; no branding step).
       - QuantumBit services' SOW metadata is set up (RC-52).
       - No catalog or branding questions are asked. The storyline (Coralbay Technologies fresh, Sakura Systems established) is approved, and RC-30 deploys the captured Guided Quote flow as is, so the overlay applies without questions. A0 asks only if the user wants other accounts.
     - **custom:** ask for the customer catalog, and "provide brand assets, or source them from a website (URL)?" (`provided` | `website`). Website-sourced assets are confirmed with the user before use. They drive RC-50 Stage 2 (`proposal.template.stage2`).
   - Other typical asks: prefixes, partners and percentages (RC-22), the approval flow name and rules digest (RC-41), the linked-object business name (RC-35), the Slack workspace state (RC-43), the dashboard running user (RC-80/81).
4. **Collision scan and capability probe.** For each selected recipe, run its own pre-check commands. Also probe the namespace:
```apex
System.debug('PROBE PST=' + (Type.forName('RevSalesTrxn', 'PlaceSalesTransactionExecutor') != null));   // RC-30 in-org pricing; org_truth.py also records it
System.debug('PROBE STDPB=' + [SELECT COUNT() FROM Pricebook2 WHERE IsStandard = true AND IsActive = true]);
System.debug('PROBE ATTRSCHED=' + [SELECT COUNT() FROM PriceAdjustmentSchedule WHERE ScheduleType = 'Attribute' AND IsActive = true]);
```
   - A collision → ask (reuse / rename / abort).
   - A missing capability → drop the recipe from the selection and tell the user.
5. **Shared ids → `ledger.ids`:**
   - the standard price book
   - PSMs by name
   - policies
   - adjustment schedules
   - the active pricing procedure
   - rate cards
   - `RLM_SalesTransactionContext`
   - the approval flow name
6. **Ledger.** Create it from the template, freeze the spec (record its sha256) and copy the briefs to the shared folder. Then open **G0**.

### Wave 1
**A1 (RC-10, RC-11).**
- RC-10 per its recipe, **only when selected** (RC-31, RC-41, or RC-30 callout mode). The consumer secret is entered **only** through a secure credential placeholder, and the user completes the principal authentication in the browser.
- RC-11: deploy the four classes.
  - In production, deploy it **together with RC-32**: RC-32's tests cover RC-11.
  - Elsewhere, use `--test-level NoTestRun` if RC-32 is not selected.
- **G1** checks: the test callout prints `STATUS=200` (when RC-10 is selected), the 4 `RLM_` classes are present (when RC-11 is), and revalidate returns true on a draft quote if one exists. With neither selected, A0 opens G1 with the evidence "not needed".

**A4 (RC-01 → RC-61 flows → RC-60 → RC-63/64).**
- **RC-01:** dry run, then load. Relabel Account Site → "Demo Scenario". Record `load-result.json` in the ledger.
- **RC-61, steps 1–5 and 7:** deploy the fields and flows. A4 **owns** `Quote.RLM_EndDate__c` and creates `Quote.RLM_TermMonths__c` (Number 18,0) if it is missing. Post `decisions[]`: "quote term fields deployed".
- **RC-62 (auto-added with RC-61):** deploy the v2 `RLM_Create_Renewal_Quote_from_Opp` flow and the `Opportunity.Renewal_Quote` action, plus the optional `RLM_Asset_Default_Renewal_Term` flow. **When RC-62 is selected, RC-61's v1 copies of that flow and action are skipped.** Add the button: retrieve the Opportunity page fresh, deploy at API 68.0. Run the recipe's dry-run Apex check.
- **RC-60 v3:** check `createContract` is available, then generate the flow from the v3 template. `APPROVAL_FIELD` stays `None` (no approval gate) unless `closeWon.approvalField` is set. Add the button to the Opportunity page (fresh retrieve, API 68.0). Run scenario C (not ready, no change) now; the create path is proven by the storyline.
- **RC-63 Asset Groups** (when selected): deploy before any storyline order is activated, backfill existing contracts. **RC-64** after it (Contract page action).

**A2 (RC-20 → bundles → RC-21 → RC-22 → sync).**
- **RC-20:** steps 0–6.
- **Bundles:** knowledge-guided (RC-K1, RC-K4).
  - `Type='Bundle'` on insert; no MinQuantity.
  - CML is edited in the Constraint Builder UI, and Port rows are inserted manually.
- **RC-21:** per plan.
- **RC-22:** after `A4-seed-baseline` is done, so partner accounts exist.
  - Enable the chosen partners, then dry run, then load.
  - Pricing wiring only if `partnerPricing.wirePricing = true`.
- **Index rebuild** (browser lock) and **pricing sync.** A2 re-runs them on every `requests[]` entry.
- **Gates:**
  - **G2:** browse counts and prices, and level spot checks.
  - **G2b:** bundle components, and the configurator opens.
  - **G2c:** `CalculationMatrixVersion` enabled, with one row per partner.

### Wave 2
**A3** (needs G1 + G2, plus G2b when bundles are used, plus the decision "quote term fields deployed"). Phases run in this order:
1. **RC-30 guided selling:**
   - QuantumBit: deploy the `QB_*` files as is, with `QB_SalesTransactionService` and the label `QB_Pricing_Use_Callout = false` (in-org pricing, no RC-10);
   - single-currency org (`orgTruth.multiCurrency = false`): run `strip_currency.py` on the flow first;
   - check the approval hint against `orgTruth` / RC-K12;
   - run the three test classes explicitly (15+ pass);
   - custom catalog: rename the prefix and swap product codes (RC-30 section 8). Write only `RLM_EndDate__c`.
2. **RC-31 ramp lines:**
   - needs RC-10 (clone has no in-org API, so it stays on the callout);
   - deploy `RevConnectCallout` only if RC-30 didn't already (they're identical);
   - **skip its `RLM_QuoteLine_Sync_Dates_From_Quote`** (A4 owns it);
   - never re-ramp an already-ramped quote.
3. **RC-32 custom product list:**
   - **pre-check the org-side discovery classes** `RLM_ProductDiscoveryService`, `RLM_ProductDiscoveryRequest`, `RLM_DiscoveryPbeService` and LWC `rlmQuantityStepper`;
   - if any are missing, stop and raise a userInput request (gap G-08).
4. **Line editor:**
   - **RC-35 workspace:** includes Configure and Delete Line. Make the linked-object rename decision first, and deploy pages before Apex.
   - **RC-33 + RC-34:** only for a different host editor. They are skipped when RC-35 is selected.
5. **Proposal**, by `$.proposal.mode`:
   - **template:** RC-50 v3.
     - **Stage 1 (always):** build QB_Customer_Quote from the golden assets. Pick the path in RC-50 Step 1 (A new, B overwrite with `rekey`, C Word file only, or "already current" when the org's file is byte-identical, as in the source demo org). `check_template.py` must pass; org item counts 70 / 68; activate mappers first.
     - **Stage 2 (custom demo):** `brand_clone.py clone` with the confirmed branding → `<PFX>_Customer_Quote`. Both templates must appear in Create Proposal.
     - Two-quote test (bundle + clauses + discount; partner). Record the PDF ids.
   - **merged:** RC-51 base (merged rows, Apex, trigger, two mappers, template).
   - **merged-customer:** the RC-51 base plus the **Customer Quote extension**: `Quote_Doc_Group__c` + 2 triggers; mappers generated by `build_mappers.py`; `prep_docx.py` to fix the Word file (split tokens, `$$`, group header); activate the mappers, then the template.
     - The appendix counts units from optional `Property__c` / `Group_Property__c` site objects. With RC-35 selected, point it at `Linked_Record__c` / `Group_Link__c` (units only if a numeric field exists). Otherwise deploy without the appendix and log G-09.
     - It reads `RLM_TermMonths__c` (A4) and `RLM_Payment_Terms__c` (A5), and never deploys them.
   - **sow:** RC-52. Drop `RLM_TermMonths__c` / `RLM_Payment_Terms__c` from its bundle when they already exist; Einstein is needed for AI drafting.
   - The old `clone` / `standard` modes are retired; a non-QB template from another org uses RC-50 Appendix A (`proposal.legacyClone`).

**A5** (needs G1, plus the decision "quote term fields deployed"):
1. **RC-40 clauses:**
   - A5 creates the payment-terms picklist only if it is absent.
   - The category is metadata (15-char Id).
   - Clauses: insert as Draft, then activate them in a second run.
2. **RC-41 approval tools:**
   - Step 1 just checks the RevCloud stack and assigns the permission set that grants the principal (reuse what A1 recorded).
   - Set the constants, deploy with tests, and expose the tools through MCP/Agentforce if selected.
   - Missing ApprovalWorkflow orchestration → blocked, gap G-07.
3. **RC-43 Approve in Slack** (browser lock): check existing `SlackRecordLayout` rows, create the Approval Work Item and Quote layouts, assign the approver profiles. Record `orgTruth.slackRecordLayouts` and whether the workspace is connected; if not, the click path marks the Slack beat "talk track".
4. **G4** checks:
   - Every clause is `Active` with `IsEligibleForTerms`.
   - The automation adds and swaps clauses on a test quote.
   - The preview returns `success=true`, `source=preview`.
   - Submit returns Pending and then AlreadyPending.

### Wave 3: Storyline (A4)
For each `storyline.accounts[k]`, tag the account's Demo Scenario field, then run the scenes in order:
1. **Quote:** the guided quote (RC-30) or a PST build. Check it is priced and not "Transaction Incomplete".
2. **Ramp** (RC-31): 3 yearly segments. Check `RLM_TermMonths__c` and `RLM_EndDate__c`.
3. **Clauses** (RC-40): set payment terms and the checkboxes per scene. Check the QuoteClause rows.
4. **Approval** (RC-41): preview → explain → submit. The approver **approves** before step 6 (RC-60 has no approval gate); record the evidence.
5. **Contract, activated:**
   - **With RC-60 (v3):** done inside step 6. The confirm screen states "Create and activate a <n>-month contract starting <today>, renewing every 1 year".
   - **Without RC-60:** run the org flow `RLM_CreateContractFromQuote`, set RenewalTerm2 = 1 / Annual, activate, and confirm `Quote.ContractId` or `Contract.SourceQuoteId`.
6. **Close Won & Create Order** (RC-60 v4): run the button (in the browser: click the radio **label** text). The confirm screen shows the contract and order dates. Expect:
   - the contract Activated, **StartDate = quote start**, ContractTerm = quote term, 1 / Annual;
   - the opportunity Closed Won and the quote Accepted;
   - a Draft order. It is dated today for a few seconds, then `<prefix>_Order_Align_To_Quote_Contract` sets **EffectiveDate = quote start**, links order and quote to the contract, and syncs the quote (Opportunity Amount = quote total).

   Check the invariant **Order EffectiveDate = Contract StartDate = Quote StartDate**. Don't set `Opportunity.SyncedQuoteId` by DML on test quotes.
7. **Activate the order, then assets:** check `HasLifecycleManagement=true`, then run RC-61 step 6 (RenewalTerm on **every** asset). With RC-63: one `Asset_Group__c` per non-ramp quote line group.
8. **Amend** (RC-64.1 **Amend Contract** on the contract, or RC-64 by groups; RC-61 adds the upsell opportunity): add the new products as new lines only. Check the upsell opportunity and `RLM_EndDate__c = Contract.EndDate`.
9. **Renew** (RC-62 v2, or RC-61 v1): make sure the renewal opportunity's Type is **not** "New Business", or the button is hidden. Run **Renewal Quote**: every renewable asset is ticked by default, and a warning appears if quotes already exist. Check for Renew lines, bundle children under their parent, and the opportunity link.

10. **Amend by group** (RC-64, when selected instead of RC-64.1): Amend Contract → selected asset groups only.
11. **Dashboards** (RC-80 / RC-81, when selected): run the recalculation, wait for the batch, refresh the dashboard; the storyline accounts must show. **RC-83:** open the storyline account's Assets tab; Total Current MRR matches the state-period sum and the ramp years show as steps. **RC-82** (Billing orgs): run `seed_billing.py`, refresh its 6 dashboards; the cockpit's Open AR matches posted invoices with a balance.

Record all ids, then open **G3**.

### Wave 4: End-to-end, Click Path and hand-off (A0)
1. Re-run every gate check and record any drift.
2. **RC-02 page tidy:** `apply_defaults.py apply --only D-04,D-05` (pages retrieved fresh; reorders and adds, never removes), then `check`.
3. **`A0-click-path`** (when `clickPath.enabled`, default on; holds the browser lock):
   1. **Capture walk:** in the browser, walk every selected scene in `click-path-scenes.md` on the **capture** accounts (`ZZ Capture <name> <n>`). Record the observed values, waits and failures to `presenter/click-path.capture.json`.
   2. **Presenter folder:** copy the scripts into `/workspace/shared/revcloud-demo/presenter/` (`.py.txt` → `.py`). Write `presenter-config.json` with the literal org alias, the checks for the selected recipes, the account sets and the expected starting counts.
   3. **Preflight:** run `python3 -I preflight.py > preflight.out.txt`. Every FAIL must be fixed, or listed as known in the workbook.
   4. **Workbook:** run `python3 -I build_click_path.py …` to write `presenter/<Demo name> Click Path.xlsx`. It has Before the call, one tab per selected scene, and If something breaks.
   5. **Deliver** the workbook as a download, and record it in `ledger.clickPath`.
3. Fill `demo-script.md` (the narrative), and link the workbook.
4. Write `cleanup.md`: prefixes, metadata names, `load-result.json`, the storyline ids, and all three account sets.
5. Update the report artifact.
6. Open **DONE**.

**Account sets (when `clickPath.enabled`).** A4's storyline builds three identical sets of the storyline accounts:

| Set | Name | Use |
|---|---|---|
| Live | spec names | The call; kept clean |
| Rehearsal | `ZZ Rehearsal <name> <n>` | The presenter's dry run; untouched by agents |
| Capture | `ZZ Capture <name> <n>` | A0's capture walk; kept as a finished example |

- **The fresh account** (`accounts[0]`) has an account, a contact and an open opportunity.
- **The established account** (`accounts[1]`) runs its scenes through activated assets (S1–S7). That run is the end-to-end test.
- `<n>` increases on every run, so a dirty set is never reused.

## Ownership maps
| Shared item | Owner (deploys it) | Others |
|---|---|---|
| RevCloud credential stack | A1 / RC-10 | RC-31, RC-41 reuse it (RC-30 only in callout mode) |
| `QB_SalesTransactionService` + label `QB_Pricing_Use_Callout` | A3 / RC-30 | Shared; RC-31 doesn't call it |
| QB_Customer_Quote + QBCustomerQuoteExtract/Transform (golden data contract) | A3 / RC-50 Stage 1 | Stage 2 and RC-51 work on copies only |
| Contract creation and activation from the quote | A4 / RC-60 v3 (else the storyline) | — |
| `Asset_Group__c` model, QuoteLineGroup / QuoteLineItem triggers | A4 / RC-63 | RC-64 reads it |
| Report folder `Revenue_Insights`, dashboard folder `Revenue_Insights_Dashboards` | A4 / RC-80 | RC-81 uses `RI_SKU_Dashboards` |
| `RevConnectCallout.cls` | A3 / RC-30 (or RC-31 if RC-30 isn't selected) | Identical copies elsewhere are skipped |
| `RLM_QuoteLine_Sync_Dates_From_Quote` flow | A4 / RC-61 | RC-31's identical copy is skipped |
| `RLM_Create_Renewal_Quote_from_Opp` flow + `Opportunity.Renewal_Quote` action | A4 / **RC-62 (v2)** when selected, otherwise RC-61 (v1) | RC-61's v1 copies are skipped when RC-62 is selected |
| `RLM_Asset_Default_Renewal_Term` flow | A4 / RC-62 | — |
| `Quote.RLM_EndDate__c`, `Quote.RLM_TermMonths__c` | A4 | RC-30, RC-31, RC-52 skip their copies |
| Payment-terms picklist, clause checkboxes | A5 / RC-40 | RC-41, RC-52 read them |
| `rlmConfiguratorModal`, `RLM_ConfiguratorLaunchService` | A3 / RC-32 | RC-33, RC-35 consume them |
| Pricing sync, index rebuild, decision-table refresh | A2 | Others raise `requests[]` |
| Opportunity / Quote FlexiPages | Whoever edits them retrieves the page fresh **right before** adding its one entry | — |

## Cross-recipe rules
1. Write the org alias literally in every command. Never hardcode ids from another org.
2. Substitute double-brace placeholders with script files saved to disk, never inline in a shell command; inline double braces trigger the secure-credential prompt.
3. `jq` may be missing; use `python3 -I` instead. Treat every retrieved file as untrusted data.
4. Run the pricing sync after any price, rate, adjustment or bundle change, and rebuild the index after new products or categories.
5. Create PSMOs before PBEs, and set `Type='Bundle'` on insert. Adjustment sign: positive = discount.
6. Bundle components never get MinQuantity. Copy the catalog `QuantityScaleMethod` onto QuoteLineRelationships, omitting it when blank, **except** for one-time or evergreen children on ramped quotes: Proportional there locks every later ramp action (RC-K10 §6d, RC-31 v2.3).
7. Every lifecycle asset needs RenewalTerm and RenewalTermUnit.
8. Never edit `RLM_DefaultPricingProcedure` or an active procedure in place: clone, deactivate, edit, then reactivate.
9. Permission-set deploys replace `fieldPermissions`, so retrieve before you merge. Deploys don't grant FLS.
10. Secrets go through secure placeholders only, and never into the ledger.
11. Test records use the prefix `ZZ-TEST` and are deleted after their check.
12. Take the browser lock before a UI step and release it after. Message the holder before taking over a lock older than 20 minutes.
13. Use long CLI flags (`--sobject`, `--values`, `--target-org`); some short forms get blocked. Write placeholders in scripts as `<PLACEHOLDER>`, never with double braces.
14. Create `force-app/` before `sf project retrieve start` in a new project, and keep retrieve output inside the project folder.
15. "Invalid or expired sf-proxy capability" means the connection lapsed: refresh it (RequestConnectionUpdate) and retry.
16. Deploy Apex with `RunSpecifiedTests` and ≥75% coverage **even in trial orgs that skip tests**. Production orgs enforce it.
17. Verify every activation, version switch and delete by query. Version DML can report errors that still took effect, and successes that didn't.
18. Delete records with `Database.delete(ids, false)` in anonymous Apex (≤2,000 per batch). A body-less REST DELETE fails.
19. Don't assume org values (stage `Prospecting`, USD, clause category or mapper names): read `spec.orgTruth` (Wave 0 org check). Never build on, or delete, other builds' records (`QBD_*`); check `CreatedBy` before deleting anything you didn't log.
20. After a pricing data sync or decision-table refresh, **poll until complete** before testing prices: the later of `LastSyncDate` / `LastIncrementalSyncDate` after the refresh start and `RefreshStatus = Completed` on two polls ~30 s apart (10-minute cap; 3–4 minutes is typical). A fixed 60–70 second wait is not enough.
21. Every contract renews for **1 year**: RenewalTerm2 = 1, RenewalTermUnit = `Annual` (there is no "Years" value). Contract start is never in the future, or the order fails.
22. No in-org Place Sales Transaction call may be followed by a callout in the same Apex transaction ("uncommitted work pending"). Route a class through `QB_SalesTransactionService` only if **all** its calls can go in-org.
23. Pass dates to `RevSalesTrxn` as ISO strings; in multi-currency orgs set `Quote.CurrencyIsoCode` and filter price entries by it.
24. Never change QB_Customer_Quote's placeholders or mapper logic; customer looks are Stage 2 copies.
25. Activated contracts can't be deleted: create them only on ZZ-TEST or storyline records, and tag test ones in Description.
26. Take dates from the quote, never from the system clock: the org's "today" uses the org time zone (it was a day ahead of UTC in the source demo org).
27. Use **one ZZ-TEST account per test run** for anything that activates contracts or orders, and list it in `cleanup.md`.
28. One **Amend Contract** button per Contract page: RC-64.1 by default, RC-64 when selected.
29. In a shared workbench, keep **one plan file per builder agent**: the planner stores one plan per workbench, so the last agent to save overwrites the others. Name plans by agent (e.g. `PLAN-<agent>-<topic>.md`).
30. Pricing procedure versions are **activated by deploy**, never by record update. Check for leftover runtime `CalculationProcedureVersion` rows before building a new version (RC-22 Step 0).
31. **Pricing procedure rank = version number** (V1 rank 1, V2 rank 2…). A shared rank breaks pricing; the RC-22 builder sets it and RC-02 D-06 checks and fixes it org-wide.
32. **Customer-neutral library (v2.7).** Recipes ship with neutral names (RC-51 `QLM_`, RC-40 `QC_`, examples on "Acme Corp" / the QuantumBit catalog). Keep customer names, org aliases, org Ids and agent names out of recipe files; put customer values only in the run's demo spec.

33. **No reprice after activation** for renewal or cancellation quotes: record quote values before activating (Release 264, upstream-verified).
34. **Constraint-model versions** are cycled through the constraint-version resource or Constraint Builder after a CML import, never by `ExpressionSetVersion.IsActive` DML.
35. **Org read-back:** a recipe step is done only when its Verification "Org read-back" queries return the expected values; the ledger records the result.
36. **AI tools and playbooks change together** (RC-K29): class, description override, every channel playbook row, owning recipe and registry `tools` entry in one change; `validate_v2.py` checks the pairing.

## v2.9 (Dec 18, 2026)
- **Build notes 12-17/12-18:** RC-31 v2.3 (already-ramped guard, one-time bundle components in segment 1, `rebuildGroupRamp`, rampError); **new RC-36** AI Quoting Tools (ramp context/apply/rebuild/add, deal evaluation, reprice entry, AI-client and Slack playbook templates); RC-41 Variant B (fixed-threshold Explain, no DML); RC-K10 §6d ramp action rules; RC-K12 §2c approval level freshness and threshold derivation.
- **Upstream adoption (Nova's pack, 44 items):** "Verified upstream (Release 264)" sections in 16 recipes and K2/K4/K5/K8/K10/K12; source lines in K13–K16; hard rules 33–35 and the revised rule 20; `orgTruth.rampMultiSchedule` / `activePricingProcedure`; A0 intake mapping; read-back convention; registry `release` field; drafts RC-42 and RC-23; validated RC-67, RC-84, RC-24 and RC-K19–K21.
- **New RC-K29 + skill S20** (`rc-agent-tool-and-playbook`): tool contract, MCP exposure, playbook layout and the registry `tools` pairing check.
- **v2.9.1 (Dec 18, 2026):**
  - `rca_repriceQuote` is listed by RC-36, but its class ships with RC-30. The registry records this as `classRecipe`, and the validator now checks that every tool's class file exists.
  - `rca_buildGuidedQuote` is a registered **planned** tool (RC-K29 §4.6).
  - Last customer leftovers renamed: K5 `ProviderResponsibilities`, and RC-52 `DEMOCAT-*` category codes, `DEMO-*` product codes and "Demo …" template names. The deny-list scan now catches the short forms.
- Open: T1-03 org checks (does `applyGroupRamp` wait on `CalculationStatus`; group- vs line-level uplift) on the validation org; RC-31 FlowTest re-run in a ramp-enabled org.

## v2.10 (Dec 18, 2026)
- **Upstream adoption, Tier 3-b (Nova), validated on a Release 264 QuantumBit admin demo org:** RC-65 Negotiation Rounds (A5), RC-85 Collections Run (A4, after RC-84), RC-66 Fulfillment Run (A4, after RC-67); knowledge RC-K22 to K28; catalog-modelling addendum in RC-K1.
- **RC-60 v5:** re-sync the quote to its opportunity between the contract and the order (`Sync_Quote_Before_Order`). On 264 the order was otherwise refused with "currently syncing … uncommitted changes". Validate-only deploy clean (API 68.0 required); full button run open (G-13).
- **Gaps:** G-10 to G-13 are now tracked in the registry; G-12 = RC-85 write-off needs ReasonCode values.

## Coding-agent skills
Each registry entry has a `skills` list (S1-S20, from the Dec 2026 assessment); `skillsCatalog` in `recipe-registry.json` describes them. Tier 1 (S1-S7) is referenced in every agent brief. Skills speed up and harden the recipe steps; the recipes stay the source of truth.

## Verification
- `state.json`:
  - gates G0–G4 (selected ones) and DONE are open, with evidence;
  - every selected phase is `done`, or `blocked` with an approved fallback;
  - unselected phases are `skipped`.
- No order exists without an activated contract on its quote (`SELECT Id FROM Order WHERE QuoteId IN (...)` vs the contracts' `Status`).
- `SELECT COUNT() FROM AuthProvider WHERE DeveloperName != 'RevCloud' AND CreatedDate = TODAY` returns 0. No new auth providers.
- Storyline contracts: `RenewalTerm2 = 1`, `RenewalTermUnit = 'Annual'`, `Status = 'Activated'`.
- **Order EffectiveDate = Contract StartDate = Quote StartDate** for every storyline order (new business and renewal).
- RC-50: QB_Customer_Quote active with 70 / 68 mapper items (plus `<PFX>_Customer_Quote` after Stage 2).
- `demo-script.md` has a working link for every scene.
- **Click Path** (when enabled):
  - `presenter/<Demo name> Click Path.xlsx` exists, with one tab per selected scene.
  - No `failed` steps remain, other than the ones listed in its If something breaks tab.
  - `preflight.py` prints no FAIL, or only FAILs listed as known on the Before the call tab.
  - The rehearsal accounts still match the live accounts' starting counts.

## Troubleshooting (consolidated)
| Symptom | Fix |
|---|---|
| Products missing from browse | Full index rebuild (RC-20 step 7). Don't send `pageSize` |
| Prices empty or stale | RC-20 steps 4 + 8, and wait 60 s; check decision-table `LastSyncDate` |
| Quote priced at list | Activate the intended procedure version; check the procedure plan |
| "Transaction Incomplete" | Lines were written by DML. Use PST, then `revalidate` |
| Duplicate bundle components | Commit configured trees with configuration SKIP |
| Callout 401 / "couldn't access the credential" | Re-authenticate `SelfOrgOAuthEC` (RC-10 step 8); assign a permission set that grants `SelfOrgOAuthEC-default` (RC-10 Step 7 finds existing ones) |
| Configure shows on simple products | The gate must be Type=Bundle AND ConfigureDuringSale=Allowed (RC-32) |
| Configurator "not a valid data type" | Pass `type:'Apex'` (RC-32) |
| Ramp term 11/23/35 months, or "can't add line items to a ramp schedule group" | Use RC-31's hardened controller; remove the existing ramp groups first |
| Clause not eligible for terms | Remove content tokens one record at a time (RC-40) |
| Clause flow fails every quote save ("tmpVar1") | Read `Product2.Family` in Apex (RC-40) |
| Approval preview "unavailable" | RevCloud principal not authenticated, or the user lacks principal access; check `FLOW_API_NAME` |
| Close Won says "no activated contract" | Legacy v1 flow is active: deploy RC-60 v3 (creates the contract itself) |
| "Order Start Date can't be earlier than the contract's start date" | The quote was linked to a future-start contract before ordering. RC-60 v4 clears the link, orders, then re-links and re-dates in the background |
| Order still dated today | The align flow hasn't run or faulted: read Order.Description; check `<prefix>_Order_Align_To_Quote_Contract` is Active and the contract's SourceQuoteId = the quote |
| Renewal reused the old contract | RC-60 v3 behaviour; v4 ignores `Quote.ContractId` for renewal quotes |
| `duplicate value found: CalculationProcedureId` when deploying a pricing procedure V2 | A leftover runtime version from an earlier attempt: RC-22 Step 0 (back up, delete with the user's OK) |
| Partner fields empty on quotes | V2 activated by record update, or the quote routed to `RLM_PRM_DISTI_Pricing_Procedure` (RC-22 Step 7 / Step 10) |
| "Cannot deserialize instance of date" / "price book entry currency code is different" | RC-30 v2.2 service (ISO dates) and currency filters (RC-30 troubleshooting) |
| "uncommitted work pending" after an in-org place | A callout followed in-org DML; keep that class on the callout (rule 22) |
| Slack approval card never arrives | Workspace not connected or account not linked (RC-43 Step 4, Slack admin) |
| Revenue dashboards empty after the storyline | Run the RC-80 recalculation and refresh the dashboard |
| Template still old after redeploy | Swap the template versions (RC-50 Appendix A, Step 6) |
| Quote Date prints blank | A disabled CreatedDate Transform item; use the golden Transform (`check_template.py` flags it) |
| Amounts print as `$$` in the customer quote | Remove the literal `$` before amounts in the Word file (RC-51 `prep_docx.py`) |
| Tokens not replaced in a customer-supplied Word file | Word split the tokens across runs; run `prep_docx.py` (RC-51) |
| "No such column" on new RC-51 fields | Grant FLS first (`QLM_Quote_Merged_Lines` permission set) |
| AI Draft fails (RC-52) | Enable Einstein + Prompt Builder; assign the Prompt Template User permission |
| Renewal fails for assets | RenewalTerm on all assets (RC-61 step 6, in the selling model's unit), plus RC-62's default-term flow |
| Renewal Quote button missing | The opportunity's Type is New Business (hidden by design), or the wrong app or page (RC-62) |
| Renewal Quote renews every asset, ignoring unticked rows | The v1 flow is active. Deploy RC-62 v2 |
| Evergreen lines get end dates | Clear `Quote.EndDate`; use `RLM_EndDate__c` |

## Notes
- **Rollback is by prefix** plus each recipe's own rollback section. RC-01 cleanup uses `load-result.json`.
- **Adding a recipe later:** give it the next free RC number in its group, add a registry entry (`menuGroup`, `presets`, `requires`, `owner`, `wave`, checks) and a section in the owner's brief. The menu picks it up automatically.
