# Click Path Scene Library (RC-00, Wave 4 `A0-click-path`)

A0 walks these scenes in the browser on the **capture** account set. It writes what it observes to `click-path.capture.json`, then `build_click_path.py` turns the capture into the presenter workbook. One scene becomes one workbook tab.

## How to read a scene block

Each scene is one fenced `json` block. The generator parses every block in this file.

| Field | Meaning |
|---|---|
| `key`, `title`, `order` | Tab identity. The tab name is `<n> <title>`, numbered in `order` among the selected scenes |
| `rc` | The scene is included when **any** of these rcIds is selected (`spec.modules`) |
| `account` | `fresh` (account 1: open opportunity, no quotes) or `established` (account 2: storyline built through activated assets) |
| `steps[]` | Rows on the tab |
| `steps[].where` | Page and persona, e.g. "Opportunity, presenter" |
| `steps[].click` | Template text. Tokens: `<<account>>`, `<<opp>>`, `<<quote>>`, `<<order>>`, and any `<<spec.path>>` (angle brackets, never double braces, which trigger the credential prompt) |
| `steps[].capture` | What the walker must read off the screen and record. It becomes "What you should see" with the **observed** values |
| `steps[].ifNot` | Known waits or pitfalls. The walker appends observed waits over 10 seconds |
| `ifBreaks[]` | Rows for the "If something breaks" tab: `{see, cause, fix}` |

## Walker rules (A0)

1. **Read the browser guidance first.** Open the org through its own login link and take the browser lock. Use the presenter user (`$.clickPath.presenterUser`).
2. **Stay on the capture set.** Use `ZZ Capture <name> <n>` accounts only. Never touch the live or rehearsal sets.
3. **After each click,** wait until the page settles, then take an accessibility snapshot. Record:
   - the exact values named in `capture`: totals with cents, counts, toast and dialog text, names;
   - the seconds until the result showed;
   - the status: `ok`, `slow` (more than 10 s) or `failed`.
4. **When a step fails,** retry it once. Then match the error against the registry's `knowledgeTriggers` and apply the fix if it's in A0's scope (ask A2 through the ledger for a pricing or index refresh). Then re-walk the scene. If it still fails, record `failed` with the real message, write an `ifBreaks` row from what you saw, and carry on to the next scene.
5. **Approvals:** when a step needs another user's action, record who it's assigned to (from `ApprovalWorkItem`). If that user isn't the presenter, the click text becomes "Sign in as <name> …". Don't create users.
6. **Wording:** plain imperative sentences. No record ids, and no internal names that aren't on screen.

---

## Scene: Catalog and pricing (RC-20, RC-21)
```json
{"key": "catalog", "title": "Catalog", "order": 5, "rc": ["RC-20", "RC-21"], "account": "fresh",
 "steps": [
  {"where": "Opportunity, presenter", "click": "Open <<account>>, then <<opp>>. Click New Quote.", "capture": "Quote name and the empty line editor (line count 0).", "ifNot": "The quote can take more than 10 seconds to open; wait for the quote page before clicking."},
  {"where": "Quote, header overflow menu", "click": "Click Show more actions, then Browse Catalogs. Open the <<spec.catalog.existing.defaultDiscoveryCatalog>> catalog and its categories.", "capture": "Catalog name, category names in order, number of products in the first category.", "ifNot": "If a product is missing, the search index is older than the product (If something breaks)."},
  {"where": "Browse Catalogs", "click": "Search for <<spec.catalog.expectedResults.spotChecks[0].sku>> and read its price on <<spec.sellingModels.term>>.", "capture": "Product name, selling model and list price as shown.", "ifNot": ""}
 ],
 "ifBreaks": [
  {"see": "A product doesn't show in Browse Catalogs.", "cause": "The catalog search index is older than the product.", "fix": "Run python3 -I rebuild_index.py and search again after it prints ACTIVE."},
  {"see": "Adding a product fails with a message that product and price information couldn't be retrieved.", "cause": "The pricing tables are older than the last catalog change.", "fix": "Run python3 -I refresh_pricing.py, wait for every table to report a new sync time (and 60-70 seconds after the sync), then add the product again."}
 ]}
```

