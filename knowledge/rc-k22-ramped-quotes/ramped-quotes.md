# RC-K22 Knowledge · Ramped Quotes in Depth

Release 264 (API 68.0). Used by RC-31 (v2.3), RC-36 and RC-K10.
Source: adapted from Salesforce Revenue Cloud Base Foundations (Apache 2.0), ramped quotes, reviewed 05fd64ac. Paraphrased. These points were measured upstream on 264. Gap G-10 tracks re-checking them on a ramp-enabled validation org.

## 1. Structure depends on one setting
*Multiple Ramp Schedules Per Transaction* (`enableGroupRampMultiSchedulePref`, Revenue Management settings):
- **ON:** two levels. One top-level `QuoteLineGroup` with `Type = 'RampScheduleGroup'` holds one segment subgroup per period, each with `ParentQuoteLineGroupId` set to the schedule group.
- **OFF:** a single-level list of period groups (`ParentQuoteLineGroupId` null).

Record the setting in RC-00 `orgTruth.rampMultiSchedule`.

## 2. API build sequence (group ramp)
1. **Place (create):** quote + one plain group + one line per product.
2. **EditGroup** (`groupRampAction: "EditGroup"`): set `IsRamped = true` and `SegmentType` (Yearly or Custom). This turns the group into segment 1 and stamps `RampIdentifier` on its lines. Don't post an already-ramped group.
3. **Clone N−1 times** through `/connect/rev/sales-transaction/actions/clone` with `{salesTransactionId, recordIds:[<last segment group>], options:{lineScope: AllLines | RampedLinesOnly}}`. It takes one id per call; always clone the **last** segment.
4. **Multi-schedule ON:** add the `RampScheduleGroup` parent yourself. Neither EditGroup nor clone creates it.
5. **Between every mutating call**, wait for `Quote.CalculationStatus` to reach a final value: *CompletedWithPricing*, or *CompletedWithTax* when tax runs. Anything with *Failed*, a partial save, or an unknown value means stop. About 5 minutes counts as a failure.

A 3-year ramp is create + EditGroup + 2 clones (+ the parent).

## 3. Segments and dates
- Yearly segments: segment 1 can't contain 29 February, or it ends a day short and later segments drift. Pick another start date, or use `SegmentType = Custom`. Use Custom for variable durations.
- `RampIdentifier` is **constant per product across all segments**. Use it as the key for read-backs. `SegmentIdentifier` is unique per line, and `ParentQuoteLineGroupId` is a structural link, not a product link.

## 4. Uplift
- The per-segment percentage goes on **`QuoteLineItem.UnitPriceUplift`**. The mode (`RampUpliftType`: Standard or Compound) goes on the ramp **group**: the top-level `RampScheduleGroup` when multi-schedule is ON. It's engine-owned, and therefore rejected, on the line.
- Compounding is driven by the pricing procedure's **Price Revision** element.
- Compound uplift keeps **full precision**. Add a rounding step after it if the demo needs cents.
- In a UI-built Compound ramp, a segment's uplift applies to every ramp-stamped line in it, including one-time and evergreen lines. Set `UnitPriceUplift = 0` to exempt a line. A partial line edit re-applies the uplift to untouched lines, so finish every ramp edit with a whole-quote Force reprice and read **net** prices.

## 5. Reporting
- Report from the priced quote; never reprice just to report.
- TCV = the sum of **`NetTotalPrice`**, not `TotalPrice`.
- Read-back expectations:
  - segments = periods;
  - exactly one schedule parent (multi-schedule ON);
  - lines = products × periods;
  - every segment-1 `RampIdentifier` is present in every segment;
  - each line's `UnitPriceUplift` equals the value sent.

## 6. Lifecycle limits
- A group-ramped bundle added by API with a one-time or evergreen child **couldn't be amended or cancelled** later. UI-built, unstamped bundles amended per segment.
- Amend ±1 on a ramp changes only the segment it falls in.
- Cancel credits the current segment from the effective date, and later segments from their own starts.
- Renewing an expired ramp gives one unramped year at the **last segment's** quantity.
- An early renewal with a ramp priced the new segments at **zero**. Test before demoing it.

## 7. Read-back
```bash
sf data query -o {{ORG_ALIAS}} -q "SELECT Id, Name, Type, ParentQuoteLineGroupId, IsRamped, SegmentType, SortOrder FROM QuoteLineGroup WHERE QuoteId = '<QUOTE_ID>' ORDER BY SortOrder"
sf data query -o {{ORG_ALIAS}} -q "SELECT QuoteLineGroupId, RampIdentifier, Product2.Name, UnitPriceUplift, NetTotalPrice FROM QuoteLineItem WHERE QuoteId = '<QUOTE_ID>' ORDER BY RampIdentifier"
```
Note: some orgs (including our admin demo org) don't expose `QuoteLineGroup.UnitPriceUplift`. Use the line field (gap G-10).
