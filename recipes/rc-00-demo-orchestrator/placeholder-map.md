# RC-00 Placeholder Map and Rename Policy (v2)

The child recipes use three token styles. All of them resolve from `demo-spec.json` or from the ledger (`state.json` → `ids.*` / `phases.*.outputs`). `recipe-registry.json` holds the same data per recipe in machine-readable form (`placeholderMap`). This page is the human/agent quick view.

| Style | Used by | Rule |
|---|---|---|
| `{{TOKEN}}` | RC-01, RC-20, RC-21, RC-22, RC-30, RC-31, RC-40, RC-41, RC-43, RC-50, RC-52, RC-60, RC-61, RC-63, RC-64, RC-80, RC-81 | Replace before running. **Exception:** a `{{NAME}}` that stands for a secret (for example the consumer secret) stays a secure credential placeholder. The platform prompts the user in a masked dialog. Never resolve it yourself. |
| `<<TOKEN>>` | RC-11, RC-32, RC-33, RC-34, RC-35 | Replace before running |
| `__TOKEN__` | RC-10 | Replaced in files with `sed` (recipe step 1). Reset `__CONSUMER_SECRET__` after deploy |

## Org and project
| Token(s) | Source |
|---|---|
| `{{ORG_ALIAS}}`, `<<TARGET_ORG>>`, `<ORG>`, `<alias>`, `<ORG_ALIAS>` | `$.org.alias`, written **literally** in every command |
| `__MY_DOMAIN_URL__` | `$.org.myDomainUrl` (no trailing slash) |
| `__CONTACT_EMAIL__`, `<admin email>` | `$.org.adminEmail` |
| `<admin username>` | `$.org.adminUsername` |
| `<<PROJECT_DIR>>`, `{{WORKDIR}}` | The owning agent's folder: `/workspace/A1/sfdx`, `/workspace/A2`, `/workspace/A3/sfdx`, `/workspace/A4/sfdx` |
| `__CONSUMER_KEY__` | Runtime: retrieved from ConnectedApp `RevCloud` (OAuth recipe step 3) |
| `__CONSUMER_SECRET__` | Secure placeholder only (OAuth recipe step 4, option A) |

## Prefixes
| Token(s) | Source | Example |
|---|---|---|
| `{{PREFIX}}` | `$.prefixes.product` | `DEMO` → `DEMO-SUB-01` |
| `{{CODE_PREFIX}}` | `$.prefixes.record` | `AC` → `AC_SUPPORT_LEVEL` |
| `{{Prefix}}` (guided selling; custom demos only) | `$.prefixes.apex` | `QB_` → `QB_Guided_Quote` (qb-flow) (card-legacy) |
| `{{CLASS_NAME_PREFIX}}` | The common leading word of `$.catalog.classifications[*].name` | `Demo` |

## Catalog (A2)
| Token / SPEC block | Source |
|---|---|
| `{{CATALOG_NAME}}` / `{{CATALOG_CODE}}` / `{{CATALOG_DESCRIPTION}}` | `$.catalog.catalog.name` / `.code` / `.description` |
| `{{ATTR_CATEGORY_NAME}}` / `{{ATTR_CATEGORY_CODE}}` | `$.catalog.attributeCategory.name` / `.code` |
| Step 1 SPEC (`picklists`, `defaults`, `attrMeta`, `notPriceImpacting`, `classCodes`, `classes`) | `$.catalog.attributes[*]` (code, values, default, name, developerName, priceImpacting) and `$.catalog.classifications[*]` |
| Step 2 SPEC `spec` rows | `$.catalog.products[*]`: code, name, family, classification, category, description, `prices.TERM` (col 6), `prices.ONE` (col 7, `null` when absent) |
| Step 2 SPEC `catSpec` rows | `$.catalog.catalog.categories[*]`: name, code, parent (category **code**), sort |
| Step 6 SPEC rows | `$.catalog.levelAdjustments.rules[*]`: product, attribute, value, type, amount |
| `{{PSM_TERM_ID}}`, `{{PSM_ONE_ID}}` | `ledger:ids.psm.term` / `.oneTime`, discovered **by name** from `$.sellingModels.term` / `.oneTime` |
| `{{PRORATION_ID}}`, `{{TAX_POLICY_ID}}`, `{{BILL_ADVANCE_ID}}`, `{{BILL_ARREARS_ID}}`, `{{ATTR_SCHEDULE_ID}}` | `ledger:ids.*` (catalog recipe step 0) |
| `{{CATALOG_ID}}`, `{{STD_PRICEBOOK_ID}}` | `ledger:ids.catalog`, `ledger:ids.standardPricebook` |
| `{{PRODUCT_ID}}`, `{{TERM_PBE_ID}}`, `{{LIST_PRICE}}`, `{{START}}`, `{{END}}`, `{{QUOTE_ID}}` (verification) | Runtime values for the ZZ-TEST quote. Not stored in the ledger |

