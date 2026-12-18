# RLM "Close Won & Create Order" Opportunity Action (contract + order dated to the quote) · RC-60 v5

## Overview
Adds a **Close Won & Create Order** button to the Opportunity record page in a Revenue Cloud (RLM) org, plus a small background flow that lines the order up with the quote and contract. One click does the whole "won the deal → contract → order" step.

**Invariant (new business and renewals): Order start = Contract start = Quote start, and the contract renews every 1 year.** The contract is always activated before the order exists.

1. **Pick the quote:** the opportunity's synced quote, or one chosen from a list. Rejected and Denied quotes are hidden.
2. **Readiness check before any change:** Bill To contact, quote lines, Bill To and Ship To street, city and country (the same rules as `RLM_CreateOrdersFromQuote`). If any fails, the flow stops and nothing changes.
3. **Confirm screen with the real dates**, e.g. "Create and activate a new 36-month contract from the quote, 2027-01-01 to 2029-12-31, renewing every 1 year, with no contracted prices. 4. Create the order from the quote, starting January 1, 2027."
4. **Contract for this quote:**
   - **use** an already-activated one, **reuse** an open one linked to the quote, or **create** one with the standard `createContract` action (`CONTRACT_HEADER_ONLY`);
   - **renewal quotes always get a new contract** (the old contract on `Quote.ContractId` is ignored);
   - then set **StartDate = quote start**, **ContractTerm = quote term** (fallback: latest term-defined line end, then 12), **RenewalTerm2 = 1**, **RenewalTermUnit = Annual**, **SourceQuoteId = quote**, and **activate** it.
5. Set the opportunity to **Closed Won**, the quote to **Accepted**, and **clear `Quote.ContractId`** (ordering fails if the quote is linked to a future-start contract).
6. Run the standard screen flow `RLM_CreateOrdersFromQuote`. The order is created **dated today** (the platform action has no date input).
7. **Seconds later, in the background,** `{{PREFIX}}_Order_Align_To_Quote_Contract`:
   - sets Order EffectiveDate = quote start and Order.ContractId = the contract;
   - sets Quote.ContractId = the contract;
   - syncs the quote to the opportunity (`syncQuoteOpportunity`).

In the RC-00 storyline, scenes S5 (contract) and S6 (close won + order) are **one click**.

**Source of truth:** `QB_Close_Won_Create_Order` **v4** and `QB_Order_Align_To_Quote_Contract` **v2**, active in the source demo org (Dec 15, 2026). The generator's default output is byte-identical to both. They're based on the reference org's `RLM_Close_Won_Create_Order` v2 (`<test-org-alias>`). **v5** adds one step to the template: the re-sync before the order (Dec 18, 2026).

## Prerequisites

### Required connections
- A Salesforce org connection with System Administrator access. Alias below: `{{ORG_ALIAS}}`.

### Other requirements
- Revenue Cloud / RLM with the screen flow **`RLM_CreateOrdersFromQuote`** active (input `quoteId`, String).
- Standard invocable actions **`createContract`** and **`createOrdersFromQuote`** (listed by the REST standard-actions endpoint), and the flow action type **`syncQuoteOpportunity`**. The sync action is **not** listed by that endpoint (it returns "Invalid Action Type"); it exists only for flows, so the validate-only deploy of the align flow in Step 3 is its check. The RC-00 org check records `createContractActionAvailable` and `createOrdersActionAvailable`.
- `Contract.RenewalTermUnit` has an **`Annual`** value. There is no "Years" value; Annual is the year option.
- `Quote.RLM_TermMonths__c` / `RLM_EndDate__c` are used if present (QuantumBit). Renewal quotes leave them blank, so the term comes from the latest term-defined line end.
- An Opportunity Lightning record page with **Dynamic Actions**, and the app it's assigned to.

### Placeholders
| Placeholder | Meaning | QuantumBit value |
|---|---|---|
| `{{ORG_ALIAS}}` | Target org alias | `<source-org-alias>` |
| `{{PREFIX}}` | Name prefix for both flows and the action | `QB` |
| `{{CLOSED_WON_STAGE}}` | Won StageName value | `Closed Won` |
| `{{QUOTE_ACCEPTED_STATUS}}` | Quote Status value for accepted | `Accepted` |
| `{{OPP_FLEXIPAGE}}` | Opportunity record page for the button | `RLM_Opportunity_Record_Page` |
| `{{ANCHOR_ACTION}}` | Existing action to place the button after | `Opportunity.QB_Guided_Quote` |