## Scene: Guided quote (RC-30)
```json
{"key": "guided-quote", "title": "Guided quote", "order": 10, "rc": ["RC-30"], "account": "fresh",
 "steps": [
  {"where": "Opportunity, presenter", "click": "Open <<account>>, then <<opp>>. Click Guided Quote.", "capture": "Opening text ('Building a quote for …').", "ifNot": "If the button is missing, switch to the app that holds the Opportunity record page with the action."},
  {"where": "Guided Quote: Solution Area", "click": "Leave Integration and API solutions selected and click Next.", "capture": "Next screen title.", "ifNot": ""},
  {"where": "Guided Quote: Scope", "click": "Choose Holistic solution, set automation and workflow to Yes, click Next.", "capture": "Next screen title.", "ifNot": ""},
  {"where": "Guided Quote: API Usage", "click": "Choose High, leave Government client at No, click Next.", "capture": "API quantity default on the next screen.", "ifNot": ""},
  {"where": "Guided Quote: Term and Discount", "click": "Keep the start date, type 36 in Term (months) and 15 in Discount, click Next.", "capture": "End date shown on the confirm screen.", "ifNot": ""},
  {"where": "Guided Quote: Confirm", "click": "Read the bill of materials, then click Next.", "capture": "Each BOM row with its per-year amount, the estimated total and the approval note.", "ifNot": "The estimate excludes the Complete Solution components; the final price shows after repricing."},
  {"where": "Guided Quote: Created", "click": "Read the result, then click the quote link.", "capture": "Quote name and number, grand total, and whether 'Some steps need attention' appears.", "ifNot": "Building and repricing takes about N seconds; wait for the result screen."},
  {"where": "Quote, line editor", "click": "Read the lines.", "capture": "Line count, each product with quantity and net total, grand total.", "ifNot": "If the total reads 0, reload the page once; pricing finishes in the background."}
 ],
 "ifBreaks": [
  {"see": "The result screen lists 'Some steps need attention'.", "cause": "A line could not be added (missing Term Annual price or inactive product).", "fix": "Read the message, fix the price entry, and run the Guided Quote again on a new opportunity."},
  {"see": "The result says 'Reprice: HTTP 401'.", "cause": "The RevCloud callout is no longer signed in.", "fix": "Re-authenticate the RevCloud principal (RC-10 step 8), then click Reprice on the quote or rerun the Guided Quote."}
 ]}
```

## Scene: Ramp (RC-31)
```json
{"key": "ramp", "title": "Ramp", "order": 20, "rc": ["RC-31"], "account": "fresh",
 "steps": [
  {"where": "Quote from the guided quote scene, presenter", "click": "On <<quote>> click <<spec.ramp.actionLabel>>.", "capture": "Dialog title and the default segment type.", "ifNot": ""},
  {"where": "Ramp builder", "click": "Choose Yearly, 3 segments, uplift 5% in year 2 and 10% in year 3, then apply.", "capture": "Segment names and dates, and the confirmation message.", "ifNot": "Applying takes about N seconds."},
  {"where": "Quote, line editor", "click": "Reload the quote and read the groups.", "capture": "Year 1–3 group totals and the net unit price in each segment, quote term (months), end date, grand total.", "ifNot": "If the term reads 35 months, the date-sync flow has not run; reload once."}
 ],
 "ifBreaks": [
  {"see": "The ramp builder fails with an HTTP 401.", "cause": "The RevCloud callout is no longer signed in.", "fix": "Re-authenticate the RevCloud principal (RC-10 step 8) and apply again."},
  {"see": "The ramp builder says it couldn't access the credential.", "cause": "The presenter lacks the permission set that grants the RevCloud principal.", "fix": "Assign that permission set (RC-10 Step 7) and apply again."},
  {"see": "Year 3 looks lower than expected for two uplifts.", "cause": "Uplifts don't compound: each segment is relative to the Year 1 price.", "fix": "Expected (for example 10,000 / 10,500 / 11,000)."}
 ]}
```

