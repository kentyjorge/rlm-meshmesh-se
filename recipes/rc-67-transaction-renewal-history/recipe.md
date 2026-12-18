# RC-67 Data · Transaction & Renewal History (quotes → orders → activated assets)

> **Status: validated** on a QuantumBit admin demo org (Release 264, Dec 18 2026). The run produced 10 orders and 11 activated assets across 7 accounts, with 2 assets in each renewal window. It adds **no configuration**: it only drives what the QuantumBit build already ships (catalog, price book, selling models, billing treatments).
> Source: the approach is adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0): its quote-to-asset and renewal-bucket scripts, reviewed 05fd64ac. The script is rewritten for this recipe.

## Overview
Most lifecycle and analytics demos need **sold, activated assets with history**. That includes renewals (RC-61/62), amendments (RC-63/64/64.1), revenue dashboards (RC-80/81), the account portfolio timeline (RC-83) and billing (RC-84). A fresh QuantumBit org has the configuration but almost no transactions. This recipe creates that history through the same path a seller uses, so every derived record (asset, state period, action, MRR) is produced by the platform and never inserted directly:

1. Opportunity, resolving the price book entry by selling model and the billing treatment by name.
2. **Place Sales Transaction** (`/connect/rev/sales-transaction/actions/place`): quote plus lines, priced.
3. Wait for `Quote.CalculationStatus` to settle.
4. **`createOrdersFromQuote`**, the same action as the Create Order button. Wait for the order to price.
5. **Activate** (Order `Status` Draft → Activated), the same as the Activate button. Wait for the assets.

Assets are **back-dated** so their end dates land in the four renewal windows used by renewal views: ≤30, 31–60, 61–90 and 91+ days from today. "New business" assets that started recently can be added too.

## Prerequisites
- A QuantumBit org (Release 264) with the standard price book, selling models (e.g. **Term Annual**) and active billing treatments for the account currency (e.g. "Billing Treatment – USA – Advance").
- **Accounts must have a shipping address and at least one contact.** Order activation fails with `FAILED_ACTIVATION … Enter the shipping address and bill to contact` otherwise. In the QuantumBit org, the reseller accounts (e.g. Robot Resellers, Cloud Distributors) have neither, so leave them out. The script checks this before creating anything.
- Use one currency per plan item that has an active billing treatment. The QB build ships USD treatments.
- Python 3 and the Salesforce CLI, authenticated to the org.

## Files
- `build_history.py.txt`: the driver (rename to `.py`). It takes a dry-run flag and writes a JSON manifest of every id it creates.
- `plan.example.json`: the validated plan (9 items + 1 pilot). Edit the accounts, SKUs and windows to suit the demo.

## Steps

### Step 1: Pre-check (read-only)
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Name, CurrencyIsoCode, ShippingCity, (SELECT Id FROM Contacts LIMIT 1) FROM Account WHERE ShippingCity != null"
sf data query -o {{ORG_ALIAS}} -q "SELECT Name FROM BillingTreatment WHERE Status = 'Active' AND CurrencyIsoCode = 'USD'"
sf data query -o {{ORG_ALIAS}} -q "SELECT Product2.StockKeepingUnit, Product2.Name, UnitPrice FROM PricebookEntry WHERE IsActive = true AND CurrencyIsoCode = 'USD' AND ProductSellingModel.Name = 'Term Annual' AND Product2.Type = null AND Product2.StockKeepingUnit LIKE 'QB-%'"
```
Pick simple (non-bundle), non-usage products for history. The validated plan uses QB-API, QB-API-PROD, QB-API-PREP, QB-API-GOVT, QB-FLO-STRT, QB-MSG-STRT and QB-DAT-GRPH.

### Step 2: Write the plan
Each item has:
- `label`
- `account` (exact name)
- `skus` (a list; more than one SKU means one multi-line quote)
- `selling_model` (a selling model **name**, e.g. `Term Annual`)
- `billing_frequency` (default `Annual`, matching the pricing term, so no treatment change is needed)
- `treatment` (name fragment, default `Advance`)
- `quantity`
- either `window` (`<=30`, `31-60`, `61-90`, `91+`) or `started_days_ago` (new business).

### Step 3: Dry run, then a pilot, then the full plan
```bash
python3 build_history.py --org {{ORG_ALIAS}} --plan plan.json --dry-run
python3 build_history.py --org {{ORG_ALIAS}} --plan plan-pilot.json --manifest pilot.json   # one item
python3 build_history.py --org {{ORG_ALIAS}} --plan plan.json --manifest rc67-manifest.json
```
The script keeps going past a failed item and records the error in the manifest. Fix the cause (usually an account without an address or contact), delete that item's draft order, quote and opportunity, then rerun only that item.

## Verification (org read-back)
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Account.Name, Name, LifecycleStartDate, LifecycleEndDate FROM Asset WHERE CreatedDate = TODAY ORDER BY LifecycleEndDate"
sf data query -o {{ORG_ALIAS}} -q "SELECT Asset.Name, Quantity, StartDate, EndDate, Mrr FROM AssetStatePeriod WHERE Asset.CreatedDate = TODAY ORDER BY EndDate"
sf data query -o {{ORG_ALIAS}} -q "SELECT Status, COUNT(Id) n FROM Order WHERE CreatedDate = TODAY GROUP BY Status"
```
Expect:
- one asset per SKU per item;
- `LifecycleEndDate` inside each item's window;
- every order `Activated`;
- a state period per asset with the expected quantity and MRR.