## Files in this recipe
| File | Use |
|---|---|
| `Close_Won_Create_Order.flow-meta.xml` | **v4 template**: the screen flow, prefix-free (the align-flow name is a `__PREFIX__` token in its description) |
| `Order_Align_To_Quote_Contract.flow-meta.xml` | **v2 template**: record-triggered flow on Order (after insert, `QuoteId` set, Status Draft, async after commit). **Required** |
| `gen_close_won_create_order.py.txt` | **Preferred.** Writes both flows. Config: `PREFIX`, `CLOSED_WON`, `ACCEPTED`, `APPROVAL_FIELD` (**None = no approval gate, the default**), `API_VERSION` |
| `Opportunity.Close_Won_Create_Order.quickAction-meta.xml` | Flow quick action template |
| `flexipage-action-snippet.xml` | `valueListItems` entry for the highlights panel |
| `legacy-v3-*`, `legacy-v1-*` | Earlier versions, for reference only |

## Steps

### Step 1: Pre-flight checks
Stop and ask the user if anything conflicts.
```bash
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT DeveloperName, ActiveVersionId FROM FlowDefinition WHERE DeveloperName IN ('RLM_CreateOrdersFromQuote','{{PREFIX}}_Close_Won_Create_Order','{{PREFIX}}_Order_Align_To_Quote_Contract')"
for a in createContract createOrdersFromQuote; do sf api request rest "/services/data/v66.0/actions/standard/$a" --target-org {{ORG_ALIAS}} | head -c 120; echo; done
sf sobject describe --sobject Contract --target-org {{ORG_ALIAS}} --json | jq -r '.result.fields[]|select(.name=="RenewalTermUnit")|[.picklistValues[].value]|join(", ")'   # needs Annual
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT EntityDefinition.QualifiedApiName, ValidationName FROM ValidationRule WHERE Active = true AND EntityDefinition.QualifiedApiName IN ('Opportunity','Quote','Order','Contract')"
sf data query --target-org {{ORG_ALIAS}} -q "SELECT ApiName, TriggerType FROM FlowDefinitionView WHERE IsActive = true AND TriggerObjectOrEventLabel IN ('Opportunity','Quote','Order','Contract')"
```
- If either action is missing, stop: Contracts for Revenue Cloud must be enabled. If the Step 3 validate-only deploy rejects `syncQuoteOpportunity`, remove the `Sync_Quote` step from the align flow and sync the quote in the UI instead.
- If a `{{PREFIX}}_Close_Won_Create_Order` flow already exists, back it up first: `sf project retrieve start -m Flow:{{PREFIX}}_Close_Won_Create_Order --target-org {{ORG_ALIAS}} --output-dir bak`.
- Other Order after-insert automation should not set `EffectiveDate` or `ContractId`.

### Step 2: Generate both flows and the action
```bash
P=~/close-won-order; R=<folder holding this recipe>
mkdir -p $P/force-app/main/default/quickActions && cd $P
echo '{"packageDirectories":[{"path":"force-app","default":true}],"sourceApiVersion":"66.0"}' > sfdx-project.json
cp $R/gen_close_won_create_order.py.txt gen.py
# edit the config block: PREFIX, CLOSED_WON, ACCEPTED; leave APPROVAL_FIELD = None unless the user asks for the gate
python3 gen.py $R
python3 - "$R" QB <<'PY'     # quick action; the placeholder is built in code, never typed in the shell
import sys; R, PFX = sys.argv[1], sys.argv[2]; tok = '{' * 2 + 'PREFIX' + '}' * 2
src = open(R + '/Opportunity.Close_Won_Create_Order.quickAction-meta.xml').read().replace(tok, PFX)
open(f'force-app/main/default/quickActions/Opportunity.{PFX}_Close_Won_Create_Order.quickAction-meta.xml', 'w').write(src)
PY
python3 -c "import xml.dom.minidom,glob;[xml.dom.minidom.parse(f) for f in glob.glob('force-app/**/*.xml',recursive=True)];print('xml ok')"
```
**Optional approval gate.** Set `APPROVAL_FIELD = 'RLM_Approval_Status__c'` only if the user wants it. The flow then stops quotes whose approval is Pending or Rejected (or whose status is Rejected, Denied, Needs Review or In Review) before anything changes. The gate is inserted after `Get_Quote`, wherever it points (v4: `Get_Latest_Ending_Line`).

