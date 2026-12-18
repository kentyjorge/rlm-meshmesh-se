# RC-00 Run-Time Recipe Menu (A0, Wave 0)

A0 runs this menu at the start of every run, before intake, deploys or data changes. Its output is the confirmed recipe selection, written to `spec.modules` and `ledger.selection`, then frozen.

Data source: `recipe-registry.json`. Each entry has `rcId`, `displayName`, `slug`, `menuGroup`, `presets[]`, `requires[]`, `optionalWith[]`, `alwaysOn`, `supersedes[]`.

## Step 1: Attachment check (silent)
```bash
ls /workspace/.refs
```
Mark each registry entry with a `slug` as **attached** (its folder exists) or **missing**.
- Knowledge references match by folder stem, because their folders carry a random suffix.
- RC-K7–K12: if a K doc isn't attached, check for its source upload (`altSources` / `altStems` in the registry). If neither exists, list it in the summary as "knowledge missing". It never blocks the run, but a standard demo without RC-K7 asks the storyline questions at intake.
- Recipes created in a chat may not sync into a new workbench, so missing ones are expected. They are flagged here; Step 4 deals with them.
- **Attach list (show it before Step 2).** Print the exact reference names to attach for the Standard set and for any preset the user mentions, e.g. "RC-30 Quoting · Guided Selling Quote Flow". Ask the user to attach the missing ones now. A run must not start with a missing #Standard recipe unless the user explicitly drops it in Step 4 (a field run lost RC-11, RC-22, RC-30 and RC-41 this way). Some references carry an older title (e.g. the Slack layouts recipe is titled "RC-41 … Approve in Slack", the dashboards "RC-70 …"): match by `slug`, and show the registry name (RC-43, RC-80, RC-81).
- **Run notes:** read every `runNotes` reference in the registry (field reports from earlier runs) before Wave 0, and apply their rules.

## Step 2: Preset (one question)
Ask with AskUserQuestion (single select):

> **Which demo do you want to build?**

| Option | Recipes pre-ticked |
|---|---|
| **Standard set (Recommended)** | The 17 #Standard recipes (registry `standard: true`): RC-01, RC-02, RC-10, RC-22, RC-30, RC-31, RC-40, RC-41, RC-43, RC-50, RC-52, RC-60, RC-61, RC-62, RC-64.1, RC-80, RC-83, plus their dependency RC-20 |
| **Full demo** | Every recipe whose `presets` contains `full` |
| **Quote-to-cash core** | RC-01, RC-20, RC-30, RC-40, RC-41, RC-50, RC-60, RC-61, RC-62 (+ foundation) |
| **Custom** | Nothing pre-ticked; you pick everything in Step 3 |

"Catalog & pricing only" (RC-20, RC-21, RC-22 + foundation) is still available: type it in "Other".

RC-10 isn't shown as a choice: it comes in through `requires` (RC-31, RC-41) or when RC-30 runs in callout mode. RC-11 is added automatically only with RC-32 to RC-35 (they call its classes). Step 4 explains both.

## Step 3: Tweak by group (one call, four multi-select questions)
Mark each option label `(selected)` when the preset pre-ticked it, and mark missing recipes `(not attached)`. Use exactly these four questions, with four options each:

1. **Catalog & pricing:** which recipes?
   - RC-20 Products, Attributes & Level Pricing (required by most others)
   - Bundles & configuration rules (knowledge-guided, RC-K1/RC-K4)
   - RC-21 Usage-Based Products
   - RC-22 Partner Pricing Lookup Table
2. **Quoting & documents:** which recipes?
   - RC-30 Guided Selling Quote Flow (prices in-org; no RC-10 needed)
   - RC-31 Ramp Lines Builder (needs RC-10)
   - RC-35 Quote Group Workspace (includes RC-32 product list, Configure and Delete Line)
   - Proposal documents: RC-50 Quote Template (QB_Customer_Quote, + customer brand copy for custom demos) and RC-52 SOW Writer
