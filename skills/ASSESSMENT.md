# RC library: where coding-agent skills should be created

**Status:** proposed · reviewed 2026-12-18 · updated after the library fixes in `main` 7e39f05 (all conflicts resolved)
**Scope:** every recipe (RC-00 to RC-83) and knowledge doc (RC-K1 to RC-K18) in this library as of the Dec 18 review, plus RC-36 and RC-K29 (added with S20 in RC-00 v2.9).
**Not yet assessed:** items added in RC-00 v2.9 for Release 264 adoption (RC-23, RC-24, RC-42 drafts, RC-67, RC-84, RC-K19 to RC-K21) and in v2.10 (RC-65, RC-66, RC-85, RC-K22 to RC-K28). Review them with the same scoring before mapping them to skills.
**Not in scope:** drafting the skill packages, changing recipes, org work.

## What a skill is here

A **skill** is a small package a coding agent loads on demand. It holds an entry file with a name and a one-line "use when…" description, plus `scripts/` and `reference/`. A skill does **one repeatable operation with variable inputs**, such as "activate a pricing procedure version safely".

A **recipe** builds one feature once ("deploy these files"). Recipes stay; they call skills for the operations they share.

## Main finding

Most recipes are one-off feature builds and should remain recipes. The value is in **about a dozen operations that 5 to 15 recipes each repeat**:
- Place Sales Transaction writes
- pricing procedure versions
- pricing sync and index
- safe page and permission patches
- ordered deploys
- lifecycle transactions
- document template deploy and test

Each of these carries its own error→fix lore, which every recipe re-explains today, sometimes differently. Turning them into skills gives one tested way to do each operation and shortens the recipes.

## Method

1. Every recipe and knowledge doc was read in full, with its scripts skimmed, and recorded with the same template: repeatable operations, existing scripts, known errors, customer-specific content, verdict.
2. Operations seen in two or more sources were merged into candidate skills.
3. Each candidate was scored 1–3 on four criteria (maximum 12):

| Criterion | 1 | 2 | 3 |
|---|---|---|---|
| Recurrence | one recipe | 2–4 recipes | 5 or more recipes |
| Variability | fixed inputs | some inputs | new inputs every demo |
| Risk | easy to undo | some traps | irreversible or many known errors |
| Tooling ready | nothing to lift | partial scripts | a working script exists |

4. Tiers:
   - **Tier 1** (score 10 or more, recurrence 3): build first.
   - **Tier 2** (8–9 and used by at least 2 recipes): build when a recipe that uses it is next touched.
   - **Tier 3** (7 or less, or used by only one recipe): optional.

## Recommended skills

| # | Skill | Tier | Score | Size | Absorbs / used by |
|---|---|---|---|---|---|
| S1 | [`rc-place-sales-transaction`](specs/rc-place-sales-transaction.md) | 1 | 12 | L | RC-11, RC-20, RC-22, RC-30, RC-31, RC-32, RC-33, RC-34 … |
| S2 | [`rc-pricing-procedure-versions`](specs/rc-pricing-procedure-versions.md) | 1 | 12 | L | RC-22, RC-02 (D-06), RC-00 cross-recipe rules 8, 30, 31 |
| S3 | [`rc-pricing-sync-and-index`](specs/rc-pricing-sync-and-index.md) | 1 | 11 | M | RC-20, RC-21, RC-22, RC-00 (A2 owner of sync and index) |
| S4 | [`sf-safe-metadata-patch`](specs/sf-safe-metadata-patch.md) | 1 | 12 | M | RC-02, RC-30, RC-31, RC-40, RC-52, RC-60, RC-61, RC-62 … |
| S5 | [`sf-recipe-deploy`](specs/sf-recipe-deploy.md) | 1 | 11 | M | every build recipe |
| S6 | [`rc-lifecycle-transactions`](specs/rc-lifecycle-transactions.md) | 1 | 11 | L | RC-60, RC-61, RC-62, RC-63, RC-64, RC-64.1, RC-81 seed, RC-00 storyline |
| S7 | [`rc-docgen-deploy-test`](specs/rc-docgen-deploy-test.md) | 1 | 10 | M | RC-50, RC-51, RC-40 (clause extract step), RC-52 |
| S8 | [`rc-docgen-template-authoring`](specs/rc-docgen-template-authoring.md) | 2 | 9 | M | RC-50 (Stage 2), RC-51 |
| S9 | [`rc-catalog-from-spec`](specs/rc-catalog-from-spec.md) | 2 | 9 | L | RC-20, RC-00 A2 |
| S10 | [`rc-usage-product-from-spec`](specs/rc-usage-product-from-spec.md) | 2 | 8 | M | RC-21 |
| S11 | [`rc-decision-matrix-and-context`](specs/rc-decision-matrix-and-context.md) | 2 | 9 | M | RC-22 |
| S12 | [`rc-demo-data-seed`](specs/rc-demo-data-seed.md) | 2 | 9 | M | RC-01, RC-81, RC-82 |
| S13 | [`sf-report-dashboard-generator`](specs/sf-report-dashboard-generator.md) | 2 | 8 | M | RC-80, RC-81, RC-82 |
| S14 | [`rc-selforg-callout`](specs/rc-selforg-callout.md) | 2 | 9 | S | RC-10, RC-30 (callout mode), RC-31, RC-41 |
| S15 | [`rc-org-truth-and-runbook`](specs/rc-org-truth-and-runbook.md) | 2 | 8 | M | RC-00 Wave 0 and Wave 4, RC-70 |
| S16 | [`sf-flow-xml-builder`](specs/sf-flow-xml-builder.md) | 3 | 7 | S | RC-30, RC-60, RC-62 |
| S17 | [`rc-approval-orchestration`](specs/rc-approval-orchestration.md) | 3 | 7 | M | RC-41, RC-43, future RC-42 |
| S18 | [`rc-quote-clause-library`](specs/rc-quote-clause-library.md) | 3 | 7 | M | RC-40 |
| S19 | [`rc-demo-call-guide-builder`](specs/rc-demo-call-guide-builder.md) | 3 | 8 | S | RC-70 |
| S20 | [`rc-agent-tool-and-playbook`](specs/rc-agent-tool-and-playbook.md) | 2 | 10 | M | RC-36, RC-41, RC-43 |

