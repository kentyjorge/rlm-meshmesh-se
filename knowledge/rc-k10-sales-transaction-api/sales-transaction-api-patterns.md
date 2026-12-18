# RC-K10 Knowledge · Sales Transaction API Patterns

**Used by:** A1 (RC-11 PST), A3 (RC-30 guided quote, RC-31 ramp, RC-36 AI ramp tools, RC-32/33/34/35 line editor), A4 (storyline quotes, amend/renew).
**Read when:** writing or debugging code that creates or changes quotes or orders, sees partial saves, or hits line limits.
**Revenue Cloud line:** RLM v68.0. Paths are relative to `/services/data/v68.0`.

| Tag | Meaning |
|---|---|
| [doc] | User's *Sales Transaction API Patterns* reference |
| [org] | Verified read-only in the QuantumBit reference org, Dec 2026 |

## 1. Place [doc]
`POST /connect/rev/sales-transaction/actions/place`. Apex: `RevSalesTrxn` namespace (RC-11). The old `/commerce/quotes/actions/place` and `/commerce/sales-orders/actions/place` are deprecated.

- Creates or updates a quote or order: line inserts, updates, deletes, optional tax. **Not** for amend, renew or cancel.
- **Body:** either `graph` (an sObject graph of Quote, QuoteLineItem, Order, OrderItem, QuoteLineGroup, OrderItemGroup and extended-context custom objects) or `contextDetails` (an existing context).
- **Order of work:** header → configuration → pricing → line persistence. **The header is not rolled back** if a later step fails, so check for an orphan header and clean it up.

| Preference | Values | Default | House choice |
|---|---|---|---|
| `pricingPref` | Force, Skip, System | System | **Force** on guided and storyline quotes (RC-30); Skip only for bulk seed and re-price later |
| `catalogRatesPref` | Fetch, Skip | Skip | Fetch only for usage products (RC-21) |
| `configurationPref` | configurator preference object | omitted | RC-30 sends `validateProductCatalog: true`, `validateAmendRenewCancel: true`; FORCE vs SKIP per RC-11 |
| `taxPref` | Skip (65.0+) | tax runs | Skip in demo orgs without a tax engine (the QuantumBit org has `RLM_MockTax`) |
| `groupRampAction` | AddProducts, DeleteProducts, EditGroup, EditRampSchedule, DeleteSegment, ConvertToNonRampedGroup (65.0+) | omitted | RC-31 ramp builder and RC-36 ramp tools; rules in §6d |

**Limits:** 1,000 quote lines per quote; 1,000 order products per order; 3,000 line-item attributes per quote or order.

**Async errors:** `GET /connect/revenue/transaction-management/sales-transactions/actions/place/{trackerId}/errors` returns `rollbackedReferenceIds`. It does not include configuration or tax warnings.

## 2. Read and instant price [doc]
- `POST /connect/revenue/transaction-management/sales-transactions/actions/read`.
  - Takes a `contextId` plus optional `queryTags` (Quote, QuoteLineItem, Product).
  - 67.0+: `sobjectFieldMap` and `filters`.
- `POST /industries/cpq/quotes/actions/get-instant-price` prices the line grid.
  - Each record carries a `referenceId` plus `record.attributes.type`/`method`.
  - Pass `contextId` to reuse a pricing context, or omit it to create one.
- A `contextId` doesn't survive between separate calls (RC-K8 §5).

## 3. Clone [doc]
`POST /connect/rev/sales-transaction/actions/clone`.
- `recordIds` accepts **one** id; `salesTransactionId` is the owning quote or order.
- Cloning a group clones its items.
- `options.lineScope` (65.0+): `AllLines` or `RampedLinesOnly`. `RampedLinesOnly` clones the last ramp segment with a new segment id and continuous dates, which is useful for "extend ramp".

- **Ramp clone (Release 264, upstream-verified):** `POST /connect/rev/sales-transaction/actions/clone` with `{salesTransactionId, recordIds:[<last ramped group id>], options:{lineScope: AllLines|RampedLinesOnly}}`. It takes at most one id per call; clone only the last segment. With *Multiple Ramp Schedules Per Transaction* ON, add the `RampScheduleGroup` parent yourself. Neither EditGroup nor clone creates it. Wait for `Quote.CalculationStatus` to settle between calls. Source: Revenue Cloud Base Foundations (Apache 2.0), reviewed 05fd64ac.