## Usage plans (A2, one pass per `$.usageProducts[i]`)
| Token | Source |
|---|---|
| `{{PLAN_NAME}}` / `{{PLAN_SKU}}` / `{{PLAN_MONTHLY_FEE}}` | `planProduct.Name` / `.StockKeepingUnit` / `.monthlyFee` |
| `{{RESOURCE_NAME}}` / `{{RESOURCE_CODE}}` | `usageResource.Name` / `.Code` |
| `{{ALLOWANCE_QTY}}`, `{{BASE_RATE}}`, tier table | `grant.Quantity`, `rates.base.Rate`, `rates.tiers.bands` |
| `{{CATEGORY_ID}}` | `ledger:ids.categories[<usageProducts[i].category>]` |
| `{{PRICEBOOK_ID}}`, `{{PSM_TERM_MONTHLY_ID}}`, `{{UOM_CURRENCY_ID}}`, `{{BASE_RATE_CARD_ID}}`, `{{TIER_RATE_CARD_ID}}` | `ledger:ids.*` (usage recipe prerequisites) |
| `{{UOM_CLASS_ID}}`, `{{UOM_ID}}`, `{{DEF_PRODUCT_ID}}`, `{{USAGE_RESOURCE_ID}}`, `{{PLAN_PRODUCT_ID}}`, `{{PUR_ID}}`, policy ids, `{{GRANT_ID}}`, `{{TIER_RCE_ID}}` | Runtime: record them in `phases.A2-usage.outputs.<planSku>` as they are created |

## Guided selling (A3)
| Token / item | Source |
|---|---|
| `{{Brand}}` | `$.guidedSelling.brandLabel` |
| RC-30 qb-flow: `Get_Product_*` lookups and builder constants `BUNDLE`/`FLOWS`/`API`/`API_GOV` | `$.guidedSelling.products` |
| RC-30 qb-flow: `frmDefaultApiQty` / `defaultApiQuantity`, `frmApprovalNote` | `$.guidedSelling.apiQtyByUsage`, `$.guidedSelling.approvalNote` |
| Need → product mapping in the builder and the flow formulas | `$.guidedSelling.needs[*].products`, `.alwaysAdd`, `.volumeInputs` |
| `{{BUNDLE_CODE}}` and the bundle rule | `$.guidedSelling.bundleRule.bundleCode` / `.whenNeedsAll` |
| Hard-coded `TERM_PSM` in the builder class | Replace with `[SELECT Id FROM ProductSellingModel WHERE Name = :'<$.sellingModels.term>' AND Status = 'Active' LIMIT 1]` |

## Line editor (A3; standalone RC-33/RC-34 only; RC-35 already contains them)
| Token | Source |
|---|---|
| `<<HOST_CONTROLLER>>` / `<<HOST_LWC>>` | `$.quoteExperience.lineEditor.hostController` / `.hostLwc` |
| `<<TEST_QUOTE_ID>>` | `ledger:phases.A3-guided-selling.outputs.testQuoteId` |
| `<<BUNDLE_PRODUCT>>` / `<<SIMPLE_PRODUCT>>` | `$.bundles[0].name` / `$.catalog.products[0].name` |

## Lifecycle (A4)
| Token | Source |
|---|---|
| `{{UPSELL_STAGE}}` / `{{UPSELL_TYPE}}` | `$.lifecycle.upsellStage` / `.upsellType`. Verify both against the Opportunity picklists (renewal recipe step 1) |
| `{{DEMO_ACCOUNT_ID}}` / `{{CONTRACT_ID}}` | `ledger:phases.A4-storyline.outputs.accounts.<key>` / `.contracts[n]` |
| Renewal term values (recipe step 6) | `$.lifecycle.renewalTerm` / `.renewalTermUnit` |

## RC-01 Demo seed data (A4)
| Token / flag | Source |
|---|---|
| `{{ORG_ALIAS}}` | `$.org.alias` |
| `--no-custom` | When `$.seed.includeCustomFields` is false |
| Demo Scenario relabel (Step 5) | When `$.seed.relabelSite` is true |
| Storyline account tag | `$.seed.demoScenarioTag` (written to Account Site on storyline accounts) |

