# Pricing Procedure: Aggregate Element Not Populating a Custom Quote Field

**Symptom:** A pricing procedure has an Aggregate Price element whose result should land in a custom field on `Quote`. The field stays null or stale.

**Status:** Desk research only. Nothing was checked against a live org or against your actual procedure. The checklist below is ordered by likelihood. Each item says how to confirm it.

**Sources**
- Help: `research/rc-help/ind.pricing_use_the_aggregate_price_element.md`, `ind.pricing_roll_up_pricing_using_the_aggregate_price_element.md`, `ind.pricing_add_aggregate_price_element.md`, `ind.pricing_map_context_tags_in_pricing_procedures.md`, `ind.pricing_map_line_item_limits.md`
- Repo: (sections "Step ordering" and "Dropping an overlay step leaves its context mapping inert"), and the shipped procedure `force-app/main/default/expressionSetDefinition/RLM_DefaultPricingProcedure.expressionSetDefinition-meta.xml`

---

## How the value gets from the procedure to the Quote

The aggregate step does not write to the Quote. The path has four links, and a break at any one leaves the field null with no error.

```
Aggregate step ──► output variable ──► context tag ──► Context Definition attribute ──► SObject mapping ──► Quote.Custom__c
 (SUM etc.)        (step output)       (on header      (SalesTransaction node)          (persist/write-back    (needs FLS + field
                                        node)                                            mapping to Quote)      on the object)
```

Help states the middle links directly: context tags connect pricing procedure variables to context definition fields, and without them the procedure "can't read input data from the transaction or write calculated values back to it."

---

## Checklist (most likely cause first)

### 1. The output variable has no context tag, or the tag is on the wrong node
- Help: "In the Aggregate Price element, the **Output and GroupBy tags must belong to the same hierarchical level** within the context."
- To roll line items up to the quote header, the output tag must live on the header node (`SalesTransaction`). Don't group by a line-level field, and don't put the output on `SalesTransactionItem`.
- The shipped header totals do this. In `RLM_DefaultPricingProcedure`, the `TotalAmount` and `Subtotal` aggregates use `section-0-group-count = 0` (no group-by), `section-0-aggr-func = SUM`, and a header-level output.
- A group-by on `ProductCategory` produces per-group results at line level. That is the Help "Electronics = $146,590" example, and it is not a header value.
- **Confirm:** open the Aggregate step and check that its Output Variable's context tag resolves to a `SalesTransaction`-level attribute. Run `scripts/expression_sets/` inspect/trace on the procedure, for example `trace_expression_set.py --variable <YourOutput>`, to see who produces and consumes it.

### 2. The custom field isn't mapped in the Context Definition
This is the most common miss for a *custom* field. Adding `Quote.My_Field__c` doesn't add it to the context.
- You need three things on the active Context Definition. For this repo that is `RLM_SalesTransactionContext`:
  1. a context attribute on the `SalesTransaction` node,
  2. a tag on that attribute (this is what the procedure variable binds to),
  3. an SObject mapping from the attribute to `Quote.My_Field__c`. The mapping must be the one used for **persist/write-back**, and the attribute needs the right intents (hydrate and/or persist).
- Help (`ind.pricing_map_line_item_limits`): custom fields on quote line items, order products, and so on require updating the context definition.
- **Confirm:** `python scripts/context_service/definition/trace_context.py --target-org <alias> --field Quote.My_Field__c` (or `--tag <tag>` or `--unmapped`). This traces field ↔ tag ↔ attribute in both directions.
- To add a binding in place without a full deactivate: `mutate_context.py --add-tag` and `--add-mapping`. These pure inserts run on an active version.
- **Active-version rule:** modifying or deleting an existing node, attribute, or tag on an active version fails with `RECORD_UPDATE_FAILED`. Deactivate first, or use inserts only.

### 3. The attribute is `isTransient` or the mapping direction excludes persist
- A transient attribute is never persisted. The value exists in the engine session only, so the Simulate JSON shows it correctly while the Quote record stays null.
- **Confirm:** `describe_context.py` for the attribute's transient flag and its mappings.

