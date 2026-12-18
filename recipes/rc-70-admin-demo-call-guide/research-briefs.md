# Research briefs (copy into background research agents)

Replace the placeholders before sending. Every brief is **read-only**: the agent must not deploy, insert, update or delete anything in the org, and may only write files under its own output folder. Run A, B and C in parallel as background agents, and do D yourself while they run.

Placeholders: `{{ORG_ALIAS}}`, `{{CUSTOMER}}`, `{{CATALOG_ID}}` (if known), `{{OUT_DIR}}` (e.g. `/workspace/<you>/demo-research`), `{{CUSTOM_CODE_DIRS}}` (local folders holding the customer's custom Apex/LWC source, read-only), `{{QUOTE_FLEXIPAGE}}`.

---

## Brief A: Catalog, pricing and custom objects

```
READ-ONLY research in a Salesforce Revenue Cloud (RLM) org, alias {{ORG_ALIAS}} (sf CLI pre-authenticated; pass --target-org {{ORG_ALIAS}}). Do NOT change anything in the org. Write files only under {{OUT_DIR}}/config/.

Goal: inventory the product catalog and pricing configuration for an admin demo guide for "{{CUSTOMER}}". Pick good demo examples. Use SOQL (sf data query; --use-tooling-api for metadata objects) and describe calls. Use python3 for JSON parsing (jq may not be installed). Report:
1. Catalogs: ProductCatalog (Name, Code, CatalogType, EffectiveStartDate/EndDate, NumberOfCategories). Identify the customer's catalog ({{CATALOG_ID}} if known).
2. Categories: ProductCategory tree (parent/child, NumberOfProducts), ProductCategoryProduct counts.
3. Product setup for 3-4 representative products (a per-unit/recurring one, a one-time one, a contract-priced one, a bundle): Product2 (Type, ConfigureDuringSale, IsAssetizable, QuantityUnitOfMeasure, custom fields), ProductSellingModelOption → ProductSellingModel (SellingModelType, PricingTerm, PricingTermUnit), ProductClassification / ProductAttributeDefinition.
4. Bundle structure for 1-2 bundles: ProductComponentGroup (min/max), ProductRelatedComponent (required, default, quantity, IsQuantityEditable, QuantityScaleMethod, DoesBundlePriceIncludeChild), ProductRelationshipType.
5. Pricing: Pricebook2 + PricebookEntry for the demo products; PriceAdjustmentSchedule (type, IsActive) + PriceAdjustmentTier + AttributeBasedAdjustment; ContractItemPrice on contracts with IsPricingContract = true (pick one pricing contract with a visible discount vs list).
6. Pricing procedure: ExpressionSet with UsageType DefaultPricing; list ExpressionSetVersion (ApiName, VersionNumber, IsActive, Rank, StartDateTime) — query with WHERE ExpressionSet.ApiName = '<name>'. Retrieve the ExpressionSetDefinition and list each active version's steps in order. Procedure plan: ProcedurePlanDefinition / ProcedurePlanSection / ProcedurePlanOption (sections and the procedure each runs). Context definition used.
7. Decision tables used by pricing (tooling DecisionTable: DeveloperName, Status).
8. Custom objects and custom fields related to the customer's quoting model (e.g. property/site/location objects, group or bundle helper objects, document helper objects, custom fields on QuoteLineGroup, QuoteLineItem, Asset, Product2, Contract): purpose (inferred), key fields with types/lookup targets, record counts.

Return a concise structured summary (<= 1000 words) with exact API names, Ids for suggested demo records (catalog, 2 categories, 3 products, 1 bundle, 1 price book, 1 tier schedule, 1 pricing contract), the pricing procedure step list per active version, and gaps (e.g. no tier schedule for the customer's products). Mark anything inferred.
```

## Brief B: Amendment, renewal and asset lifecycle

```
READ-ONLY research in a Salesforce Revenue Cloud (RLM) org, alias {{ORG_ALIAS}} (pass --target-org {{ORG_ALIAS}}). Do NOT change the org, and do NOT edit files outside {{OUT_DIR}}/lifecycle/. Folders {{CUSTOM_CODE_DIRS}} are read-only.

Goal: document the asset creation, amendment, renewal and asset-update lifecycle as built in this org. For each component give: API name, type/trigger, actionCalls (actionType + actionName, Apex class names), subflows, and the underlying Revenue Cloud standard action / API (initiateAmendment, initiateRenewal, initiateCancellation, createOrdersFromQuote, createContract, submitOrder, createOrUpdateAssetFromOrder, getRenewableAssetsSummary, syncQuoteOpportunity, refreshDecisionTable, Place Sales Transaction, platform event CreateAssetOrderEvent, etc.).

1. List active flows: sf data query -q "SELECT ApiName, Label, ProcessType, TriggerType, TriggerObjectOrEventLabel FROM FlowDefinitionView WHERE IsActive = true" --json > a file, then filter in python for names/labels matching RLM|Amend|Renew|Quote|Contract|Order|Asset|<customer prefix>.
2. Retrieve the relevant flows (sf project retrieve start -m "Flow:<name>" ... --target-metadata-dir {{OUT_DIR}}/lifecycle/flows --unzip) and read actionCalls/subflows. Managed/namespaced flows (e.g. arcFlow, quotingAI flows, runtime_industries_cfg) usually cannot be retrieved — say so.
3. List quick actions on Quote, Opportunity, Contract, Asset (tooling QuickActionDefinition: DeveloperName, MasterLabel, SobjectType, Type) and trace any LWC/flow actions to their Apex.
4. List active Apex triggers (tooling ApexTrigger WHERE Status='Active') touching Quote, QuoteLineItem, QuoteLineGroup, Order, Asset, Contract and summarize what they do.
5. Read custom Apex/LWC in {{CUSTOM_CODE_DIRS}} that is involved (grep for initiateAmendment, initiateRenewal, createStandardAction, PlaceSalesTransactionExecutor, callout:, /connect/).

Return a concise structured summary (<= 900 words) organized as: (1) Asset creation, (2) Amendment end-to-end, (3) Renewal end-to-end, (4) Asset update on amendment order activation, (5) any custom mechanism that carries data through the lifecycle (e.g. groups). For each, a table: component → type → apex/action → underlying API. Use exact API names; mark inferences; separate standard vs custom.
```

## Brief C: Browse Catalog / Product Discovery

```
READ-ONLY research in a Salesforce Revenue Cloud (RLM) org, alias {{ORG_ALIAS}}. Do NOT change the org. Write files only under {{OUT_DIR}}/browse/.

Goal: explain what happens when a user clicks the standard BrowseCatalog action on a Quote (Dynamic Actions on FlexiPage {{QUOTE_FLEXIPAGE}}), and any custom product-browse flow.
1. Retrieve Settings (try -m "Settings:ProductDiscovery" -m "Settings:RevenueManagement" -m "Settings:IndustriesPricing" -m "Settings:ProductConfigurator"; if a name fails, list Settings members). Report discoverProductsFlowNameOrgValue, prodDiscDefaultCatalogOrgValue, the browse context definition, discovery pricing and qualification procedures, guided selling / constraint flags.
2. Retrieve the configured discovery flow and any other active flows named like *DiscoverProducts* or ProductConfig. For each, list elements: actionCalls, subflows, screen components (extensionName, e.g. runtime_revenue_products:prdLstContainer, flowruntime:datatable, c:<customLwc>), and Apex. Note if a flow has no actionCalls (all work in managed components).
3. If a custom LWC is used (c:...), find its source in {{CUSTOM_CODE_DIRS}} and trace @salesforce/apex imports → Apex classes → standard invocable actions (getProducts, findProducts, getCategories, getRecommendedProducts) or Place Sales Transaction.
4. Check ProductConfigurationFlow / ProductConfigFlowAssignment records (custom configurator assignments).

Return (<= 500 words): flow API name + label, how it's wired (setting name/value), an elements table (element → type → name → purpose), APIs underneath (label managed-component endpoints as "inferred"), the catalog shown, and what to demo.
```

## Brief D: How the custom UI calls pricing (do this yourself)

```bash
# 1. Find the custom quote UI components on the quote page
F=$(find <retrieved flexipage dir> -name "*.flexipage"); grep -n "<componentName>" $F

# 2. Find Revenue Cloud API usage in custom Apex
grep -rn "PlaceSalesTransactionExecutor\|RevSalesTrxn\|PricingPreferenceEnum\.\|ConfigurationExecutionEnum\.\|ConnectApi\.\|createStandardAction\|callout:\|/connect/" {{CUSTOM_CODE_DIRS}} --include=*.cls | grep -v Test.cls

# 3. Map UI buttons to Apex methods
grep -ho "import [a-zA-Z]* from '@salesforce/apex/[^']*'" <lwc dir>/<component>/*.js | sort -u
grep -n "@AuraEnabled" -A1 <controller>.cls | grep static

# 4. Embedded flows / modals inside the LWC
grep -n "flow-api-name\|lightning-flow\|import .* from 'c/" <lwc dir>/<component>/*

# 5. Check which version is deployed (local copies may differ between people)
sf data query --use-tooling-api --target-org {{ORG_ALIAS}} -q "SELECT Name, LastModifiedDate FROM ApexClass WHERE Name IN ('<class1>','<class2>')"
```

Produce a table with these columns: UI action → Apex method → pricing preference (Force/Skip/System) → configuration (Force/Skip). Check every row against the code. Some actions use a different API than the rest; for example, in one demo org Clone Group called the REST Clone Sales Transaction API through a named credential.