## RC-22 Partner pricing (A2)
| SPEC item in `load-partner-rows.apex` | Source |
|---|---|
| `percentByPartnerName` | `$.partnerPricing.partners[*]` (name → percent) |
| `DEFAULT_PERCENT` | `$.partnerPricing.defaultPercent` |
| `INCLUDE_TYPE_PARTNER` | `$.partnerPricing.includeTypePartner` (keep false) |
| Optional pricing wiring | Only when `$.partnerPricing.wirePricing` is true |

## RC-31 Ramp lines (A3)
| Token | Source |
|---|---|
| `{{WORKDIR}}` | `/workspace/A3` |
| Segments | `$.ramp.segments[*]`: start = quote start + `startOffsetMonths`; end = start + `months` − 1 day; uplift → `QuoteLineGroup.UnitPriceUplift` |
| `{{QUOTE_ID}}` | `ledger:phases.A3-guided-selling.outputs.testQuoteId` (test), then the storyline quote |

## RC-32 Custom product list / RC-35 Quote group workspace (A3)
| Token | Source |
|---|---|
| `<<PROJECT_DIR>>` | `/workspace/A3/sfdx` |
| `<<RECIPE_DIR>>` | `.refs/rlm-custom-plp-configure-before-add` / `.refs/rlm-quote-group-workspace` |
| `<<BUNDLE_PRODUCT>>` / `<<SIMPLE_PRODUCT>>` | `$.bundles[0].name` / `$.catalog.products[0].name` |
| `<<MY_DOMAIN_URL>>` | `$.org.myDomainUrl` (RC-35 remote site) |
| `<<LINKED_OBJECT_LABEL>>` | `$.workspace.linkedObjectLabel`; rename the object API name only if `$.workspace.renameObject` is true |
| `<<ACCOUNT_ID>>` / `<<TEST_QUOTE_ID>>` | Ledger outputs of the A3 test quote or the storyline |

## RC-40 Quote clauses (A5)
| Token | Source |
|---|---|
| `{{PREFIX}}` (renames `QC_`) | `$.prefixes.record` (for example `AC` → `AC_SyncQuoteClauses`) |
| `{{CATEGORY_LABEL}}` / `{{CATEGORY_DEV_NAME}}` / `{{CATEGORY_DESCRIPTION}}` | `$.clauses.category.*` |
| `{{CATEGORY_ID}}` | Runtime: ClauseCatgConfiguration Id, **15-character form** → `ledger:ids.clauseCategory` |
| `{{CLAUSE_SET_NAME}}` | `$.clauses.clauseSetName` |
| Clause SPEC | `$.clauses.clauses[*]` (Name, Description, Content, addedWhen); the Apex constants must match the names exactly |
| `{{PAYMENT_TERMS_FIELD}}` / `{{LIMITATION_FIELD}}` / `{{AUTORENEW_FIELD}}` | `$.clauses.paymentTermsField` / `limitationField` / `autoRenewField` |
| `{{USERNAME_n}}` | `$.clauses.permissionSetUsers[*]` |

## RC-41 Approval tools (A5)
| Token / constant | Source |
|---|---|
| `{{APPROVAL_FLOW}}` → `QuoteApprovalService.FLOW_API_NAME` | `$.approvals.flowApiName` (verified in Step 0) |
| `{{APPROVAL_DATA_FLOW}}` → `ExplainQuoteApprovalsAction.DATA_FLOW` | `$.approvals.dataFlowApiName` (only if `deployExplain`) |
| `GetQuoteApprovalContextAction.DEFAULT_HEADER_FIELDS` | `$.approvals.headerFields` |
| `{{APPROVAL_RULES_DIGEST}}` (agent instructions) | `$.approvals.rulesDigest` |
| `NAMED_CREDENTIAL` | Always `callout:SelfOrgNC` (RevCloud stack from RC-10) |
| MCP / Agentforce exposure | `$.approvals.exposeVia` |