## 4. Amend, renew, cancel [doc]
Don't use place. Use:
- `POST /connect/revenue-management/assets/actions/amend`
- `POST /connect/revenue-management/assets/actions/renew`
- or the flow invocables `initiateAmendment` / `initiateRenewal` (RC-K9 §7).

Upgrade, downgrade and swap live under `/revenue/transaction-management/` and `/connect/revenue/transaction-management/`.

## 5. In a QuantumBit org [org]
- Apex helpers already present: `RLM_PlaceQuoteModel`, `RLM_PlaceOrderModel`, `RLM_QuoteModelUtility`, `RLM_OrderItemContractingUtility`. Recipe classes should use their own prefix and not overwrite these.
- Agent helper flows present (`RLM_AI_Add_Product_To_Quote`, `RLM_AI_Apply_Quote_Line_Discounts`, …) can be reused by Agentforce demos.
- Named credential `RLM_MockTax` exists, so tax can run. Use `taxPref: Skip` if tax errors show up.

## 6. Recipe usage map

| Recipe | Call | Notes |
|---|---|---|
| RC-11 | PST via `RevSalesTrxn` | Configuration FORCE vs SKIP |
| RC-30 | Place `graph`, `pricingPref: Force`, **in-org** via `QB_SalesTransactionService` (§6c) | Look up selling models and PBEs by name; mirror the catalog's `QuantityScaleMethod` on bundle links |
| RC-31 | Place with `groupRampAction` | Then clone `RampedLinesOnly` to extend |
| RC-33/34/35 | Place updates/deletes from the line editor | Re-read after save; the header can persist on line failure |
| RC-00S | Place for quotes; then contract → `createOrdersFromQuote` → activate | Amend and renew via §4 |

## 6b. Field lessons (the source demo org, Dec 2026)
- **Currency.** Accounts and opportunities can default to a non-corporate currency (AUD was seen). Set `CurrencyIsoCode` on the account, opportunity and quote, and use price entries in that currency. Otherwise place fails with "The price book entry currency code is different than the one assigned to the Quote".
- **Orphan headers.** Place saves the quote header before the lines, so a failed place leaves an empty quote. Name test quotes with a prefix and delete the header on failure.
- **Bundles.** Place **bundle parents only** with `addDefaultConfiguration: true`, then PATCH quantities and discounts. Sending explicit child lines together with `executeConfigurationRules: true` made the configurator add a second, undiscounted copy of a default component.
- **Deletes.** Body-less REST `DELETE` on `composite/sobjects` fails with "No 'mode' found in 'body' entry". Delete records with `Database.delete(ids, false)` in anonymous Apex, or remove lines with a place DELETE.

## 6c. In-org Place Sales Transaction (`RevSalesTrxn`, API 68, Dec 2026)
- `RevSalesTrxn.PlaceSalesTransactionExecutor.execute(GraphRequest, PricingPreferenceEnum, ConfigurationExecutionEnum, ConfigurationOptionsInput, String[, CatalogRatesPreferenceEnum])` runs place **in the same Apex transaction** (synchronous; `trackerId` null). Graph: `GraphRequest(graphId, List<RecordWithReferenceRequest>)`, `RecordWithReferenceRequest(referenceId, RecordResource)`, `RecordResource(SObjectType, method[, Id])` with `fieldValues`. Enums: `PricingPreferenceEnum {Force, Skip, System}`, `ConfigurationExecutionEnum {Skip, System, Force}`, `CatalogRatesPreferenceEnum {Skip, Fetch}`.
- **Dates as ISO strings**: an Apex `Date` serializes as `2027-01-01 00:00:00` and fails "Cannot deserialize instance of date from VALUE_STRING". `@{ref.id}` references work.
- RC-30's `QB_SalesTransactionService.place(Map body)` takes the REST body unchanged (label `QB_Pricing_Use_Callout` switches to the callout). Tests use its stub seam.
- **No in-org clone** (no `RevSalesTrxn` clone type, no clone standard action), and **no confirmed parameter for `groupRampAction` on the in-org executor**. On the REST place it is confirmed (§6d). RC-31 therefore stays on the callout.
- **Never mix:** after an in-org place (uncommitted DML), a callout in the same transaction fails with "You have uncommitted work pending". Route a class through the service only when all its calls can go in-org.