**Build order:** S1 → S2 → S3 → S4 → S5 → S6 → S7. Then Tier 2 as recipes are revised.

**20 proposed skills** (S20 was added in RC-00 v2.9 with RC-36 and RC-K29). The conflicts found during the review are all settled in the library.

## Verdict for every recipe

| RC | Recipe | Verdict | Feeds skills |
|---|---|---|---|
| RC-00 | Demo master runbook | Stays a recipe (orchestrator). Its briefs should call skills instead of repeating rules | S1–S7, S15 |
| RC-01 | Demo seed data | Recipe stays (data set); the loader becomes a skill | S12 |
| RC-02 | Demo org defaults | Recipe stays (D-xx catalogue = data); the rule engine becomes a skill | S4, S2 (rank) |
| RC-10 | Self-org OAuth | Recipe stays; setup and check become a skill | S14 |
| RC-11 | PST commit layer | Recipe stays (deployable classes); the operations go into S1 | S1 |
| RC-20 | Catalog, attributes, level pricing | Becomes a generator skill (spec-driven) | S9, S3, S1 |
| RC-21 | Usage-based products | Becomes a generator skill | S10, S3 |
| RC-22 | Partner pricing end to end | Recipe stays (partner specifics); procedure, matrix and test steps move to skills | S2, S11, S3, S1 |
| RC-30 | Guided selling quote | Recipe stays; flow helpers and the graph builder move to skills | S16, S1, S4 |
| RC-31 | Ramp lines builder | Stays a recipe (UI) | S1, S14, S4 |
| RC-32 | Custom product list | Stays a recipe; deploy steps go to S5 | S5, S1 |
| RC-33 | Reconfigure bundle line | Stays (snippets); write patterns go to S1 | S1 |
| RC-34 | Line editor row actions | Stays (snippets); delete-subtree goes to S1 | S1 |
| RC-35 | Quote group workspace | Stays a recipe | S1, S5 |
| RC-36 | AI quoting tools for MCP clients (ramp, deal evaluation, playbooks) | Stays a recipe (tool code); tool contract, MCP exposure and playbook pairing move to a skill | S20, S1, S6, S17 |
| RC-40 | Quote clauses | Recipe stays; the clause library becomes an optional generator skill | S18, S4, S7 |
| RC-41 | Approval tools for AI agents | Stays a recipe (code drop) | S14, S17 |
| RC-43 | Approve in Slack | Stays a recipe (browser only) | S17 (context) |
| RC-50 | Quote document template | Recipe stays; deploy, test and authoring move to skills | S7, S8 |
| RC-51 | Merged quote lines | Stays a recipe | S7, S8 |
| RC-52 | SOW writer | Stays a recipe | S5, S4, S7 |
| RC-60 | Close Won, contract and order | Stays a recipe (generator with prefix) | S16, S6, S4 |
| RC-61 | Renewals, upsell, date sync | Stays a recipe | S6, S4 |
| RC-62 | Renewal quote from opportunity | Stays a recipe | S6, S16, S4 |
| RC-63 | Asset groups | Stays a recipe (data model) | S5 |
| RC-64 | Amend contract by groups | Stays a recipe | S6, S4 |
| RC-64.1 | Amend contract: all assets | Stays a recipe (could later merge with RC-64 behind a scope flag) | S6, S4 |
| RC-70 | Admin demo call guide | Becomes an optional skill | S19, S15 |
| RC-80 | Revenue dashboards | Stays a recipe (bundle) | S5, S13 |
| RC-81 | ARR and SKU insights | Recipe stays; its generator and seeder move to skills | S13, S12, S6 |
| RC-82 | Billing and finance cockpit | Stays a recipe (bundle) | S5, S12, S13 |
| RC-83 | Account asset portfolio | Stays a recipe | S4 |

