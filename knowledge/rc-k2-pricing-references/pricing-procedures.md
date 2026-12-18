# Pricing Procedures (Expression Sets), Recipes and Procedure Plans

Reference for MeshMesh. Revenue Cloud v68.0 (Winter '27 / Release 264).

## What a pricing procedure is

A pricing procedure is an Expression Set (BRE): an ordered, flat list of steps that computes a price
waterfall. In metadata it is an ExpressionSetDefinition with one or more versions. Only one version is active.

Key header values for a pricing procedure:
- interfaceSourceType: PricingProcedure
- usageType / processType: DefaultPricing (a wrong value means it will not appear in pricing UIs or be invocable)

Revenue Cloud uses six expression set types: PricingProcedure (DefaultPricing), DiscoveryProcedure (PricingDiscovery),
RatingProcedure (DefaultRating), RatingDiscoveryProcedure (RatingDiscovery), QualificationProcedure (ProductQualification),
and Constraint (authored in CML, not as steps).

## Step model

- The step list is flat. Hierarchy comes from the parentStep field (a step name), not nesting.
- sequenceNumber is scoped per parent (children restart at 1). Reads return top-level steps alphabetically, so use sequenceNumber for execution order.
- name is a spaceless API name and is the key for parentStep. label is the readable text.
- Step types seen in the shipped default procedure: ListGroup (container), AdvancedListFilter (selects which lines a group applies to),
  BusinessKnowledgeModel (a calculation or assignment).

## Shipped default procedure: RLM_DefaultPricingProcedure

About 96 steps. Top-level order (sequence number, step):

1 Map context tags to common pricing variables
2 Map Line Item to Detail Item
3 Get base prices from price book (list price lookup)
4 Get unit cost from cost book
5 Assign the EffectiveFrom date to PricingDate
6 List Container (set net unit price for last-transaction pricing if missing)
7 Set pricing date for lines with contract pricing
8 Set the net unit price for lines with derived pricing
9 Set list price for lines with contract pricing
10 Set input unit price for lines with contract pricing
11 Set input unit price for lines without derived or last-transaction pricing
12 Calculate item net total price for lines without derived pricing
13 Set attribute-based pricing for lines without derived pricing
14 Set attribute-based pricing for lines without contract pricing
15 Apply bundle-based adjustments
16 Apply volume-based discounts to lines with contract and without derived pricing
17 Apply volume-based discounts to lines without contract or last-transaction pricing
18 Apply manual discounts to lines without derived pricing
19 Apply amount-based and percentage-based discounts
20 Apply price revision for lines with subscription and without derived pricing
21 Apply uplifts to ramped subscriptions during amendment
22 Filter lines with last-transaction pricing and assign net total price
23 Apply prorated pricing to term-defined lines
24 Apply prorated pricing to evergreen lines
25 Apply non-prorated pricing for lines without term-defined or evergreen pricing
26 Assign pricing term count to evergreen lines with non-prorated pricing
27 Apply non-prorated pricing to term-defined and evergreen lines
28 Assign total line amount for lines with inclusive price
29 Calculate cost and margin for priced lines
30 Assign TotalLineAmount to ItemSubtotal and ItemNetTotalPrice to ItemTotalPrice
31 List Apply Amount Based Header Discount
32 Apply Percentage Based Header Discount
33 Apply Header Price Override
34 Discount Distribution Service
35 Calculate total amount (sum of item net total prices)
36 Calculate subtotal (sum of total line amounts)
37 Calculate item group subtotal

Read this as a waterfall: list price, then contract price, attribute adjustments, bundle adjustments, volume tiers, manual and
amount/percentage discounts, price revision and uplift, proration or non-prorated subscription math, cost and margin, header
discounts and overrides, then totals.

Other shipped procedures: RLM_ProductDiscoveryPricingProcedure, RLM_PRM_DISTI_Pricing_Procedure, RLM_Price_Distribution_Procedure,
RLM_Revenue_Management_Recalc_Procedure, RLM_DefaultPricingDiscoveryProcedure, Salesforce_Pricing_Discovery_Procedure,
RLM_DefaultRatingProcedure, RLM_DefaultRatingDiscoveryProcedure, Negotiable_Rating_Procedure,
RLM_ProductDiscoveryQualificationProcedure.

## How a step reads a lookup table

A step can read a decision table by API name. The default procedure's lookup references include:
RLM_CostBookEntries (list price component), Contract_Pricing_Entries_Decision_Table, Contract_Pricing_Volume_Tiers,
Price_Adjustment_Tier_Decision_Table, Attribute_Based_Adjustment_Decision_Table, Bundle_Based_Adjustment_Decision_Table,
Index_Rate_Decision_Table.

Reference strategy: prefer the lookup API name (LookUpApiName). Add a LookUpId only when a known org issue requires it,
and never put two LookUpId parameters in one step (this causes a generic "unexpected error" on deploy).

## Dependencies (satisfy before deploying or activating a procedure)

1. Decision tables exist, are Active, and are refreshed.
2. Recipe-to-table mapping exists. A ListPrice step fails with "Ensure that the lookup table in the ListPrice step is valid"
   even when the table is Active, if the PricingRecipeTableMapping row is missing. In the repo, the default recipe NGPDefaultRecipe
   maps RLM_CostBookEntries as ListPrice.
3. Context definition has every context attribute and tag the procedure reads. A procedure can deploy fine and then fail at quote save
   with "Invalid tag attribute name key".
4. Price adjustment schedules are active and their placeholders resolve.

## Layering model (core, feature, overlay)

- Core layer: global defaults (for example the baseline cost-book list price mapping).
- Feature layer: additive prerequisites and procedures for one feature pack (for example partner pricing).
- Overlay layer: data and plan adjustments applied after metadata deploys (procedure plan sections and options, context extensions).

Wiring order: activate and refresh lookup artifacts, ensure core recipe mappings, deploy core procedures, ensure feature mappings,
deploy feature procedures, apply context updates, apply procedure plan overlays, verify.

## Procedure plans

A ProcedurePlanDefinition with versions, sections (sub-section types such as DefaultPricing), options (priority and the expression set to run),
and criteria (sequence, field path, operator) selects which procedure runs. Overlay rules:
- Deactivate the plan version, change it, then reactivate.
- Place a new section by anchor (after a named sub-section type), not by a hard-coded sequence number.
- An expression set referenced by an active plan version cannot be modified until that plan version is deactivated.

## Changing a procedure safely

- Two authoring paths: Metadata API (source-controlled XML) and Connect API (runtime changes). Step shapes are identical.
- Lifecycle is deactivate, modify, reactivate. Two separate locks exist: the ExpressionSetVersion and any active ProcedurePlanDefinitionVersion that references it.
- Connect payloads must be HTML-unescaped before sending (escaped quote entities make the engine reject them).
- Keep the version id on a replace and drop it on a create. Do not change resourceInitializationType after creation (immutable).
- Do not send a label field to Connect, and keep step names free of spaces.
- Test changes on a disposable clone, never on the shipped RLM_DefaultPricingProcedure.
- Engine validation is structural, not functional: removing a producing step can leave consumers silently wrong with no error.
- Expression sets that contain lookup ID placeholders cannot be deployed with a plain sf project deploy. They need the CCI deploy task, which resolves the placeholders to real decision table ids first.

## Troubleshooting quick list

- ListPrice lookup invalid: check placeholder resolution, table exists, recipe mapping exists, mapping component type is correct.
- Wrong currency price: a lookup step is missing CurrencyIsoCode.
- Generic "unexpected error" on an expression set deploy: an active plan version is locking it, or a step has duplicate LookUpId parameters.
- Invalid tag attribute name key: context definition is missing the attribute or tag.

## Sources

force-app/main/default/expressionSetDefinition/RLM_DefaultPricingProcedure.expressionSetDefinition-meta.xml.

## Not verified here
The step list above was read from the shipped metadata file, not from a live org. A live org may differ by version.

## Change discipline (Release 264)
- **Discover first.** Read which procedure Revenue Settings points at and which version is active. Don't assume the default name.
- **Work on a clone or new version.** Configure it, Simulate it, and only then activate it or repoint Revenue Settings. Apply rank = version (RC-02 D-06).
- **Ordering rules:**
  - Pricing Setting comes first, once.
  - After DDS only Aggregate Price and Rounding.
  - Aggregate Price comes after DDS, or after Derived Price filtered to contributing lines.
  - Derived Price and DDS never share a procedure. Save rejects some combinations; others need Simulate to catch.
- Source: Revenue Cloud Base Foundations (Apache 2.0), reviewed 05fd64ac.
