# S1 · `rc-place-sales-transaction`

**Tier 1** · score 12/12 (recurrence 3, variability 3, risk 3, tooling ready 3) · size L · status: proposed

## Description (front matter)

> Use when creating, changing or deleting Revenue Cloud quote or order lines (including bundles, groups and ramp segments) through the Place Sales Transaction API, in-org (RevSalesTrxn) or by callout, instead of direct QuoteLineItem/OrderItem DML.

## Use when

- Write, update or delete quote/order lines, bundle relationships or groups
- Create a priced test quote to verify catalog or pricing work
- Reprice a header after field-only DML (revalidate)
- Delete a line subtree or clean up orphan headers

## Do not use for

- Amend, renew or cancel (use S6: asset APIs, never place)
- Write custom non-pricing fields (DML, then revalidate)

## Inputs

- header: quote or order Id, or opportunity Id for a new quote
- lines: product / PBE (or PSM name + price book) / quantity / start date / term / billing frequency
- bundle: parent + components (copied from ProductRelatedComponent)
- pricingPref (System | Force | Skip), configurationPref (Skip for already-expanded trees)
- mode: in-org (default) or callout (needs S14)

## Operations

1. **Look up PBEs by selling-model name**
   - Resolve PSM by name, then PBE by product + price book + PSM (+ CurrencyIsoCode in multi-currency orgs)
   - Never hardcode PSM / PBE Ids from another org
2. **Build the graph**
   - Always include the header record (a PATCH when it exists)
   - Lines reference the header by referenceId; bundle children get QuoteLineRelationship rows
   - Copy QuantityScaleMethod from the component (omit when blank); AssociatedQuoteLinePricing from DoesBundlePriceIncludeChild; never set MinQuantity
   - Dates as ISO strings
3. **Run it**
   - In-org: RevSalesTrxn.PlaceSalesTransactionExecutor (no callout may follow in the same transaction)
   - Callout: POST to the place endpoint through SelfOrgNC
   - Parse errors per record; verify by query
4. **Delete a line subtree**
   - Header PATCH + relationship DELETEs + line DELETEs deepest first, in one graph
5. **Revalidate / clean up**
   - RLM_PlaceSalesTransaction.revalidate(headerId) after DML
   - Prefix test quotes ZZ-TEST; delete orphan headers with Database.delete(ids,false)

## Existing scripts and files to lift

| Repo path | What to take / change |
|---|---|
| `recipes/rc-11-pst-commit-layer/RLM_PlaceSalesTransaction.cls` | commit helpers (expansion, configured, ramp add, revalidate, post/patch/del) |
| `recipes/rc-11-pst-commit-layer/RLM_SalesTransactionGraphBuilder.cls` | add / configured / reconfigured graph diffs |
| `recipes/rc-11-pst-commit-layer/RLM_SalesTransactionHeader.cls` | Quote vs Order field map |
| `recipes/rc-30-guided-selling-quote/QB_SalesTransactionService.cls` | in-org vs callout switch (label QB_Pricing_Use_Callout) |
| `recipes/rc-30-guided-selling-quote/QB_GuidedQuoteBuilder.cls` | bundle relationship builder; lift into a CLI-callable anonymous-Apex template |
| `recipes/rc-34-line-editor-row-actions/recipe.md` | delete-subtree graph (snippets) |

## Guardrails (known errors and fixes)

- "TransactionIncomplete" / bundle not expanded: lines were written by DML. Use place or revalidate
- Duplicate components: configuration Force on an expanded tree. Use Skip
- "No quote found in the record list.": add the header PATCH
- "Cannot deserialize instance of date from VALUE_STRING": pass ISO date strings in-org
- "You have uncommitted work pending": a callout followed an in-org place in the same transaction
- "The price book entry currency code is different than the one assigned to the Quote": set CurrencyIsoCode on account, opportunity and quote; filter PBEs by it
- END_DATE_MISSING / "BillingFrequency can't be null" under Skip: set dates, term and billing frequency explicitly
- A PATCH silently drops custom fields; posted attributes do not persist
- Ramp actions (`groupRampAction`, REST place, API 66, Dec 18, 2026; RC-K10 §6d):
-   - `DeleteProducts` must include the line's copies in every later segment in one call ("You can't delete ramped line items selectively…");
-   - `DeleteSegment` sends the group **plus all its lines** with DELETE, last segment first;
-   - `ConvertToNonRampedGroup` only after the later segments are gone.
- One-time lines added to a ramp get no `EndDate` or `PeriodBoundary`. One-time or evergreen bundle children never carry Proportional `QuantityScaleMethod`: it locks every later place on the quote ("Group ramping is not allowed for One-Time/Evergreen child with Proportional QSM").
- Ramp adds through AI tools: always pass `quantity`, or a bundle component takes its catalog quantity (RC-36).

## Verification (read-only)

- SELECT CalculationStatus, GrandTotal FROM Quote WHERE Id = :id
- Line count, QuoteLineRelationship count per bundle, no "Transaction Incomplete"

## Reference material

- `knowledge/rc-k10-sales-transaction-api`
- `knowledge/rc-k1-product-data-model`

## Recipes that will call it

RC-11, RC-20, RC-22, RC-30, RC-31, RC-32, RC-33, RC-34, RC-35, RC-00 storyline
- RC-36 (AI ramp tools: ApplyQuoteRampAction, AddProductToRampSegmentsAction, BundleComponentService)

## Neutrality notes

- Use QuantumBit catalog codes or DEMO- codes in examples only

## Proposed package layout

```
skills/rc-place-sales-transaction/
  <entry file>      name + description front matter, operations, guardrails
  scripts/          lifted and parameterised scripts
  reference/        links or excerpts of the knowledge docs above
```