## Knowledge docs become skill reference material

| Doc | Becomes reference for |
|---|---|
| RC-K1 product data model, RC-K14 catalog and branding, RC-K15 product creation order | S9 |
| RC-K2 pricing references | S2, S3, S11 |
| RC-K3 aggregate to quote field | S2, S11 (troubleshooting) |
| RC-K4 CML writing | S9 (CML notes; a "link constraint model ports" skill later) |
| RC-K5 document templates and data mappers | S7, S8 |
| RC-K6 SOW writer design | archive (superseded by RC-52) |
| RC-K7 QuantumBit demo pack | default inputs for S15, S18, S17 |
| RC-K8 context definitions | S11 |
| RC-K9 assets and lifecycle | S6 |
| RC-K10 sales transaction API | S1 |
| RC-K11 product discovery and indexing | S3 |
| RC-K12 approval orchestration, RC-K13 advanced approvals | S17, S14 |
| RC-K29 AI tools and playbooks: design and pairing | S20 |
| RC-K16 usage products | S10 |
| RC-K17 recurring revenue package | S13 (context), RC-80 |
| RC-K18 account asset portfolio | RC-83 (no skill) |

## Conflicts found between recipes (all resolved)

A skill must state one rule. These disagreements were found during the review and have since been settled in the library (`main` 7e39f05 and d126fe3).

| # | Conflict | Where | Resolution |
|---|---|---|---|
| C1 | `initiateAmendment`: pass `amendContractId` or not | RC-64, RC-64.1, RC-81 seeder | **Resolved (tested):** optional; pass it only when every asset is linked to that contract (AssetContractRelationship), otherwise the call fails with "Asset <id> doesn't belong to <contract>". Documented in RC-64, RC-64.1, RC-81 and RC-K9 |
| C2 | Renewal term unit | RC-61 vs RC-62 / RC-K9 | **Resolved:** RC-61 uses 1 / Annual (the selling model's unit) |
| C3 | RC-30 pricing mode | RC-30 | **Resolved earlier:** in-org by default, label switch to callout |
| C4 | Product index deploy API | RC-20 vs RC-K11 | **Resolved:** RC-20 tries the API first, then the UI |
| C5 | Flow quick actions on the highlights panel | RC-61 vs RC-60 / RC-62 | **Resolved:** RC-61 adds them through the FlexiPage |
| C6 | Bundle unpacker formats | RC-80 vs RC-82 | **Resolved:** one shared unpack.py reads both layouts |
| C7 | Tool and version drift | RC-52 `jq`; `RevConnectCallout` API 65.0 | **Resolved:** RC-52 uses Python; `RevConnectCallout` defaults to 68.0 |
| C8 | Slack recipe numbering | RC-43 | **Resolved earlier:** RC-43 |

## Customer-neutral rules for drafting

- Lift scripts from this library's copies only (neutral prefixes `QB_`, `QC_`, `QLM_`, `RLM_`; RC-52 SOW classes are `SowLabor*` after d126fe3). Re-run a customer-name scan on anything lifted.
- No org Ids, record Ids, usernames, org aliases or customer names in skill files. Examples use QuantumBit catalog names, `DEMO-` codes and `.example` domains.
- Placeholders in scripts use `<PLACEHOLDER>`; inputs come from arguments or a spec file.

## Next steps

1. Draft S1–S3 as packages under `skills/<name>/`, each with scripts and a dry-run test.
2. Point RC-00's briefs and the affected recipes at the skills, so the recipes shrink.
3. Draft S4–S7, then Tier 2 as recipes are revised.