## 6d. Ramp actions on place (`groupRampAction`, REST callout, API 66, confirmed Dec 18, 2026)
All of these are `POST /connect/rev/sales-transaction/actions/place` with `groupRampAction` set. The graph always starts with a Quote PATCH anchor record.

| Action | Graph records | Rule |
|---|---|---|
| `DeleteProducts` | Quote anchor + each QuoteLineItem with `method: DELETE` | **Include the line's copies in every later segment in one call.** Deleting only the Year 2 copy fails with "You can't delete ramped line items selectively. Include all related ramped line items from subsequent group ramp segments." The QuoteLineRelationship rows go automatically. |
| `DeleteSegment` | Quote anchor + the QuoteLineGroup with `method: DELETE` **+ all of that group's QuoteLineItems with `method: DELETE`** | The group alone fails ("entity is deleted" / "data not in updatable state"). Delete the **last** segment first, one segment per call. |
| `ConvertToNonRampedGroup` | Quote anchor + the QuoteLineGroup with `method: PATCH` | Works on segment 1 once every later segment is gone. IsRamped becomes false and SegmentType is cleared. |
| `AddProducts` | Quote anchor + new QuoteLineItems with placeholder ids in the target segment groups | One-time lines: no `EndDate` or `PeriodBoundary`. One-time or evergreen bundle children: don't copy the catalog `QuantityScaleMethod` (see the next row). |

- **Proportional scaling lock.** A one-time or evergreen child with `QuantityScaleMethod = Proportional` on its bundle link makes **every** later place on that quote fail: "Group ramping is not allowed for One-Time/Evergreen child with Proportional QSM : <product>". This includes plain PATCHes. Recover by deleting the line directly, then re-adding it without scaling.
- **Rebuild sequence** (RC-31 `rebuildGroupRamp`):
  1. `DeleteSegment` for each later segment, last first;
  2. `ConvertToNonRampedGroup` on segment 1;
  3. reset segment 1 line dates (one-time lines: start only, end cleared);
  4. `EditGroup` and clone again;
  5. delete empty groups with DML after the last callout.
  - **No reprice between steps 3 and 4**: it prices Year 1 over the old term.

## 7. Symptoms → fix

| Symptom | Likely cause | Fix |
|---|---|---|
| "Cannot deserialize instance of date from VALUE_STRING" (in-org) | Apex `Date` passed to `RevSalesTrxn` | Pass ISO strings (§6c) |
| "You have uncommitted work pending" | Callout after an in-org place | Keep that class on the callout (§6c) |
| Quote header saved, lines missing | Failure after the header step (no rollback) | Read the tracker errors; delete or retry the orphan header |
| "price book entry currency code is different than the one assigned to the Quote" | Quote currency defaulted to another currency | Set `CurrencyIsoCode` explicitly (§6b) and delete the orphan header |
| A bundle component appears twice, one undiscounted | Explicit child lines plus `executeConfigurationRules` | Place parents only with `addDefaultConfiguration`, then PATCH (§6b) |
| Prices zero or stale after place | `pricingPref` Skip/System with no later re-price | Re-place with Force, or run the pricing action |
| "Invalid tag attribute name key" | Context tag missing | RC-K8 |
| Amend via place rejected | Wrong API | §4 |
| Over 1,000 lines | Limit | Split by groups or quotes |
| Usage lines without rates | `catalogRatesPref` Skip | Fetch |
| "You can't delete ramped line items selectively…" | `DeleteProducts` without the later-segment copies | Send every segment's copy in one call (§6d) |
| "entity is deleted" / "data not in updatable state" on `DeleteSegment` | Group sent without its lines, or an earlier segment deleted first | Send the group and all its lines; last segment first (§6d) |
| "Group ramping is not allowed for One-Time/Evergreen child with Proportional QSM" | Proportional scaling on a one-time or evergreen child | Delete that line directly, re-add without scaling (§6d) |
| "Enter an end time that's after the start time…" during a re-ramp | Stale segment dates, or a one-time line with an end date | Reset segment 1 dates; never give one-time lines an end date (§6d) |