## Scene: Workspace (RC-35, RC-32)
```json
{"key": "workspace", "title": "Workspace", "order": 30, "rc": ["RC-35", "RC-32"], "account": "fresh",
 "steps": [
  {"where": "Quote, workspace tab", "click": "Open <<quote>> and the workspace. Create a group and link a <<spec.workspace.linkedObjectLabel>>.", "capture": "Group name and linked record shown.", "ifNot": ""},
  {"where": "Workspace, Add Products", "click": "Select the group, click Add Products, add one simple product and configure one bundle before adding it.", "capture": "Lines in the group, bundle components indented, group total.", "ifNot": "If Configure is missing, the discovery classes are not deployed (gap G-08)."},
  {"where": "Workspace grid", "click": "Change a quantity and a discount inline, click Save. Delete a throwaway line from the row menu.", "capture": "Grand total before and after, line count after the delete.", "ifNot": ""}
 ],
 "ifBreaks": [
  {"see": "The quote shows Transaction Incomplete after an edit.", "cause": "A save ran before pricing finished.", "fix": "Click Recalculate in the workspace and wait for the totals."}
 ]}
```

## Scene: Partner deal (RC-22)
```json
{"key": "partner", "title": "Partner deal", "order": 40, "rc": ["RC-22"], "account": "fresh",
 "steps": [
  {"where": "Quote header, presenter", "click": "On <<quote>> set the partner account to <<spec.partnerPricing.partners[0].name>> and save.", "capture": "Partner field value and any toast.", "ifNot": ""},
  {"where": "Quote, line editor", "click": "Reprice the quote and read the lines.", "capture": "Partner Discount % and Partner Unit Price per line (e.g. 30% and 252 on a 360 line), the unchanged net unit price, and the Partner Discount row in the price waterfall.", "ifNot": "Wait a minute after any pricing sync before repricing."}
 ],
 "ifBreaks": [
  {"see": "The partner discount shows 10% instead of the partner's rate.", "cause": "The quote went to the distributor pricing procedure because the partner has a billing address.", "fix": "Use the demo partner without a billing address (RC-22 Step 1b)."},
  {"see": "No partner fields are filled in.", "cause": "The partner pricing version isn't really active, or the sync hasn't finished.", "fix": "Check the active pricing procedure version (activated by deploy), wait a minute, reprice."}
 ]}
```

## Scene: Clauses (RC-40)
```json
{"key": "clauses", "title": "Clauses", "order": 50, "rc": ["RC-40"], "account": "fresh",
 "steps": [
  {"where": "Quote details, presenter", "click": "On <<quote>> set Payment Terms to Net 45, tick Auto Renewal, save.", "capture": "Saved values.", "ifNot": ""},
  {"where": "Quote, Quote Terms", "click": "Open Quote Terms.", "capture": "Clause names in order, and that the Net 30 clause is gone.", "ifNot": "Clauses update on save; reload once if the list is unchanged."}
 ],
 "ifBreaks": [
  {"see": "No clauses appear after save.", "cause": "The clause flows are inactive or the user lacks the clause permission set.", "fix": "Check the two clause flows are active and the presenter has the clause permission set (RC-40)."}
 ]}
```

## Scene: Approval (RC-41)
```json
{"key": "approval", "title": "Approval", "order": 60, "rc": ["RC-41"], "account": "fresh",
 "steps": [
  {"where": "Agent (Slack, Agentforce or MCP client)", "click": "Ask: Does quote <<quote>> need approval, and why?", "capture": "Approvers named, the reasons given and the tool the agent used.", "ifNot": "If the agent says the preview is unavailable, re-authenticate the RevCloud callout."},
  {"where": "Agent", "click": "Ask the agent to submit it.", "capture": "Status returned (Pending).", "ifNot": ""},
  {"where": "Quote, Approvals tab, approver", "click": "Sign in as the assigned approver, open <<quote>>, Approvals tab, approve.", "capture": "Approver name, step name, and the quote status after the last approval.", "ifNot": "A later approver sees nothing until the earlier step is approved."}
 ],
 "ifBreaks": [
  {"see": "Submit says the quote is already in review.", "cause": "It was submitted earlier and the approval is still open.", "fix": "Open the Approvals tab; nothing was submitted twice."},
  {"see": "The quote never routes for approval.", "cause": "The quote's approval level is empty because it wasn't repriced.", "fix": "Reprice the quote, then submit again (RC-K12)."}
 ]}
```

