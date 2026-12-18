# Gap Backlog (RC-00 v2.10)

## Status at v2
| # | Gap | Status | Closed / covered by | What remains |
|---|---|---|---|---|
| G-01 | Custom product list + configurator launch; test coverage for RC-11 | **Closed** | RC-32 | Production: deploy RC-11 together with RC-32 |
| G-02 | Host line editor for Configure / Delete Line | **Closed** | RC-35 (includes RC-33/34) | — |
| G-03 | Tested bundles & configuration-rules recipe | **Draft recipe (v2.9)** | RC-23 (draft) | Validate RC-23 on the user validation org, then make it the A2-bundles path. Until then | Bundles run knowledge-guided (RC-K1, RC-K4). **Capture next:** run it once on a pilot, then capture it as RC-23 |
| G-04 | Approvals | **Partly closed** | RC-41 (preview, explain, submit) | The approval orchestration itself (G-07) |
| G-05 | Order → contract → assetization | **Closed (v2.2)** | RC-60 v3 (creates or reuses the contract with `createContract`, sets 1 / Annual renewal, activates and links it, then orders) | — (the placeholder number RC-63 is now Asset Groups) |
| G-06 | SOW Writer source files | **Closed** | RC-52 | Adapt the source constants per demo |
| G-07 | Approval orchestration recipe (ApprovalWorkflow flow on Quote: Discount, Finance and Legal chains) | **Draft recipe (v2.9)** (design in **RC-K12** §4) | RC-42 (draft) | Validate RC-42 on the user validation org. Meanwhile: QuantumBit orgs ship `RLM_Quote_Smart_Approval` (Discount + Payment Terms, no Legal), so **standard demos aren't blocked**. RC-42 is still needed for custom orgs, or for a clause-driven Legal chain; follow the house pattern in RC-K12 §4 |
| G-09 | Generic group-units source for the RC-51 Customer Quote appendix (the source build used `Property__c` / `Group_Property__c`) | **New, open** | — | With RC-35, map to `Linked_Record__c` / `Group_Link__c` (units only if a numeric field exists); otherwise no appendix |
| G-08 | Product discovery org-side components (`RLM_ProductDiscoveryService`, `RLM_ProductDiscoveryRequest`, `RLM_DiscoveryPbeService`, LWC `rlmQuantityStepper`) | Open (see **RC-K11**) | — | Confirmed **absent in a baseline QuantumBit org** (Dec 2026). RC-32 and RC-35 stop if they're missing. Capture them from the source org as RC-12 (Foundation); RC-K11 covers the index and discovery behaviour they rely on |

**Suggested capture order:**
1. **G-08 → RC-12.** It unblocks RC-32 and RC-35 everywhere, including standard QuantumBit orgs.
2. **G-07 → RC-42** (lower priority for standard demos; the design is in RC-K12).
3. **G-03 → RC-23.**

| G-10 | T1-03 org checks for RC-31: does `applyGroupRamp` wait on `Quote.CalculationStatus` between EditGroup, clone and uplift writes; group-level vs line-level `UnitPriceUplift` | **New, open (v2.9)** | — | Run on the validation org (needs ramp fields; the admin demo org lacks `QuoteLineGroup.UnitPriceUplift`) |
| G-11 | RC-31 v2.3 `QuoteRampControllerFlowTest` changes (catch `Exception`, pre-ramped scenarios through `applyGroupRampInternal`, guard test) not yet run | **New, open (v2.9)** | — | Run QuoteRampControllerTest + QuoteRampControllerFlowTest in a ramp-enabled org; expect ≥75% |

| G-12 | RC-85 write-off: the ReasonCode picklists are empty in the QuantumBit admin demo org | **New, open (v2.10)** | — | Add reason values in Setup, or skip write-off in the demo |
| G-13 | RC-60 v5 full button run on a Release 264 org (validate-only deploy passed; the refusal and the fix were reproduced at API level) | **New, open (v2.10)** | — | Run Close Won & Create Order once on a validation org |

G-08 and G-09 are not covered by upstream Revenue Cloud Base Foundations (checked 05fd64ac).

## Known issues in recipes (and how v2 handles them)
| Recipe | Issue | Handling in v2 |
|---|---|---|
| RC-41 (old version) | Shipped its own `SelfOrgAuthProvider` + credential files, which clashed with RC-10 | **Fixed.** The RevCloud version of RC-41 ships no credentials; the old recipe was deleted |
| RC-30 / RC-31 | Both ship the identical `RevConnectCallout` | Deployed once by A3 (RC-30, or RC-31 if RC-30 isn't selected) |
| RC-31 / RC-61 | Both ship the identical `RLM_QuoteLine_Sync_Dates_From_Quote` | A4 (RC-61) owns it; RC-31's copy is skipped |
| RC-61 / RC-62 | RC-61 ships the v1 `RLM_Create_Renewal_Quote_from_Opp` flow and `Renewal_Quote` action (ignores unticked rows, org-wide bundle query); RC-62 ships v2 under the same names | RC-62 owns them when selected (auto-added with RC-61), and RC-61's copies are skipped |
| RC-52 | Bundles `RLM_TermMonths__c` / `RLM_Payment_Terms__c` | Dropped from its deploy when A4 / A5 already created them |
| RC-33 | `snippets.md` "apply refreshed payload" section is empty | Use RC-35, which already contains the finished code |
| RC-30 | Hard-coded `TERM_PSM` id | PSM looked up by name |
| RC-30 | Callout dependency on RC-10 | **Fixed in v2.2:** in-org pricing (`QB_SalesTransactionService`), label switch for the callout |
| RC-31 | Still needs the callout (clone has no in-org API) | Keeps RC-10; documented in RC-31 v2.2 note. Revisit when an in-org clone ships |
| RC-60 v1 | Stopped without an activated contract; approval gate | **Replaced by v3** (contract inside the action, optional gate) |
| RC-43 / RC-80 / RC-81 references | Titled RC-41 / RC-70 in their files | Registry numbers win; match by slug |
| RC-80 / RC-81 | Both used the dashboard folder `Revenue_Insights_Dashboards` | RC-81 now uses `RI_SKU_Dashboards` |
| RC-50 | The example spec contains source-org record ids | Never copied into the orchestrator spec |
| RC-50 (v2) | Shipped-template clone gave different mappers per org; blank Quote Date | **v3:** golden QB_Customer_Quote (70 / 68 items, Quote Date enabled) + Stage 2 brand clone |
| RC-51 | The Customer Quote extension depends on optional `Property__c` / `Group_Property__c` site objects | Mapped to RC-35's linked records, or deployed without the appendix (G-09) |
| Chat-created recipes | May not sync into another workbench (seen with RC-00 and RC-41) | The menu's attachment check flags them; re-attach them |
| Several | Inline double braces in shell commands trigger the secure-credential prompt | Substitute placeholders through script files |
