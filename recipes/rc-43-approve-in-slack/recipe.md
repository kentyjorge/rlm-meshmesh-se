# RC-43 Deal Desk · Approve in Slack (Slack Record Layouts)

> **#Standard** · Part of the RC-00 Standard set. Owned by **A5**, Wave 2, after the quote approval flow works (RC-K12; RC-41 recommended). Renumbered from "RC-41" so it doesn't clash with RC-41 Quote Approval Tools for AI Agents. The layouts are built in Setup under the **browser lock**; nothing is deployed. Connecting the Slack workspace needs a **Slack workspace admin** (a user task). If it isn't connected before the demo, build the layouts anyway and present the Slack beat as talk track; the click path marks that scene "talk track".

## Overview
Lets approvers act on Revenue Cloud quote approvals from Slack. The recipe creates two **Slack Record Layouts** (Record CRUD):
- **Approval Work Item**: what the approver sees on the approval card (chain, condition, submission, assignee, comments, status, related quote).
- **Quote**: the quote fields shown when the approver opens the related quote in Slack (account, approval level, discount, payment terms, dates, status).

It also covers the Slack connection prerequisites, a live test and a demo beat.

Captured from a customer demo org (Dec 2026). There the layouts `APWISlackOne` and `QuoteSlackOne` were built in Setup and read back field by field (`slack-layouts.example.json`). That org's Slack workspace was **not connected**, so the end-to-end Slack approval is documented but **not yet tested**.

Slack Record Layouts **aren't a Metadata API type**, so this recipe is a Setup (browser) procedure followed by a query check. Nothing is deployed.

## Prerequisites

### Required Connections
- Salesforce org (salesforce-core) with System Administrator access. Pass `{{ORG_ALIAS}}` literally in every command.

### Other Requirements
- **A working quote approval flow** (for example `RLM_Quote_Smart_Approval` with Approval Work Items for each step). Approvals must already route correctly in Salesforce.
- **Slack:**
  - a Slack workspace for the demo;
  - a **Slack workspace admin** to install and connect the Salesforce apps (the user does this; the agent can't);
  - every approver persona must link their Slack account to their Salesforce user.
- Browser access for Setup. Use the salesforce-browser guidance for navigation.
- Field-level security: approvers need read access to every field placed on the layouts.

## Steps

### Step 1: Check what exists and the Slack setup
```bash
sf api request rest "/services/data/v66.0/tooling/query?q=SELECT+Id,DeveloperName,SobjectType,ViewMode+FROM+SlackRecordLayout" --target-org {{ORG_ALIAS}}
```
- If layouts already exist for `ApprovalWorkItem` or `Quote`, stop and ask whether to reuse them or replace them.
- In the browser, open **Setup → Slack Apps Setup** (`/lightning/setup/SlackSetupAssistant/home`) and record each item's state:

| Item | Needed | Source org state |
|---|---|---|
| Agree to Salesforce Slack Integration Service terms | yes | done |
| Sales Cloud for Slack switch | yes | off |
| Slack app and user permissions assigned | yes | not started |
| Link unfurling option | any | Show Buttons Only |
| Salesforce for Slack (and Sales Cloud for Slack) installed in the workspace and connected | yes (Slack admin) | not started |

- Report the gaps to the user. Turning on switches and assigning permissions changes the org, so ask first. The workspace install is a user task. If the workspace can't be connected before the demo, still build the layouts and treat the Slack beat as talk track.

### Step 2: Create the Approval Work Item layout
In the browser, go to **Setup → Object Manager → Approval Work Item → Slack Record Layouts → New** (`/lightning/setup/ObjectManager/ApprovalWorkItem/SlackRecordLayouts/view`). **First screen (new, Dec 2026): Select a layout type.** Keep **Record CRUD Layout** (the default; it gives `ViewMode = recordcrud`, which Verification expects), not URL Unfurling Layout. The wizard is titled *"Edit Record Layout for Salesforce for Slack Integrations"* and then has four stages:

1. **Assign Name and Fields:**
   - Layout Name / API Name: `{{PREFIX}}_ApprovalWorkItem_Slack` (source org: `APWISlackOne`).
   - Move these fields to *Selected*, in this order: Approval Chain Name, Approval Condition Name, Approval Submission, Assigned To, Comments, Parent Work Item, Status, Related Record.
2. **Customize Field Attributes:** Approval Work Item fields are platform-locked to *Edit + View, read-only*, so accept the defaults. The approve and reject decision comes from the approval card, not from editing fields.
3. **Assign Actions:** leave *Selected* empty. The page says this list applies only to legacy Salesforce for Slack apps.
4. **Assign Layouts:** tick the profiles your approvers use (Both source orgs: **System Administrator**, **RLM Sales Operations**). Leave the others unassigned, then save. **In browser automation, click the cell's "Unassigned" label, not the checkbox** (clicking the checkbox didn't register). The cell then shows the layout name. Re-read the grid before clicking Done.

### Step 3: Create the Quote layout
In the browser, go to **Setup → Object Manager → Quote → Slack Record Layouts → New**:

