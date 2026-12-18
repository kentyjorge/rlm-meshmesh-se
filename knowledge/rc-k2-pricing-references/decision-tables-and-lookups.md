# Decision Tables and Lookup Tables

Reference for MeshMesh. Revenue Cloud v68.0 (Winter '27 / Release 264).

## What a decision table is

A decision table is a materialized lookup. A refresh reads its source object and copies rows into the engine.
After that, nothing re-reads the source. So a decision table is a cache with no automatic invalidation.

Every one of these symptoms is the same problem, a stale table:
- Pricing is right in the data and wrong in the quote.
- A tier does not apply.
- A contracted price is ignored.
- A new SKU prices as if it did not exist.
The failure is silent. There is no error.

## Two layers

1. Definition: columns, source binding, criteria, hit policy. Authored in metadata (decisionTable-meta.xml) or Tooling API.
2. Data: the rows. Populated by refresh (source tables), by CSV upload (CSV tables), or by a context definition.

Editing the definition does not update rows. A definition change is not live until a refresh completes.

## Source types (dataSourceType)

| Type | Rows come from |
|---|---|
| SingleSobject | One source object |
| MultipleSobjects | Several joined dataset objects (standard tables only) |
| CsvUpload | An uploaded CSV |
| ContextDefinition | Hydrated at runtime from a context definition |

## Columns (parameters)

- INPUT: a match condition. Has an operator and a sequence number.
- OUTPUT: a returned value.
- ROWCRITERIA: a per-row filter column.
conditionType (All, Any, Custom) and conditionCriteria (for example 1 AND 2) say how INPUT columns combine, using their sequence numbers.
filterResultBy is the hit policy (AnyValue, CollectOperator, FirstMatch, OutputOrder, Priority, RuleOrder, UniqueValues).
collectOperator (None, Count, Maximum, Minimum, Sum) aggregates hits.
usageType ties the table to a purpose (for example DefaultPricing, DefaultRating, PricingDiscovery, ProductQualification, ProductCategoryQualification).
Operators include Equals, NotEquals, GreaterThan, GreaterOrEqual, LessThan, LessOrEqual, Contains, Matches, IsNull, IsNotNull, ExistsIn, DoesNotExistIn.

Example: RLM_CostBookEntries reads CostBookEntry. INPUT ProductId (sequence 1) and INPUT CurrencyIsoCode (sequence 2), condition 1 AND 2, OUTPUT Cost. Used for the list price component.

## Tables seen in the repo and procedures

Shipped as metadata: RLM_CostBookEntries (CostBookEntry), RLM_ProductQualification (ProductQualification),
RLM_ProductCategoryQualification (ProductCategoryQualification), RLM_Channel_Program_Level_Partner (partner pricing bundle).
Referenced by the default pricing procedure (created by the platform or other setup): Contract_Pricing_Entries_Decision_Table (from ContractItemPrice),
Contract_Pricing_Volume_Tiers and Contract_Pricing_Adjustment_Tiers (from ContractItemPriceAdjTier), Price_Adjustment_Tier_Decision_Table,
Attribute_Based_Adjustment_Decision_Table, Bundle_Based_Adjustment_Decision_Table, Index_Rate_Decision_Table.
Do not treat any list as a full inventory. Discover tables from the org.

## Lifecycle

author or deploy, then activate, then (to edit) deactivate, edit, activate, then refresh.
- An Active table cannot be edited in place. The platform blocks it. Deactivate first.
- Status values: Draft, Active, Inactive, ActivationInProgress.
- Setup objects for decision tables are Tooling-only. Apex cannot insert, update or delete a DecisionTable (it fails at compile time).

## Refresh

- The refreshDecisionTable action is asynchronous and can be called from Flow or REST only, not from Apex.
- Inputs: DecisionTableApiName (required), isDecisionTableIncremental (optional), VersionNumber (needed for versioned CSV tables).
- Limits: 40 standard and 60 advanced full refreshes per org per hour. Do not refresh in a tight loop.
- A full refresh updates LastSyncDate. An incremental refresh updates only LastIncrementalSyncDate, and only works if incremental sync is enabled on the table (none shipped by the repo have it).
- The response says Queued and gives no tracker. Check the timestamps to see completion.
- Identify a table by DeveloperName (API name) or SetupName. Never by MasterLabel, which is the constant text "Decision Tables".
- An invalid or inactive table name faults the calling flow. A record-triggered after-save flow that faults rolls back the save, so add fault handling.

- **Refresh returns early (Release 264, upstream-verified).** Queued refreshes finish minutes later, and pricing during that window can get empty lookups with no error. Poll `DecisionTable.RefreshStatus` with the later of `LastSyncDate` and `LastIncrementalSyncDate` until it's after the refresh start, `Completed`, and stable over two polls. Allow about 10 minutes; 3–4 is typical. Rating, qualification and tax tables have no runtime refresh. Source: Revenue Cloud Base Foundations (Apache 2.0), reviewed 05fd64ac.

## When to refresh (the timing rule)

Refresh when the table's source criteria become true, not when the source row is created.
Example: tier tables filter on the contract being Activated. Refreshing at contract creation excludes those rows and still updates LastSyncDate,
so the table looks fresh while holding nothing. Refresh when the contract becomes Activated.

Also refresh after: any catalog, price book, rate or contract data load; a bulk load of contract prices that does not end in activation; adding a rate to a rate card.

## Checking freshness

Verdicts: Fresh (last sync is after the newest change in every object the table reads), Stale, Not comparable (the check declined to guess),
Unknown (source could not be read).
- Compare each table to its own source object's newest LastModifiedDate. Do not generalize one source's timestamp to a sibling table.
- Use LastModifiedDate, not CreatedDate, because edited rows also invalidate a table.
- A table that reads a column through a lookup goes stale when the lookup's record changes, with no row of its own touched.
- Limits of the check: a deleted source row leaves no timestamp, and rows hidden from the running user by sharing are invisible. Fresh is a readiness signal, not proof.
- Read the table's real source filter from DecisionTableSourceCriteria rather than assuming none.

## CSV tables

- Two-step upload: create a ContentVersion holding the CSV (first row is the headers matching column field names), then post its id to the table's file resource.
- Upload appends. Do not use deleteAllRows (it can fail while leaving rows intact). To replace data, create a new table and upload again.
- Cell coercion: Boolean accepts only true or false (1 and 0 are rejected). DateTime needs milliseconds and a Z suffix. Percent is stored as typed, with no scaling.
- Bad rows are dropped silently and the upload ends CompletedWithErrors. Read rows back and compare counts.
- Salesforce Pricing supports only a narrower CSV subset (text or date-time, boolean, number). Currency is not supported as an input rule variable.

## Recipe-table mappings

A ListPrice or lookup-driven step needs a PricingRecipeTableMapping row that links the pricing recipe to the decision table and sets the component type.
Having an Active table is not enough. If the mapping is missing the step fails with a ListPrice lookup invalid error. The mapping task fails fast when the table itself is missing.

## Common mistakes

- Assuming a table's existence means the recipe mapping exists.
- Hooking a refresh to record creation when the table filters on a later state.
- Leaving a refresh out after a data load, then debugging the procedure instead.
- Not passing CurrencyIsoCode into lookup steps in multicurrency orgs.

## Sources

unpackaged/pre/5_decisiontables/.

## Not verified here
Enum values were captured on Release 262 and are not re-verified on 264. Table names beyond the shipped metadata come from references inside the
default procedure and may differ per org and feature flags.
