# rlm-meshmesh-se: Revenue Cloud demo recipes

Customer-neutral Salesforce Revenue Cloud (Revenue Lifecycle Management) build recipes and knowledge docs for standing up demo orgs: catalog and pricing, guided quoting, ramps, clauses, approvals, documents, Close Won to order, renewals, amendments and analytics.

## What's here

- **`recipes/`**: step-by-step build recipes. Each folder has a `recipe.md` plus the metadata, Apex, LWC, flows and example specs it uses.
- **`knowledge/`**: reference docs: data models, pricing, CML, context definitions, API patterns.
- **`catalog.json`**: a machine-readable index of every folder.
- **`skills/`**: the skills assessment and proposed coding-agent skill specs (S1–S20) that speed up the recipe steps; the recipes stay the source of truth.

Start with **RC-00** (the master runbook). It sequences the other recipes into a full demo build and defines the demo spec (`demo-spec.template.json`, with a fictional example in `demo-spec.example.json`).

## Using a recipe

- Open its `recipe.md`, fill in the placeholders (`{{ORG_ALIAS}}` and others) and follow the steps. Files ending in `.txt` (for example `script.py.txt`) are scripts; rename them before running.
- Recipes target a QuantumBit-based Revenue Cloud demo org unless stated otherwise. Deploy to a sandbox or demo org first.
- Examples and data are neutral or fictional ("Acme Corp", the QuantumBit demo catalog, `DEMO-` product codes, `.example` domains). Put customer values in the demo spec, not in recipe files.
- Component prefixes: RC-51 `QLM_`, RC-40 `QC_`, guided selling `QB_`, lifecycle `RLM_`.

## Upstream tracking

- To see what changed upstream in Salesforce Revenue Cloud Base Foundations since the last review, run `python3 scripts/upstream_diff.py`. It is read-only and lists the changed areas and the recipes they affect. After the changes are folded in, run it with `--mark-reviewed`.

## Sources