1. Name: `{{PREFIX}}_Quote_Slack` (source org: `QuoteSlackOne`). Fields, in order:

| # | Field | Display modes (stage 2) |
|---|---|---|
| 1 | Quote Name | Create, Edit, View; required (locked) |
| 2 | Quote Currency | Create, Edit, View; required (locked) |
| 3 | Account Name: the **standard Account lookup** (listed first), not the custom formula `RLM_Account_Name__c` | Edit, View; read-only (locked) |
| 4 | Approval Level | Edit, View; read-only (locked) |
| 5 | Discount Percent | Edit, View; read-only (locked) |
| 6 | Payment Terms | Create, Edit, View |
| 7 | Start Date | Create, Edit, View |
| 8 | Status | Create, Edit, View |

2. Stage 2: set the display modes as in the table. Formula and lookup-derived fields are locked read-only.
3. Stage 3: no actions.
4. Stage 4: the same profiles as Step 2. Then save.

**Optional:** if approvals route on custom fields (for example a highest-line-discount roll-up, an approval band or a deal type), add those fields and Grand Total to the Quote layout, so the approver sees *why* the quote needs approval. The source org kept the standard Approval Level and Discount Percent.

### Step 4: Connect Slack (user / Slack admin)
Ask the user to:
1. Turn on **Sales Cloud for Slack** in Slack Apps Setup and assign the Slack permission sets to the approvers.
2. Install the **Salesforce for Slack** app (and Sales Cloud for Slack) in the workspace from the listing buttons on the setup page, and connect it to the org.
3. Have each approver open the app in Slack once and link their Salesforce user.

## Verification
1. Check that both layouts exist:
   ```bash
   sf api request rest "/services/data/v66.0/tooling/query?q=SELECT+DeveloperName,SobjectType,ViewMode+FROM+SlackRecordLayout" --target-org {{ORG_ALIAS}}
   ```
   Expect `ApprovalWorkItem` and `Quote` rows with `ViewMode = recordcrud`. To read one record's details, use XML:
   ```bash
   sf api request rest "/services/data/v66.0/tooling/sobjects/SlackRecordLayout/<Id>" --target-org {{ORG_ALIAS}} --header "Accept: application/xml"
   ```
2. **Live test** (after Step 4):
   1. Submit a test quote whose discount needs only the first approval step.
   2. In Slack, the first approver sees the approval card with the eight work-item fields. Opening the related quote shows the quote fields. Approve.
   3. In Salesforce, check that the step shows Approved in the approval history and the next step (if any) is pending.
3. Leave one quote pending for the live demo.

## Demo beat
Submit a quote, then switch to Slack as the Deal Desk approver. Show the approval card and the quote details, approve, then back in Salesforce show the history.

> "Deal Desk doesn't need to log in. The approval lands in Slack with the numbers that matter, and the decision is recorded in Salesforce."

If Slack isn't connected, show the two layouts in Setup and tell it as talk track.

## Troubleshooting

### Issue: Retrieve fails: "did you mean ChannelLayout"
**Cause:** `SlackRecordLayout` isn't in the Metadata API, so the layouts can't be retrieved or deployed.
**Fix:** Build them in Setup (Steps 2–3). Keep the field lists in `slack-layouts.example.json`.

### Issue: Tooling read returns `JSON_PARSER_ERROR` ("Cannot invoke java.lang.Boolean.booleanValue() because value is null")
**Cause:** A platform serialization bug on the `Metadata` field in JSON. The CLI query also crashes with "Cannot read properties of undefined".
**Fix:** Query without `Metadata`, or read the record as XML (`--header "Accept: application/xml"`). The field list isn't exposed by the API at all, so read it in Setup.

### Issue: The approver gets no card or no buttons in Slack
**Cause:** Sales Cloud for Slack is off, the Salesforce for Slack app isn't installed and connected, or the approver hasn't linked their Slack account.
**Fix:** Complete Step 4.

### Issue: Fields are missing on the card
**Cause:** The approver's profile isn't assigned the layout (stage 4), or the approver lacks field-level security.
**Fix:** Assign the profile, and grant read access to the fields.

## Notes
- **Rollback:** Setup → Object Manager → *Object* → Slack Record Layouts → row menu → **Delete**. Nothing else depends on the layouts.
- The layout list's row menu also has **Update Assignments**, for changing profiles later.
- Related recipes:
  - RC-40 Deal Desk · Quote Clauses (quote terms)
  - the quote approval build (discount bands and approver steps) that produces the Approval Work Items shown here

## Field notes (the source demo org, Dec 15, 2026)
- Built `QB_ApprovalWorkItem_Slack` (fields as in Step 2) and `QB_Quote_Slack` (Quote Name, Quote Currency, Account Name, Approval Level, Discount Percent, Payment Terms, Start Date, Status), both recordcrud, no actions, and both assigned to System Administrator + RLM Sales Operations.
- The display-mode defaults on stage 2 already matched the Quote table; no edits were needed.
- Slack Apps Setup state: Terms agreed. Still to do: Slack app and user permissions, apps installed and connected, Sales Cloud for Slack setup. These are user / Slack admin tasks, so the live approval is talk track until they're done.

