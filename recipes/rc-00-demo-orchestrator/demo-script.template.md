# Demo Script: {{demo.name}} (RC-00 v2)

> Template: the **narrative** (what to say per scene). The exact clicks, expected values and fixes are in the presenter **Click Path workbook** (`presenter/<Demo name> Click Path.xlsx`, built by A0 from a real capture walk). A0 fills this file into `/workspace/shared/revcloud-demo/demo-script.md` in Wave 4:
> - Replace each `{{spec.*}}` value from the spec and each `[[ledger.*]]` link from the ledger.
> - **Delete any scene whose recipe was not selected** (each scene shows its RC id).
> - Mark fallback scenes with **(fallback)**.
>
> The `{{…}}` values here are document fields, not credentials.

**Customer:** {{demo.customer}} · **Presenter:** {{demo.presenter}} · **Date:** {{demo.demoDate}} · **Org:** {{org.alias}}

## Pre-demo checklist (15 minutes before)
- [ ] The ledger `status` is `done`, and all selected gates are open.
- [ ] Logged in as the demo user, in the app that has the Opportunity/Quote pages with the custom buttons.
- [ ] The pricing sync is fresh if anything changed today.
- [ ] Repeatable scenes are reset (see each scene's Reset line).

## Narrative
{{demo.customer}} sells {{catalog.catalog.description}}. Today we follow **{{storyline.accounts[0].name}}** from first quote to renewal, in one platform.

---

### Scene 1: A believable book of business (RC-01)
**Show:** Accounts and the opportunity pipeline (seeded data), and the Demo Scenario field on the storyline account.
**Say:** "Real pipeline, real accounts. Our deal sits alongside them."

### Scene 2: The catalog reps browse (RC-20, RC-21)
**Show:** Browse Catalogs → the category tree → term and one-time prices → the usage plan with allowance and tiered rates.
**Links:** Catalog [[ledger.ids.catalog]]

### Scene 3: Level pricing and bundle guard rails (RC-20, bundles)
**Show:**
1. On a quote line: Configure → change the level → Update Prices → open the waterfall.
2. Add **{{bundles[0].name}}**: the defaults expand. A CML Error blocks an invalid choice.

**Note:** uplifts show as negative discounts; call them "level uplifts".

### Scene 4: Guided quote in one click (RC-30)
**Show:** Opportunity [[…opportunities[0]]] → **Guided Quote** → solution area → scope and automation → API usage → term and discount → Confirm → the repriced quote (card-legacy: **{{guidedSelling.brandLabel}}** → needs → volumes → term → Build Quote).
**Expected total:** {{expectedResults.guidedQuoteTotal}} · **Quote:** [[…quotes[0]]]
**Repeatable:** yes, on a fresh ZZ-TEST opportunity.

### Scene 5: Multi-year ramp (RC-31)
**Show:** Quote → **Build Ramp Schedule** → Yearly, 3 segments, 5% / 10% uplift → apply. Year 1–3 groups appear, the term is 36 months, and the end date is set.
**Say:** "One quote carries the whole three-year deal: no extra opportunities, no spreadsheets."

### Scene 6: Shape the deal in the workspace (RC-35 with RC-32)
**Show:**
1. Groups linked to {{workspace.linkedObjectLabel}}s.
2. Add Products into a group, then **Configure** a bundle *before* it's added.
3. Inline-edit quantity and discount, then **Delete Line**.

The Grand Total updates live.
**(fallback)** If RC-35 isn't selected, use the native Transaction Line Editor.

### Scene 7: Partner deal (RC-22)
**Show:** Set the Partner Account on a quote. The partner discount % is applied (if pricing wiring is on), or show the partner lookup table.

### Scene 8: Terms write themselves (RC-40)
**Show:** Quote → payment terms **Net 45**, tick Auto Renewal. Clauses appear in Quote Terms, and the Net 30 clause is swapped out.
**Say:** "Legal language follows the deal, and reps never copy and paste terms."

### Scene 9: Ask the agent about approvals (RC-41)
**Show:**
1. In Slack or Agentforce: "Does quote [[…quotes[0]]] need approval, and why?" The agent names each approver and the trigger (discount 20% → Manager; Auto Renewal → Legal), and suggests what would avoid it.
2. "Submit it." → Pending.
3. The approver approves.

### Scene 10: The proposal (RC-50 / RC-51 / RC-52)
**Show:** Create Proposal → **{{proposal.clone.targetTemplate}}**: the branded PDF, with Year 1–3 sections and the "Special Terms" clauses.
**Or (RC-51, merged-customer):** the customer quote: a pricing summary by product (merged rows), Subtotal / Discount / Total, terms, and Appendix A per group.
**Or (RC-52):** the Statement of Work tab → AI draft → Export PDF.
**Branding:** standard demo = the org's active theme (logo and colours); custom demo = the customer's assets.

### Scene 11: Contract first, then order (hard rule; RC-60)
**Show:**
1. On the approved quote, **create the contract and activate it** [[…contracts[0]]].
2. On the opportunity, click **Close Won & Create Order**: the checks pass, the opportunity is Closed Won, the quote is Accepted, and the order screens open → Order [[…orders[0]]].

**Say:** "No order without an activated contract. The process enforces it."
**Backup:** run it first on a quote without a contract, to show the "nothing was changed" message.

### Scene 12: Assets (RC-61)
**Show:** Activate the order, then the account's Assets, with lifecycle dates, MRR and renewal terms.

### Scene 13: Mid-term upsell (RC-61)
**Show:** Contract → Amend → add {{storyline…scenes[S8].addProducts}}. The upsell opportunity is created automatically, and the end date follows the contract.

### Scene 14: Renewal (RC-62, or RC-61)
**Show:**
1. Renewal opportunity → **Renewal Quote**.
2. The table lists the renewable assets, all ticked. Bundle children are hidden because they renew with their parent, and a warning appears if the opportunity already has quotes.
3. Optionally untick one asset, then Next → the renewal quote, with Renew lines (including the upsell) dated one term after the current end.

**Say:** "Renewals start from what the customer actually owns, and the rep decides what to carry forward."
**Close:** "Catalog to renewal, with controls at every step."

---

## If something breaks live
| Symptom | Quick recovery |
|---|---|
| Prices blank | Switch to the backup storyline quote. After the demo, run the pricing sync |
| Product not in Browse | Use the backup quote. After the demo, rebuild the index |
| Guided quote or ramp errors | Open the pre-built storyline quote (Scenes 4–5 links) |
| Approval preview "unavailable" | Show the submitted approval on the storyline quote. After the demo, re-authenticate the RevCloud principal |
| Close Won says "no activated contract" | Expected if the contract isn't activated. Activate it, then rerun (that's the rule working) |
| Renewal Quote shows "No Renewable Assets" | Open the existing renewal quote link. After the demo, check RenewalTerm on the assets |