### 4. The step is positioned after the "tail barrier," or reads stale operands
From `authoring-and-overlays.md` (live-proven in this repo):
- The procedure ends with a fixed tail of `DiscountDistributionService` (DDS), the `GroupingAndAggregatePricing` steps, and Rounding Rules.
- An aggregate step slots into the aggregate band cleanly. Anchor it `afterStep` to the **last existing aggregation**.
- A `FormulaBasedPricing` step placed after the tail is rejected. The error is misleading and names DDS ("You can add the Discount Distribution Service element only before the Rounding Rules and Aggregate elements").
- If you work around this by putting a formula **before** the aggregates, its operands are last reprice's values. The result lags one full reprice cycle and looks right only on an unchanged quote.
- Don't move the aggregates above DDS to fix ordering. DDS rewrites `NetUnitPrice` and `ItemNetTotalPrice`, so you would sum pre-header-discount prices.
- Help recommends the Aggregate element go after the Derived Price element, with a Where condition that targets only contributing lines.
- The aggregate function in the shipped procedure is SUM-only on a single line field. If you need a ratio or percentage, build a Salesforce formula field on Quote that divides the aggregated fields. Don't add an in-engine formula step.

### 5. "Write Back" is the wrong tool, and Roll Up has a restriction
- Help says to use the **Write Back** condition to *override the pricing output of a variable*. That is not the same as persisting to a record field. Persisting goes through the context mapping (item 2).
- Help also says that when calculating a **Roll Up Price**, you can't use Write Back to override the variable's output.
- If you used Roll Up Price (parent/child bundle total) rather than a plain aggregate, you get a different shape. The result is stored on the parent line (`ParentReference`), not on the header.

### 6. The step isn't in the *active* procedure, or the quote uses a different procedure
- Check that the procedure version is activated and set as the default (`ind.pricing_set_default_pricing_procedure`).
- This repo has more than one procedure, for example `RLM_DefaultPricingProcedure` and `RLM_PRM_DISTI_Pricing_Procedure`. Check that the quote under test actually prices with the one you edited.
- Cloning a version is easy to get wrong. Edits made to a draft don't affect runtime until it is activated.

### 7. Field-level security and field type
- The running user needs edit access on the custom field. Persist to a field without FLS fails silently or is dropped.
- Per the workspace rule, a permission set deploy is a full replacement of `<fieldPermissions>`. Retrieve the permission set first, then add the entries, then deploy.
- The field type must match the aggregate output type. A currency output into a text field, or the reverse, doesn't map cleanly.
- Fields that are formula, roll-up summary or otherwise read-only can't be written.

### 8. No reprice happened, or the step produced nothing
- Persistence happens when the quote reprices. Edit a line or click Calculate/Reprice after you change the procedure or mapping. An existing quote won't backfill on its own.
- Dropping a producing step leaves its context mapping in place. The field persists as **null** on every reprice, with no error, because there is no producer for the mapping to read.
- An aggregate over zero matching lines returns null or zero. Check your Where condition.

### 9. Avoid pricing loops
Help warns about circular dependencies. For example, if Net Unit Price is set from Input Unit Price, and an aggregate that depends on Net Unit Price changes Input Unit Price, you get a loop. A header-level aggregate output that feeds back into a line variable can cause this.

### 10. Step output declared twice
If you apply the step as an overlay and also list its output name in `addVariables`, the apply fails with `INVALID_INPUT: A context variable with the name '<Name>' already exists`. A step's output variable is created implicitly. `addVariables` is for input constants only.

---

## Fastest diagnostic path

1. **Simulate the procedure** with *Include in Output* on the aggregate step. If the JSON has the correct value, the step is fine and the break is in links 3 or 4 (checklist items 2, 3, 7). If the JSON is wrong or empty, look at items 1, 4, 6 and 8.
2. **`trace_context.py --field Quote.<Field>__c`.** If it reports the field as unmapped or has no tag, that is the cause in most cases.
3. **`trace_expression_set.py --variable <Output>`.** This confirms the step produces the variable and shows who consumes it.
4. **Check FLS** with a quick query. Use the underlying PermissionSet for profile-based FLS, per the workspace notes.
5. **Reprice a quote** and read the field via SOQL, not just the UI.

---

## What would help narrow it down

Share any of the following and the answer gets much more specific:
- the aggregate step's settings: group-by, function, output variable, and the tag it maps to,
- the procedure's DeveloperName and whether it is the default,
- whether the Simulate JSON shows the value,
- the Context Definition attribute and mapping for the custom field (output of `trace_context.py --field`).

## Caveats
- This is built from the Help articles in `rc-help` (262 docs) and from repo notes written against the 262/264 line. Behavior on a live 264 org may differ.
- Help documents Aggregate Price mostly for line-level grouping and bundle roll-up. Its text on writing a header aggregate to a custom record field is thin. The context-mapping explanation above comes from how the Context Service works in this repo, not from an explicit Help walkthrough.