## Scene: Proposal (RC-50, RC-51, RC-52)
```json
{"key": "proposal", "title": "Proposal", "order": 70, "rc": ["RC-50", "RC-51", "RC-52"], "account": "fresh",
 "steps": [
  {"where": "Quote header, presenter", "click": "On <<quote>> click Create Proposal, choose <<spec.proposal.template.base>> (or the customer copy for a custom demo), generate.", "capture": "Template names in the list (QB_Customer_Quote and any customer copy), generation time, file name, page count.", "ifNot": "Generation takes about N seconds; the first run of the day is slower."},
  {"where": "Quote, Files", "click": "Open the PDF.", "capture": "Logo and blue rules, Bill To / Ship To, Quote Date and Expires, bundle children indented with a dash, grand total equal to the quote, Special Terms (clauses), Definitions, signature block.", "ifNot": "Reprice before generating so the document shows current prices. Subtotal is before discount, so it can be higher than the grand total."},
  {"where": "Quote, Statement of Work tab (RC-52)", "click": "Open Statement of Work, run AI draft on the Executive Summary, Save, Export PDF.", "capture": "Section count, draft text appears, new PDF in Files.", "ifNot": ""}
 ],
 "ifBreaks": [
  {"see": "The template is not in the Create Proposal list.", "cause": "The template version or its data mappers aren't active.", "fix": "Activate the mappers, then the template version (RC-50 Step 3)."},
  {"see": "Quote Date is blank on the PDF.", "cause": "The Quote Date mapping is switched off in the transform.", "fix": "Use the golden QB transform (RC-50); its Quote Date item is enabled."},
  {"see": "No Partner line on the PDF.", "cause": "The quote has no partner account.", "fix": "Expected; it only shows when the quote has a partner."}
 ]}
```

## Scene: Contract and order (RC-60)
```json
{"key": "contract-order", "title": "Contract and order", "order": 80, "rc": ["RC-60"], "account": "fresh",
 "steps": [
  {"where": "Opportunity, presenter", "click": "Make sure <<quote>> is approved. Open <<opp>> and click Close Won & Create Order, pick the quote (click the option text), Next.", "capture": "The four steps on the confirm screen, including the contract line (term, start date, renewing every 1 year).", "ifNot": "The action doesn't check approval: approve the quote first."},
  {"where": "Confirm screen", "click": "Click Close Won & Continue, then finish the order screens.", "capture": "Contract number, status Activated, start and end date (= quote dates), renewal 1 Annual; opportunity stage; quote status; order number and total; after a reload: order start date (= quote start) and opportunity amount (= quote total).", "ifNot": "The order shows today's date for a few seconds, then the background step moves it to the quote start and syncs the quote. Reload once."},
  {"where": "Order", "click": "Activate the order.", "capture": "Order status and the assets listed on the account afterwards.", "ifNot": "Assets appear a few seconds after activation; reload the account."}
 ],
 "ifBreaks": [
  {"see": "It says the quote isn't ready for ordering.", "cause": "The quote is missing a Bill To contact, lines or an address.", "fix": "Fill in what it lists; nothing was changed. Run it again."},
  {"see": "Order Start Date can't be earlier than the contract's start date.", "cause": "The quote already had an activated contract that starts in the future.", "fix": "Use a contract that starts today or earlier, then create the order from the quote."},
  {"see": "Close Won & Create Order says the quote has no activated contract.", "cause": "The old version of the action is active.", "fix": "Activate the latest version of the action (RC-60 v3)."}
 ]}
```

## Scene: Assets, amend and renew (RC-61, RC-62)
```json
{"key": "lifecycle", "title": "Assets, amend, renew", "order": 90, "rc": ["RC-61", "RC-62"], "account": "established",
 "steps": [
  {"where": "Account, Assets, presenter", "click": "Open <<account>> and its assets.", "capture": "Asset count, products and quantities, end dates.", "ifNot": ""},
  {"where": "Contract or account assets", "click": "Amend: tick a top-level asset, Amend, raise the quantity, save.", "capture": "Amendment quote name, its opportunity ('… - Upsell - …') and end date matching the contract.", "ifNot": "Amend before you renew; an amendment after a renewal order has no price."},
  {"where": "Renewal opportunity", "click": "Open the renewal opportunity and click Renewal Quote, leave all assets ticked, Next, finish.", "capture": "Assets offered, renewal quote lines (Renew), term and grand total.", "ifNot": "An orange warning appears if the opportunity already has quotes."}
 ],
 "ifBreaks": [
  {"see": "Amend fails because the asset is a bundle component.", "cause": "Lines inside a bundle can't be amended on their own.", "fix": "Tick the top-level bundle asset, Amend, then change the line on the amendment quote."}
 ]}
```