3. **Deal desk & analytics:** which recipes?
   - RC-40 Quote Clauses
   - RC-41 Quote Approval Tools for AI Agents (+ RC-43 Approve in Slack)
   - RC-80 Revenue Dashboards (Revenue Insights, ACV Insights, Usage & Revenue)
   - RC-81 ARR & SKU Insights
   - RC-82 Billing & Finance Cockpit (needs Revenue Cloud Billing; full preset only)
   - RC-83 Account Asset Portfolio Timeline (asset MRR chart on the Account page; #Standard)
4. **Lifecycle & data:** which recipes?
   - RC-01 Demo Org Seed Data (+ RC-02 Demo Org Defaults, always pre-ticked: spin-up clean-ups D-01…)
   - RC-60 Close Won, Contract & Create Order
   - RC-61 Renewals, Amendment Upsell & Date Sync (+ RC-62 Renewal Quote v2)
   - Amend Contract: RC-64.1 All Assets (default, no RC-63) or RC-63 Asset Groups + RC-64 Amend by Groups

**Only through "Other"** (type e.g. "add RC-70"):
- RC-32/33/34 standalone (custom product list + line actions for another host editor);
- RC-51 Merged Quote Lines (+ Customer Quote);
- RC-70 Admin Demo Call Guide (optional, read-only, Wave 4);
- RC-36 AI Quoting Tools for MCP Clients (ramp, rebuild, deal evaluation + AI-client/Slack playbooks; needs RC-10 + RC-31, pairs with RC-41);
- RC-67 Transaction & Renewal History (A4 seed after RC-60: activated orders and assets in four renewal windows), then optionally RC-84 Billing Run (needs Revenue Cloud Billing) and RC-24 Usage Rating Run (needs RC-21). RC-67 always runs before RC-84 and RC-24;
- after RC-67: RC-66 Fulfillment Run (DRO plans), RC-84 → RC-85 Collections Run (needs Billing + collections); RC-65 Negotiation Rounds (A5, after RC-41; needs RC-67's script);
- drafts, only on request and marked unvalidated: RC-23 Bundles & Configuration Rules (closes G-03 once validated), RC-42 Approval Orchestration (closes G-07 once validated);
- single parts of a combined option: "drop RC-43", "drop RC-52", "drop RC-64".
- for amend by groups instead of the default: "add RC-64" (adds RC-63, removes RC-64.1).

Combined options: ticking "RC-41 (+ RC-43)" selects both; ticking "Proposal documents" selects RC-50 and RC-52; ticking "RC-63 (+ RC-64)" selects both.

Your answers replace the preset ticks for that group. Free text in "Other" is applied literally where it is clear, for example "drop RC-22" or "add RC-52"; otherwise ask once to clarify.

## Step 4: Resolve (deterministic)
Apply these rules in order, and record a reason for every change:
1. **RC-10 by need (v2.2):** RC-10 is no longer always on. Add it when RC-31 or RC-41 is selected (`requires`) or when `guidedSelling.pricingMode = callout`; reason "needed for the SelfOrgNC callout". RC-30 prices in-org and doesn't need it. RC-11 comes in only through `requires` (RC-32 to RC-35).
2. **Requires:** for each selected recipe, add every hard `requires` entry, transitively. Examples:
   - RC-22 → RC-01, for partner accounts (or the user's own partner accounts)
   - RC-35 → RC-32 → RC-11
   - RC-31 → RC-10, RC-61
   - RC-41 → RC-10 (+ RC-40 recommended)
   - RC-60 → RC-61 quote fields (v3 creates and activates the contract itself)
   - RC-64 → RC-63, and RC-64 removes RC-64.1 (`supersedes`: "same Amend Contract button, by groups")
   - RC-43 → a working approval flow (RC-K12); RC-41 recommended
   - every quoting recipe → RC-20
3. **Supersedes and autoWith:**
   - If RC-35 is selected, remove the standalone RC-33/RC-34 — "already included in RC-35".
   - If RC-61 is selected, add RC-62 (`autoWith`) — "Renewal Quote v2 replaces RC-61's v1 renewal-quote flow and action". RC-62 is dropped only when you ask for it in "Other".
4. **Hard rules:**
   - **Contract before order:** with RC-60 selected, Close Won & Create Order creates and activates the contract before the order (storyline S5 + S6 are one click). Without RC-60, the storyline keeps a separate contract step before the order.
   - **Approve before close:** RC-60 has no approval gate by default, so the storyline approves the quote (S4) before S6.
   - **Asset groups before activation:** if RC-63 is selected, it deploys in Wave 1, before any storyline order is activated.
   - **Dashboards after the storyline:** RC-80 / RC-81 recalculate after the storyline (Wave 3); RC-82 seeds and refreshes its dashboards, RC-83 needs the storyline's assets.
   - **RevCloud only:** RC-41 never deploys its own credentials.
5. **Single proposal mode:** if more than one of RC-50/51/52 is selected, keep all deploys but ask which one the storyline scene shows (`proposal.mode`: template, merged, merged-customer or sow). RC-50 always builds QB_Customer_Quote (Stage 1); a custom demo adds the brand copy (Stage 2).
6. **Missing recipes:** for each selected but missing recipe, ask "Attach it now, or drop it from this run?" Dropping removes any recipe that requires it, and tells you which ones were removed.
7. **Capability gaps** are found in Wave 0 preflight, after this menu. Unprovisioned capabilities drop the recipe there, with a message.

## Step 5: Summary and confirmation
Show this table:

| RC | Recipe | Agent | Wave | Attached | #Standard | Why included |
|---|---|---|---|---|---|---|
| RC-10 | Foundation · Self-Org OAuth (RevCloud) | A1 | 1 | yes | yes | required by RC-31 |
| RC-31 | Quoting · Ramp Lines Builder | A3 | 2 | yes | yes | your choice |
| RC-32 | Quoting · Custom Product List | A3 | 2 | yes | | required by RC-35 |
| … | | | | | |

Then show:
- **gates in play:** G0, G1, G2, plus G2b, G2c and G4 if they apply;
- **the storyline scene order**;
- **items needing your input later:** approval flow name, rules digest, linked-object name, partners, customer branding (Stage 2 only), Slack workspace admin (RC-43), dashboard running user (RC-80/81).

Ask:

> **Run with this selection?**
> - Confirm
> - Change selection (back to Step 3)
> - Cancel

## Step 6: Persist
- `spec.modules`: `{ "<rcId>": true | false }` for every registry entry.
- `ledger.selection`: `{ preset, selected: [rcId…], added: [{rcId, reason}], removed: [{rcId, reason}], confirmedAt }`.
- Phases of unselected recipes → `status: skipped`. **Pseudo-phases are not in `modules`**, so never skip them by that rule:
  - `A2-pricing-sync` (RC-20S) runs when any of RC-20, RC-20B, RC-21, RC-22 is selected;
  - `A4-storyline` (RC-00S) runs when any quoting or lifecycle recipe is selected;
  - `A0-click-path` runs when `clickPath.enabled`;
  - `A2-bundles` (RC-20B) follows `modules`.
- Then continue with intake (recipe.md, Wave 0 step 3).