## RC-50 Quote template (two stages), RC-51 merged lines, RC-52 SOW (A3)
| Token / input | Source |
|---|---|
| `{{ORG_ALIAS}}` | `$.org.alias` |
| Stage 1 path | `$.proposal.template.path` (`auto` → decided in RC-50 Step 1: A, B, C or current) |
| Stage 1 names | `$.proposal.template.base` / `extract` / `transform` (QB_Customer_Quote, QBCustomerQuoteExtract, QBCustomerQuoteTransform); counts `$.proposal.template.expectedItems` (70 / 68) |
| Stage 2 (`brand.json`) | `$.proposal.template.stage2` (enabled, prefix, sellerText) + `$.proposal.branding.resolved` (logo, colours) |
| Test quotes | `$.proposal.template.testQuotes` (bundle + clauses + discount; partner) |
| Legacy cross-org clone (Appendix A only) | `$.proposal.legacyClone.*`, `$.org.sourceOrgAlias` |
| RC-51 merge key / product-name source | `$.proposal.merged.*` |
| RC-52 template set / constant adaptation | `$.proposal.sow.*` |

## RC-60 Close Won, Contract & Create Order (A4, v3)
| Token | Source |
|---|---|
| `{{PREFIX}}` | `$.prefixes.record` |
| `{{CLOSED_WON_STAGE}}` / `{{QUOTE_ACCEPTED_STATUS}}` | `$.closeWon.closedWonStage` / `quoteAcceptedStatus` (verify against the picklists) |
| `APPROVAL_FIELD` (generator) | `$.closeWon.approvalField`; null (default) → no approval gate. Renewal is fixed at 1 / Annual in the v3 template |
| `{{OPP_FLEXIPAGE}}` / `{{ANCHOR_ACTION}}` | `$.closeWon.oppFlexipage` / `anchorAction` |

## Demo type and branding (A0 / A3)
| Item | Source |
|---|---|
| Demo type | `$.demo.type` = `standard` (QuantumBit) or `custom` |
| Branding source | Standard demos need none (QB_Customer_Quote as is). Custom: `$.proposal.branding.source` = `provided` / `website` |
| Resolved logo and colours | `$.proposal.branding.resolved` (written by A3 for RC-50 Stage 2 and RC-81 branding; confirmed with the user) |
| RC-30 pricing mode | `$.guidedSelling.pricingMode` (`in-org` default; `callout` → label `QB_Pricing_Use_Callout = true`, needs RC-10) |
| RC-31 action label | `$.ramp.actionLabel` (default "Build Ramp Schedule") |
| RC-52 services SOW metadata | `$.proposal.sow.servicesProducts[*]` (`productCode`, `sowScope`), `$.proposal.sow.laborFamily` |

## RC-51 Customer Quote extension (A3)
| Item | Source |
|---|---|
| Enable | `$.proposal.mode = merged-customer` and `$.proposal.merged.customerQuote.enabled` |
| Template / mapper names | `$.proposal.merged.customerQuote.templateName` / `extractName` / `transformName` (mapper names without underscores; `build_mappers.py` regenerates the globalKeys) |
| Company block, renewal terms | `$.proposal.merged.customerQuote.companyBlock` / `renewalTermsText` (Transform constants) |
| Group links | `$.proposal.merged.groupLinkSource` = `RC-35` (Linked_Record__c / Group_Link__c) or `none` (no appendix) |

## RC-62 Renewal Quote v2 (A4)
| Token | Source |
|---|---|
| `{{ORG_ALIAS}}` | `$.org.alias` |
| `{{OPP_FLEXIPAGE}}` | `$.closeWon.oppFlexipage` (same Opportunity page as RC-60; retrieve it fresh before each edit) |
| `{{DEMO_ACCOUNT_ID}}` | `ledger:phases.A4-storyline.outputs.accounts.acct1` |
| `{{OPP_ID}}` | `ledger:phases.A4-storyline.outputs.renewalOpportunity` |
| Backfill `RenewalTerm` / `RenewalTermUnit` | `$.lifecycle.renewalTermBySellingModel` (Term Annual → 1 / Annual; Term Monthly → 12 / Months) |

## Rename policy
Rename only what you must. Every rename has to be applied consistently to the class/flow name, its file names, its `-meta.xml`, every cross-reference, and the tests.