## Scene: Approve in Slack (RC-43)
```json
{"key": "slack-approve", "title": "Approve in Slack", "order": 65, "rc": ["RC-43"], "account": "fresh",
 "steps": [
  {"where": "Slack, approver", "click": "Open the approval message for <<quote>> in Slack.", "capture": "Card fields (chain, condition, assigned to, status) and the related quote fields shown.", "ifNot": "If the Slack workspace isn't connected, present this as talk track and show the layouts in Setup instead."},
  {"where": "Slack, approver", "click": "Approve from the card.", "capture": "Status after approving, and the quote's approval status back in Salesforce.", "ifNot": "The approver's Slack account must be linked to their Salesforce user."}
 ],
 "ifBreaks": [
  {"see": "No approval message arrives in Slack.", "cause": "The workspace isn't connected or the approver hasn't linked Slack.", "fix": "Approve in Salesforce and tell the story; connecting Slack is a Slack admin task."}
 ]}
```

## Scene: Amend by asset group (RC-63, RC-64)
```json
{"key": "amend-groups", "title": "Amend by group", "order": 95, "rc": ["RC-64"], "account": "established",
 "steps": [
  {"where": "Contract, presenter", "click": "Open the contract of <<account>> and click Amend Contract.", "capture": "The two scopes offered and the asset groups listed with their asset counts.", "ifNot": ""},
  {"where": "Amend Contract", "click": "Choose Selected asset groups, tick one group, Amend.", "capture": "Amendment quote name, its groups (only the chosen one) and line count.", "ifNot": "Groups appear only for orders activated after Asset Groups was set up, or after the backfill."}
 ],
 "ifBreaks": [
  {"see": "The amendment quote puts every line in one group.", "cause": "The capture didn't run for that order.", "fix": "Run the Asset Groups backfill, then amend again (RC-63)."}
 ]}
```

## Scene: Revenue dashboards (RC-80, RC-81)
```json
{"key": "revenue-dashboards", "title": "Revenue dashboards", "order": 100, "rc": ["RC-80", "RC-81"], "account": "established",
 "steps": [
  {"where": "Revenue Reporting app, presenter", "click": "Open the Revenue Insights tab.", "capture": "Headline ARR movement, the movement by motion, and <<account>> in the deal list. Say that this is ARR movement (sum of changes), not current ARR.", "ifNot": "If the numbers look stale, click Refresh and wait for the recalculation."},
  {"where": "ACV Insights tab", "click": "Open ACV Insights.", "capture": "Total and net new ACV, and the renewal forecast.", "ifNot": ""},
  {"where": "ARR & SKU Insights tab (RC-81)", "click": "Open ARR & SKU Insights and pick a product in Top growth products.", "capture": "ARR, MRR, the bridge totals and how the panels filter.", "ifNot": "Shown only when RC-81 is installed."}
 ],
 "ifBreaks": [
  {"see": "The dashboards are empty or miss the new deal.", "cause": "The recalculation hasn't run since the storyline.", "fix": "Run Recalculate Revenue Insights, wait for the batch, refresh the dashboard."}
 ]}
```

## Scene: Amend contract, all assets (RC-64.1)
```json
{"key": "amend-all", "title": "Amend contract", "order": 94, "rc": ["RC-64.1"], "account": "established",
 "steps": [
  {"where": "Contract, presenter", "click": "Open the contract of <<account>> and click Amend Contract.", "capture": "Asset count, sample products and the date window shown.", "ifNot": ""},
  {"where": "Amend Contract", "click": "Keep the default start date and click Create Amendment.", "capture": "Amendment quote name, line count and start date; the upsell opportunity it belongs to.", "ifNot": "The amendment quote opens by itself; pricing can take a few seconds."}
 ],
 "ifBreaks": [
  {"see": "It says the contract has no active assets to amend.", "cause": "The order was attached to a contract that wasn't created from the quote, so no asset links exist.", "fix": "Create the contract from the quote (Close Won & Create Order), then amend."}
 ]}
```