**Quantity and MRR live on `AssetStatePeriod`, not `Asset`.** `Asset.Quantity` reads blank on these assets.

Validated run (admin demo org, Dec 18 2026):

| Window | Assets | End date | Example |
|---|---|---|---|
| ≤30 days | 2 | 2027-01-02 | Acme · Additional Flows (MRR 2,000) |
| 31–60 days | 2 | 2027-02-01 | Apex Dynamics · Additional Messages (MRR 2,500) |
| 61–90 days | 2 | 2027-03-03 | Infinitech · QB DataGraph (MRR 2,083) |
| 91+ days | 2 | 2027-05-17 | Global Media · Additional Flows (MRR 2,000) |
| New business | 3 | 2027-10/11 | Infinitech multi-line (qty 2), Apex Dynamics · API Gov (qty 3) |

## Rules (Release 264)
- **Never insert `Asset` rows directly.** Use the quote → order → activation path, so lifecycle dates, state periods and actions are platform-derived. Direct quote-line DML also skips pricing.
- **Line fields depend on the selling model:**
  - One-Time lines take no billing frequency and no end date.
  - Evergreen lines take no end date.
  - Term Defined lines need a billing frequency and an end date.
- **Billing frequency must equal the pricing term** unless the billing treatment allows changing it (`CanChangeBillingFrequency`). This recipe matches them (Term Annual → Annual), so no configuration changes.
- **Place Sales Transaction can return HTTP 200 with per-record errors and still create the quote.** The script checks `errorResponse`/`isSuccess` and confirms that the quote has lines.
- **Wait for pricing to settle** before ordering ("calculation status of the quote is invalid") and before activating.
- **Activation fails without a shipping address and a contact** on the account.
- Don't reprice these orders after activation (see the RC-60/61 Tier 1 rule).

## Cleanup
Activated orders and their assets **can't be deleted** through normal means. Treat them as permanent demo history. Before activation, a failed item's draft order, quote and opportunity can be deleted; their ids are in the manifest. All records carry "RC-67" in the opportunity and quote names, so you can find them with:
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Id, Name, StageName FROM Opportunity WHERE Name LIKE 'RC-67%'"
```

## Notes
- **Renewal opportunities appear automatically.** After activation, the QuantumBit renewal flow (`RLM_CreateUpdateRenewalOpportunities`, triggered after assets are created) created one "‹Account› – Renewal – ‹end date›" opportunity (Type *Existing Business*) per account and end date in the validated run. RC-62's Renewal Quote action runs straight from these. Upstream measured that two orders with the **same** account and end date can each create their own renewal opportunity, so spread a plan's items across different end dates per account (as the example plan does) or check for duplicates afterwards.
- Feeds: RC-61/62 (renewal quotes against the ≤30 and 31–60 assets), RC-63/64/64.1 (amendments), RC-80/81/83 (dashboards and timeline), RC-84 (billing from the activated orders).
- Asset lifecycle rules (where prices land, credits and top-level assets) are in RC-K21.