- **Salesforce Revenue Cloud Base Foundations** ([bgaldino/rlm-base-dev](https://github.com/bgaldino/rlm-base-dev), Apache 2.0). It covers platform behaviour and verification steps for lifecycle changes, ramps, decision tables, the line editor, constraint models, pricing procedures, document generation and approvals, plus the QuantumBit catalog facts in RC-K13 to K16. Its guidance is paraphrased, never copied, and each affected recipe carries a `Source:` line. Last reviewed commit: `upstream/rlm-base-dev.json`. Full notice: [NOTICE](NOTICE).
- Recipes are checked against **Release 264 (API 68.0)** unless a recipe says otherwise. For older orgs, re-verify; upstream keeps `release/262` and earlier as frozen branches.

## Library index

### Foundation

| ID | Title | Standard | Folder |
|----|-------|----------|--------|
| RC-00 | Revenue Cloud Demo Master Runbook (Multi-Agent) v2.10 |  | [`recipes/rc-00-demo-orchestrator/`](recipes/rc-00-demo-orchestrator/) |
| RC-01 | Demo Org Seed Data (Accounts, Contacts, Opportunities) | Yes | [`recipes/rc-01-demo-seed-data/`](recipes/rc-01-demo-seed-data/) |
| RC-02 | Demo Org Defaults | Yes | [`recipes/rc-02-demo-org-defaults/`](recipes/rc-02-demo-org-defaults/) |
| RC-10 | Self-Org OAuth (RevCloud) | Yes | [`recipes/rc-10-self-org-oauth/`](recipes/rc-10-self-org-oauth/) |
| RC-11 | Place Sales Transaction Commit Layer |  | [`recipes/rc-11-pst-commit-layer/`](recipes/rc-11-pst-commit-layer/) |

### Catalog

| ID | Title | Standard | Folder |
|----|-------|----------|--------|
| RC-20 | Products, Attributes & Level Pricing |  | [`recipes/rc-20-catalog-products-pricing/`](recipes/rc-20-catalog-products-pricing/) |
| RC-21 | Usage-Based Products (Plan, Allowance, Tiers) |  | [`recipes/rc-21-usage-based-products/`](recipes/rc-21-usage-based-products/) |
| RC-22 | Partner Pricing End to End (table + quote pricing) | Yes | [`recipes/rc-22-partner-pricing/`](recipes/rc-22-partner-pricing/) |
| RC-23 | Bundles & Configuration Rules (CML) [DRAFT] |  | [`recipes/rc-23-bundles-configuration-rules/`](recipes/rc-23-bundles-configuration-rules/) |
| RC-24 | Usage Rating Run (record usage -> rate -> overage ready to bill) |  | [`recipes/rc-24-usage-rating-run/`](recipes/rc-24-usage-rating-run/) |

### Quoting

| ID | Title | Standard | Folder |
|----|-------|----------|--------|
| RC-30 | Guided Selling Quote Flow | Yes | [`recipes/rc-30-guided-selling-quote/`](recipes/rc-30-guided-selling-quote/) |
| RC-31 | Ramp Lines Builder | Yes | [`recipes/rc-31-ramp-lines-builder/`](recipes/rc-31-ramp-lines-builder/) |
| RC-32 | Custom Product List (Configure-Before-Add) |  | [`recipes/rc-32-custom-product-list/`](recipes/rc-32-custom-product-list/) |
| RC-33 | Reconfigure Bundle Line |  | [`recipes/rc-33-reconfigure-bundle-line/`](recipes/rc-33-reconfigure-bundle-line/) |
| RC-34 | Line Editor Row Actions |  | [`recipes/rc-34-line-editor-row-actions/`](recipes/rc-34-line-editor-row-actions/) |
| RC-35 | Quote Group Workspace |  | [`recipes/rc-35-quote-group-workspace/`](recipes/rc-35-quote-group-workspace/) |
| RC-36 | AI Quoting Tools for MCP Clients (ramp, deal evaluation, playbooks) |  | [`recipes/rc-36-ai-quoting-tools/`](recipes/rc-36-ai-quoting-tools/) |

### Deal Desk

| ID | Title | Standard | Folder |
|----|-------|----------|--------|
| RC-40 | Quote Clauses | Yes | [`recipes/rc-40-quote-clauses/`](recipes/rc-40-quote-clauses/) |
| RC-41 | Quote Approval Tools for AI Agents | Yes | [`recipes/rc-41-quote-approval-agent-tools/`](recipes/rc-41-quote-approval-agent-tools/) |
| RC-42 | Approval Orchestration (add an approval chain) [DRAFT] |  | [`recipes/rc-42-approval-orchestration/`](recipes/rc-42-approval-orchestration/) |
| RC-43 | Approve in Slack (Slack Record Layouts) | Yes | [`recipes/rc-43-approve-in-slack/`](recipes/rc-43-approve-in-slack/) |
| RC-65 | Negotiation Rounds (deep-clone rounds -> sync the winner) |  | [`recipes/rc-65-negotiation-rounds/`](recipes/rc-65-negotiation-rounds/) |

### Documents

| ID | Title | Standard | Folder |
|----|-------|----------|--------|
| RC-50 | Quote Template (QB_Customer_Quote base + customer brand) | Yes | [`recipes/rc-50-quote-document-template/`](recipes/rc-50-quote-document-template/) |
| RC-51 | Merged Quote Lines (+ Customer Quote) |  | [`recipes/rc-51-merged-quote-lines/`](recipes/rc-51-merged-quote-lines/) |
| RC-52 | SOW Writer & SOW Document | Yes | [`recipes/rc-52-sow-writer/`](recipes/rc-52-sow-writer/) |

### Lifecycle

| ID | Title | Standard | Folder |
|----|-------|----------|--------|
| RC-60 | Close Won, Contract & Create Order | Yes | [`recipes/rc-60-close-won-create-order/`](recipes/rc-60-close-won-create-order/) |
| RC-61 | Renewals, Amendment Upsell & Date Sync | Yes | [`recipes/rc-61-renewals-amendment-upsell/`](recipes/rc-61-renewals-amendment-upsell/) |
| RC-62 | Renewal Quote from Opportunity (v2) | Yes | [`recipes/rc-62-renewal-quote-from-opportunity/`](recipes/rc-62-renewal-quote-from-opportunity/) |
| RC-63 | Asset Groups (quote line groups through assets, amendments and renewals) |  | [`recipes/rc-63-asset-groups/`](recipes/rc-63-asset-groups/) |
| RC-64 | Amend Contract by Asset Groups |  | [`recipes/rc-64-amend-contract-by-groups/`](recipes/rc-64-amend-contract-by-groups/) |
| RC-64.1 | Amend Contract: All Assets | Yes | [`recipes/rc-64.1-amend-contract-all-assets/`](recipes/rc-64.1-amend-contract-all-assets/) |
| RC-66 | Fulfillment Run (follow and advance DRO plans) |  | [`recipes/rc-66-fulfillment-run/`](recipes/rc-66-fulfillment-run/) |
| RC-67 | Transaction & Renewal History (quotes -> orders -> activated assets) |  | [`recipes/rc-67-transaction-renewal-history/`](recipes/rc-67-transaction-renewal-history/) |

### Enablement

| ID | Title | Standard | Folder |
|----|-------|----------|--------|
| RC-70 | Revenue Cloud Admin Demo Call Guide |  | [`recipes/rc-70-admin-demo-call-guide/`](recipes/rc-70-admin-demo-call-guide/) |

### Analytics

| ID | Title | Standard | Folder |
|----|-------|----------|--------|
| RC-80 | Revenue Dashboards (Revenue Insights, ACV Insights, Usage & Revenue) | Yes | [`recipes/rc-80-revenue-dashboards/`](recipes/rc-80-revenue-dashboards/) |
| RC-81 | ARR & SKU Insights |  | [`recipes/rc-81-arr-sku-insights/`](recipes/rc-81-arr-sku-insights/) |
| RC-82 | Billing & Finance Cockpit |  | [`recipes/rc-82-billing-finance-cockpit/`](recipes/rc-82-billing-finance-cockpit/) |
| RC-83 | Account Asset Portfolio Timeline | Yes | [`recipes/rc-83-account-asset-portfolio/`](recipes/rc-83-account-asset-portfolio/) |
| RC-84 | Billing Run (schedules -> invoices -> payments -> credits) |  | [`recipes/rc-84-billing-run/`](recipes/rc-84-billing-run/) |
| RC-85 | Collections Run (collection plans, promise to pay, dispute) |  | [`recipes/rc-85-collections-run/`](recipes/rc-85-collections-run/) |

### Knowledge

| ID | Title | Standard | Folder |
|----|-------|----------|--------|
| RC-K1 | Product Data Model |  | [`knowledge/rc-k1-product-data-model/`](knowledge/rc-k1-product-data-model/) |
| RC-K2 | Pricing References (Procedures, Data Model, Decision Tables) |  | [`knowledge/rc-k2-pricing-references/`](knowledge/rc-k2-pricing-references/) |
| RC-K3 | Pricing Procedure Aggregate to Quote Field |  | [`knowledge/rc-k3-pricing-aggregate-to-quote-field/`](knowledge/rc-k3-pricing-aggregate-to-quote-field/) |
| RC-K4 | CML Writing & Best Practices |  | [`knowledge/rc-k4-cml-writing/`](knowledge/rc-k4-cml-writing/) |
| RC-K5 | Document Templates & Data Mappers |  | [`knowledge/rc-k5-document-templates-data-mappers/`](knowledge/rc-k5-document-templates-data-mappers/) |
| RC-K6 | SOW Writer Design (superseded by RC-52) |  | [`knowledge/rc-k6-sow-writer-design/`](knowledge/rc-k6-sow-writer-design/) |
| RC-K7 | QuantumBit Standard Demo Pack |  | [`knowledge/rc-k7-quantumbit-demo-pack/`](knowledge/rc-k7-quantumbit-demo-pack/) |
| RC-K8 | Context Definitions |  | [`knowledge/rc-k8-context-definitions/`](knowledge/rc-k8-context-definitions/) |
| RC-K9 | Assets & Lifecycle Data Model |  | [`knowledge/rc-k9-assets-and-lifecycle/`](knowledge/rc-k9-assets-and-lifecycle/) |
| RC-K10 | Sales Transaction API Patterns |  | [`knowledge/rc-k10-sales-transaction-api/`](knowledge/rc-k10-sales-transaction-api/) |
| RC-K11 | Product Discovery & Indexing |  | [`knowledge/rc-k11-product-discovery-indexing/`](knowledge/rc-k11-product-discovery-indexing/) |
| RC-K12 | Approval Orchestration Design |  | [`knowledge/rc-k12-approval-orchestration/`](knowledge/rc-k12-approval-orchestration/) |
| RC-K13 | Advanced Approvals |  | [`knowledge/rc-k13-advanced-approvals/`](knowledge/rc-k13-advanced-approvals/) |
| RC-K14 | QuantumBit Catalog, Products & Branding |  | [`knowledge/rc-k14-catalog-products-branding/`](knowledge/rc-k14-catalog-products-branding/) |
| RC-K15 | Order of Operations: Creating Products |  | [`knowledge/rc-k15-product-creation-order/`](knowledge/rc-k15-product-creation-order/) |
| RC-K16 | Usage Products Setup |  | [`knowledge/rc-k16-usage-products-setup/`](knowledge/rc-k16-usage-products-setup/) |
| RC-K17 | Recurring Revenue Package (ARR, TCV, Multi-Year) |  | [`knowledge/rc-k17-recurring-rev-package/`](knowledge/rc-k17-recurring-rev-package/) |
| RC-K18 | Account Asset Portfolio |  | [`knowledge/rc-k18-account-asset-portfolio/`](knowledge/rc-k18-account-asset-portfolio/) |
| RC-K19 | Billing: Setup Decisions & Operations |  | [`knowledge/rc-k19-billing/`](knowledge/rc-k19-billing/) |
| RC-K20 | Usage, Rating & Rate Management |  | [`knowledge/rc-k20-usage-rating/`](knowledge/rc-k20-usage-rating/) |
| RC-K21 | Asset Lifecycle in Depth (amend, cancel, renew, swap) |  | [`knowledge/rc-k21-asset-lifecycle-in-depth/`](knowledge/rc-k21-asset-lifecycle-in-depth/) |
| RC-K22 | Ramped Quotes in Depth |  | [`knowledge/rc-k22-ramped-quotes/`](knowledge/rc-k22-ramped-quotes/) |
| RC-K23 | Negotiation Rounds & Quote Cloning |  | [`knowledge/rc-k23-negotiation-rounds/`](knowledge/rc-k23-negotiation-rounds/) |
| RC-K24 | Order Fulfillment (Dynamic Revenue Orchestrator) |  | [`knowledge/rc-k24-order-fulfillment-dro/`](knowledge/rc-k24-order-fulfillment-dro/) |
| RC-K25 | Collections (Billing) |  | [`knowledge/rc-k25-collections/`](knowledge/rc-k25-collections/) |
| RC-K26 | Salesforce Contracts (CLM) in Revenue Cloud |  | [`knowledge/rc-k26-salesforce-contracts/`](knowledge/rc-k26-salesforce-contracts/) |
| RC-K27 | Troubleshooting Triage |  | [`knowledge/rc-k27-troubleshooting/`](knowledge/rc-k27-troubleshooting/) |
| RC-K28 | Revenue Cloud Business APIs (field-tested calls) |  | [`knowledge/rc-k28-revenue-cloud-apis/`](knowledge/rc-k28-revenue-cloud-apis/) |
| RC-K29 | AI Tools & Playbooks: Design and Pairing |  | [`knowledge/rc-k29-ai-tools-and-playbooks/`](knowledge/rc-k29-ai-tools-and-playbooks/) |

## Notes

- Salesforce, Revenue Cloud, Agentforce and QuantumBit are trademarks of Salesforce, Inc. This library is not an official Salesforce product.