| Artefact family | Default | Rename when |
|---|---|---|
| `RLM_SalesTransaction*`, `RLM_PlaceSalesTransaction`, `RLM_PlpTestData` | **Keep** (shared by the whole suite) | Only on a name collision with different code. Then rename across **every** recipe that references them (RC-11, RC-32, RC-33, RC-34, RC-35) |
| `RevConnectCallout` | Keep | On a collision only |
| `QLM_*` doc-gen artefacts (RC-51) | Keep (neutral prefix; they deploy as-is) | Optional. The recipe's build step 2 lists the 3 cross-references |
| `RLM_` lifecycle flows and fields | Keep | Never. They pair with the base `RLM_` flows |
| `RevCloud`, `SelfOrgOAuthEC`, `SelfOrgNC`, `SelfOrg_OAuth_Callout_Access` | Keep ("names never change") | Never. If they exist, verify them instead. The permission set may be the org's own (any set that grants `SelfOrgOAuthEC-default`, e.g. `SelfOrgAuth`): reuse it |
| `QC_` clause artefacts (RC-40): class, test, flows, category, permission set | **Rename** to `$.prefixes.record` + `_` | Always. Keep the clause-name constants identical to the clause names, en dash included |
| QB_Customer_Quote and its mappers (RC-50 Stage 1) | **Never rename** | Customer copies are made by `brand_clone.py` (`<PFX>_Customer_Quote`, `<PFX>CustomerQuoteExtract/Transform`, new globalKeys, item Ids removed) |
| `{{PREFIX}}_Close_Won_Create_Order` (RC-60) | Generated with `$.prefixes.record` | Always (via the generator) |
| `QuoteRampController`, `quoteRampBuilder`, `Launch_Create_Ramps`, `Quote.Ramp_Lines` (RC-31) | Keep | On a collision only |
| `Linked_Record__c`, `Group_Link__c`, `QuoteGroupWorkspaceController`, `quoteGroupWorkspace` (RC-35) | Keep the API names; set the labels to `$.workspace.linkedObjectLabel` | Rename the API names only if `$.workspace.renameObject` is true, consistently in every file |
| `RLM_CustomPlpController`, `RLM_ConfiguratorLaunchService`, `rlmPlp*`, `rlmConfiguratorModal` (RC-32) | Keep (RC-33 and RC-35 reference them) | Never |
| SOW bundle (RC-52): `Sow*`, `SowLabor*`, `QuoteSowHtml`, `SOW_*` objects, prompt templates | Keep | Adapt the constants and prompt text only (RC-52 step 7) |
| `QuoteApprovalService` + the four actions (RC-41) | Keep | On a collision only (compare and back up first) |
| `RLM_Create_Renewal_Quote_from_Opp`, `Opportunity.Renewal_Quote`, `RLM_Asset_Default_Renewal_Term` (RC-62) | Keep. They replace RC-61's v1 copies under the same names | Never |
| `Quote_Doc_Group__c`, `QLM_Doc*Trigger`, `QLMCustomerQuote*` mappers, `QLM_Customer_Quote` (RC-51 extension) | Keep, or rename to `$.prefixes.apex` when the customer will see the names | Rename consistently in the service, triggers, mappers (via `build_mappers.py`) and template |

## RC-63 / RC-64 Asset groups (A4)
| Token | Source |
|---|---|
| `{{ORG_ALIAS}}` | `$.org.alias` |
| Related-object add-on / backfill | `$.assetGroups.relatedObjectAddon` / `backfill` |
| Contract page for Amend Contract | `$.assetGroups.contractFlexipage` |

## RC-43 Approve in Slack (A5)
| Token | Source |
|---|---|
| `{{PREFIX}}` | `$.prefixes.record` (layout names `<PFX>_ApprovalWorkItem_Slack`, `<PFX>_Quote_Slack`) |
| Approver profiles | `$.slackApprove.approverProfiles` |
| Workspace connected | `$.slackApprove.workspaceConnected` (false → talk track) |

## RC-80 / RC-81 Dashboards (A4)
| Token | Source |
|---|---|
| `{{USERNAME}}` / permission-set users | `$.dashboards.permissionSetUsers` |
| Dashboard running user (`RUNNING_USER`) | `$.dashboards.runningUser` (null → the connection's admin) |
| RC-81 history seeding | `$.dashboards.rc81.seedHistory` (only in a disposable org or on the capture set) |

## RC-82 Billing cockpit / RC-83 Asset timeline (A4)
| Token | Source |
|---|---|
| RC-82 dashboard running user | `$.dashboards.runningUser` (null → deploying user) |
| RC-82 invoice approver | `$.billing.invoiceApprover` (null → deploying user) |
| `{{ACCOUNT_FLEXIPAGE}}` (RC-83) | `$.assetTimeline.accountFlexipage` (QuantumBit: `RLM_Account_Record_Page`) |
| `{{PERMSET}}` (RC-83) | `$.assetTimeline.permset` (null → admins only) |
