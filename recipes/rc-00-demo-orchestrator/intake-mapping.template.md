# Intake mapping (RC-00 A0): customer source → Revenue Cloud

Fill this in at intake, before any build wave. Adapted from the implementation-planning approach in Salesforce Revenue Cloud Base Foundations (Apache 2.0), reviewed 05fd64ac.

## 1. Source inventory
| # | Source (spreadsheet, price list, web store, policy, PRD) | Owner | Date / version | Trusted for |
|---|---|---|---|---|

## 2. Concept map
| Customer concept | Revenue Cloud construct (product / attribute / component / selling model / price adjustment / decision table / approval / clause) | Recipe | Notes |
|---|---|---|---|

## 3. Rules → golden tests
One golden test per pricing, configuration or approval rule. Write the expected result **before** building.

| Rule | Input (products, qty, attributes, terms) | Expected result (price, lines, approval route) | Recipe | Status |
|---|---|---|---|---|

## 4. Acceptance chain
The order in which the golden tests must pass, for example: catalog → pricing → quote → approval → order → asset → renewal.

## 5. Prediction ledger
Before each test, record what you **expect** the org to do, then what it **did**. Every miss becomes a gap-backlog item or a recipe fix.

| Date | Test | Predicted | Observed | Match? | Follow-up |
|---|---|---|---|---|---|

## 6. Out of scope / deferred