### Flow logic (screen flow `{{PREFIX}}_Close_Won_Create_Order`)
| # | Element | Behaviour |
|---|---|---|
| 1 | Get_Opportunity | Already closed → message, end |
| 2 | Quote selection | SyncedQuoteId, or the radio picker (newest first; Rejected and Denied hidden) |
| 3 | Get_Quote | + `OriginalActionType`, StartDate, EndDate, RLM_EndDate__c, RLM_TermMonths__c |
| 4 | Get_Latest_Ending_Line | QuoteLineItem with SellingModelType = TermDefined and EndDate set, newest EndDate first (renewal term fallback) |
| 5 | Get_Activated_Contract / Get_Any_Contract | Linked by `fx_Quote_Contract_To_Match` (blank for renewals) or SourceQuoteId. "Any" excludes Canceled, Contract Expired, Rejected and Signature Declined |
| 6 | Dec_Order_Readiness | The 4 order rules; lists what's missing; end, nothing changed |
| 7 | Scr_Confirm | 1 Closed Won · 2 Accepted · 3 `fx_Contract_Step` (start → end, renewing every 1 year) · 4 "Create the order from the quote, starting `fx_Contract_Start`" |
| 8 | Dec_Contract_Mode | **None** (activated exists → `Stamp_Source_Quote`) · **Create** (`createContract`) · **Reuse** (`Asg_Reuse_Contract`) |
| 9 | Update_Contract_Terms → Activate_Contract | StartDate = `fx_Contract_Start`; ContractTerm = `fx_Term_Months`; RenewalTerm2 = 1; RenewalTermUnit = Annual; SourceQuoteId; Status = Activated |
| 10 | Update_Opportunity / Update_Quote | StageName = `{{CLOSED_WON_STAGE}}`; Status = `{{QUOTE_ACCEPTED_STATUS}}` **and ContractId cleared** |
| 11 | Sync_Quote_Before_Order (v5) | `syncQuoteOpportunity` (`quoteId`). Re-syncs the quote, because `createContract` leaves a synced quote with uncommitted changes. On a fault it still goes to the order step, which reports its own error |
| 12 | Create_Order subflow | `RLM_CreateOrdersFromQuote` (`quoteId`) |

Every DML and action step has a fault connector to `Scr_Error`, except the v5 re-sync step, which falls through to the order step.

**Formulas:**
- `fx_Quote_Contract_To_Match` = `IF(TEXT(Get_Quote.OriginalActionType) = "Renew", "", Get_Quote.ContractId)`
- `fx_Contract_Start` = `BLANKVALUE(Get_Quote.StartDate, $Flow.CurrentDate)`
- `fx_Term_Months`: `RLM_TermMonths__c`, else months(quote start … `BLANKVALUE(RLM_EndDate__c, EndDate)`), else months(quote start … latest line EndDate), else 12. Here months(s, e) = `MAX(1, (YEAR(e+1) − YEAR(s)) * 12 + MONTH(e+1) − MONTH(s))`.
- `fx_Contract_End` = `ADDMONTHS(fx_Contract_Start, fx_Term_Months) − 1`
- Clearing the lookup uses an `inputAssignment` with **no value**; `$GlobalConstant.EmptyString` is rejected on a lookup field.

### Background flow `{{PREFIX}}_Order_Align_To_Quote_Contract`
Record-triggered on **Order, after insert**, entry `QuoteId != null` and `Status = Draft`, on the **async after-commit** path:
1. `Get_Quote` (StartDate) → `Get_Contract` (SourceQuoteId = Order.QuoteId, Status = Activated, newest ActivatedDate) → `Dec_Has_Contract`.
2. `Align_Order`: EffectiveDate = quote start and ContractId = the contract, in one update.
3. `Link_Quote`: Quote.ContractId = the contract.
4. `Sync_Quote`: flow action `syncQuoteOpportunity` with `quoteId`. This is the same platform sync as the **Initiate Sync** on the quote (standard Quote action `QuoteToOpportunitySync`, already on `RLM_Quote_Record_Page`) button, run automatically. If `isSuccess` is false, `Note_Sync_Error` writes Order.Description.

The **Initiate Sync** button does **not** trigger this flow; the flow fires only when an order is created. Clicking it is the manual way to do step 4.

If the quote has no contract of its own (for example an amendment), nothing happens. Faults write a short note to Order.Description.

### Step 3: Validate, then deploy
```bash
sf project deploy start --source-dir force-app --target-org {{ORG_ALIAS}} --dry-run --wait 20
sf project deploy start --source-dir force-app --target-org {{ORG_ALIAS}} --wait 20
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT Definition.DeveloperName, VersionNumber, Status FROM Flow WHERE Definition.DeveloperName IN ('{{PREFIX}}_Close_Won_Create_Order','{{PREFIX}}_Order_Align_To_Quote_Contract') AND Status = 'Active'"
```
Both must be Active, and the align flow must deploy **with** the Close Won flow.

### Step 4: Add the button to the Opportunity record page
Retrieve the page fresh, right before editing; skip this step if the button is already there.
```bash
rm -rf opppage && sf project retrieve start -m "FlexiPage:{{OPP_FLEXIPAGE}}" --target-org {{ORG_ALIAS}} --target-metadata-dir opppage --unzip
grep -n "<value>Opportunity\." opppage/unpackaged/flexipages/{{OPP_FLEXIPAGE}}.flexipage
```
Insert `flexipage-action-snippet.xml` (prefix replaced by a script) after the `</valueListItems>` that closes `{{ANCHOR_ACTION}}`, then deploy at **API 68.0**.

## Verification
Use **one ZZ-TEST account per test run** (USD, QB-API × 1, Term Annual), and list it in cleanup. Get the user's OK first: activated contracts and orders **can't be deleted**.

| Case | Setup | Expected |
|---|---|---|
| **N1: future start** | Quote 2027-01-01, 36 months | Contract **2027-01-01 → 2029-12-31**, 1 / Annual, Activated; order EffectiveDate **2027-01-01** (after a few seconds); quote Accepted + linked; opp Closed Won |
| **N2: starts today** | Quote start = today (org time zone), 12 months | Contract and order start today; on activation the asset lifecycle = contract dates; a renewal opportunity is created |
| **N3: reuse** | Draft contract linked by SourceQuoteId | Same contract re-dated to the quote (e.g. 2027-02-01 → 2029-01-31, 24 months) and activated; order dated 2027-02-01 |
| **N4: not ready** | No Bill To contact | "isn't ready for ordering … Nothing was changed" |
| **Renewal** | Renewal quote (starts the day after the old contract end; term fields blank) | **New** contract from the renewal start, term from the latest line end, 1 / Annual; old contract untouched; order dated to the renewal start; on activation the asset is extended |
| **Sync** | Any case above | `Opportunity.SyncedQuoteId` = quote, opportunity products = quote lines, Amount = quote total; Order.Description empty |

```bash
sf data query --target-org {{ORG_ALIAS}} -q "SELECT ContractNumber, Status, StartDate, EndDate, ContractTerm, RenewalTerm2, RenewalTermUnit FROM Contract WHERE SourceQuoteId = '<quoteId>'"
sf data query --target-org {{ORG_ALIAS}} -q "SELECT OrderNumber, Status, EffectiveDate, ContractId, Description FROM Order WHERE QuoteId = '<quoteId>'"
sf data query --target-org {{ORG_ALIAS}} -q "SELECT StartDate, ContractId, Status, Opportunity.SyncedQuoteId, Opportunity.Amount, GrandTotal FROM Quote WHERE Id = '<quoteId>'"
```
The source demo org evidence (Dec 15, 2026): N1 contract 00000111 / order 00000112; N2 00000112 / 00000113; N3 00000110 / 00000114; renewal 00000113 / 00000115. The sync step is deployed but **not yet verified**.

## Troubleshooting

### "Order Start Date can't be earlier than the contract's start date"
**Cause:** the quote was linked to a future-start contract before ordering. v4 clears `Quote.ContractId` first and links it afterwards.
**Fix:** use v4 + the align flow. Never link the quote before the order exists.

### The order shows today's date
**Cause:** expected for a few seconds. `createOrdersFromQuote` always dates the order today; the align flow re-dates it after commit.
**Fix:** reload. If it stays on today, read Order.Description (fault note) and check the align flow is Active and that the contract has `SourceQuoteId` = the quote.

### A renewal reused the old contract
**Cause:** v3 matched `Quote.ContractId`, which renewal quotes inherit from the old contract.
**Fix:** v4 (`fx_Quote_Contract_To_Match` ignores it for `OriginalActionType = Renew`).

### Renewal contract term is wrong
**Cause:** renewal quotes leave `RLM_TermMonths__c` / `RLM_EndDate__c` blank.
**Fix:** v4 derives the term from the latest term-defined line end.

### Opportunity amount or products didn't update
**Cause:** the background sync failed. See Order.Description: "Quote sync to opportunity failed: …".
**Fix:** click **Initiate Sync** on the quote (standard Quote action `QuoteToOpportunitySync`, already on `RLM_Quote_Record_Page`). Never set `Opportunity.SyncedQuoteId` by DML. After a sync, Opportunity-update flows run (e.g. `RRV_Opp_Synced_Quote_ARR` when RC-80 is installed).

### Picker shows several "Renewal Quote" entries
**Fix:** RC-62 v2.1 names renewal quotes "<Opportunity> - Renewal <start date>".

### Dates are a day off
**Cause:** the org's "today" uses the org time zone (Dec 16 while UTC was Dec 15).
**Fix:** take dates from the quote, never from the system clock, in scripts.

### Order step refused: "…currently syncing with its opportunity and has uncommitted changes"
**Cause:** `createContract` (with `CONTRACT_HEADER_ONLY`) touches the synced quote. `createOrdersFromQuote` then refuses, and waiting about 60 seconds doesn't help. Reproduced on a Release 264 org on Dec 18, 2026 with the same two calls the flow makes.
**Fix:** v5 re-syncs the quote (`syncQuoteOpportunity`) before the order subflow. On an older v4 flow, regenerate from this template. A Force reprice isn't needed with header-only contract pricing: `Quote.ValidationResult` stayed null.

### Deploy fails: "Sync Quote Opportunity invocable action is unsupported in API version 66"
**Fix:** Both flows need API 68.0 or later. Leave `API_VERSION = None` in the generator, which keeps the template's 68.0.

### Button missing, picker clicks ignored, or FlexiPage deploy errors
- Switch to the app that uses `{{OPP_FLEXIPAGE}}`.
- In automated tests, click the radio **label** text.
- Deploy pages at API 68.0.

## Verified upstream (Release 264)
- **Read quote values before the order is activated.** After activation, a full reprice (Force) of a **renewal** or **cancellation** quote set its line and quote totals to 0 in upstream tests. Amend-add and Evergreen reductions were unchanged; ramped quotes and other amendment shapes are untested, so treat them the same way. Close Won & Create Order never reprices after activation; keep it that way.
- **Read-back:** before activating, record the values: `sf data query -o {{ORG_ALIAS}} -q "SELECT Id, GrandTotal, TotalAmount FROM Quote WHERE Id = '<QUOTE_ID>'"`. After activation, the order total must equal the quote total you recorded.
- Source: Revenue Cloud Base Foundations (Apache 2.0), asset lifecycle changes, reviewed 05fd64ac.

## Notes and caveats
- **No approval gate by default.** Approve the quote first. Turn the gate on with `APPROVAL_FIELD`.
- **1-year renewal everywhere:** RenewalTerm2 = 1 + Annual = one pricing term of the line's selling model (1 year for Term Annual).
- `CONTRACT_HEADER_ONLY`: no contracted prices. **PricingSource** isn't set (the org's own contract flow uses `LastTransaction`).
- The reuse path overwrites StartDate, ContractTerm and the renewal fields on the open contract.
- Contracts created from the quote give the asset ↔ contract links (`AssetContractRelationship`) that **RC-64.1** Amend All Assets needs (proven in the source demo org).
- Amendments are out of scope: the align flow skips orders whose quote has no contract of its own.

## Version history
- **v5 (Dec 18, 2026):** re-sync the quote to its opportunity between the contract and the order (`Sync_Quote_Before_Order`). Without it, a Release 264 org refused the order after `createContract`. The generated flows deployed cleanly in a validate-only deploy on a QuantumBit admin demo org. The full button run is still to be checked on a validation org.
- **v4 (Dec 15, 2026):** contract starts on the quote start (the v3 "start today" rule is removed); term from the latest line end for renewals; renewals always get a new contract; the quote isn't linked before ordering; the confirm screen shows dates; new align flow (re-date + link + sync).
- v3 (Dec 14): contract create/reuse/activate inside the action; 1 / Annual; approval gate optional.
- v1: approval gate; stopped without an activated contract.
