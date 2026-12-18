/**
 * Invocable action for the Revenue Quote Management agent.
 * Builds a multi-segment ramp schedule on a quote that already has products by delegating to
 * QuoteRampController.applyGroupRamp — the same engine the Launch_Create_Ramps flow
 * (c:quoteRampBuilder) uses, so agent-built ramps match flow-built ramps (segment groups
 * linked under one parent RampScheduleGroup).
 *
 * Segments come from either segmentsJson (explicit) or the simple inputs numberOfSegments /
 * segmentLengthMonths / annualUpliftPercent / startDate, mirroring RampQuoteAgentAction.
 *
 * Agent Script / Builder target: apex://ApplyQuoteRampAction
 */
public with sharing class ApplyQuoteRampAction {
    @InvocableMethod(
        label='Apply Quote Ramp'
        description='Builds (or, with Replace Existing Ramp after user confirmation, rebuilds) a multi-segment ramp schedule on a quote that already has products. One-time components inside a bundle stay in segment 1 only: groups the existing lines into N ramp segment groups with dates, uplift/discount, and segment type under a parent ramp schedule group; keeps one-time products in segment 1; optionally duplicates selected products into later segments. Provide either Segments JSON or the simple inputs (number of segments, segment length, annual uplift, start date). Confirm the segments with the user before calling.'
    )
    public static List<Result> applyRamp(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request req : requests) {
            results.add(build(req));
        }
        return results;
    }

    private static Result build(Request req) {
        Result r = new Result();
        try {
            if (req == null || String.isBlank(req.quoteId)) {
                r.success = false;
                r.errorMessage = 'Quote Id is required.';
                return r;
            }
            List<Quote> quotes = [
                SELECT Id, StartDate, (SELECT Id FROM QuoteLineItems LIMIT 1)
                FROM Quote
                WHERE Id = :req.quoteId
                LIMIT 1
            ];
            if (quotes.isEmpty()) {
                r.success = false;
                r.errorMessage = 'Quote not found or not accessible: ' + req.quoteId;
                return r;
            }
            if (quotes[0].QuoteLineItems.isEmpty()) {
                r.success = false;
                r.errorMessage = 'This quote has no products. Add products to the quote before applying a ramp.';
                return r;
            }
            List<QuoteLineGroup> rampedGroups = [
                SELECT Name FROM QuoteLineGroup WHERE QuoteId = :req.quoteId AND IsRamped = true ORDER BY SortOrder ASC NULLS LAST
            ];
            Boolean isRebuild = !rampedGroups.isEmpty();
            if (isRebuild && req.replaceExistingRamp != true) {
                List<String> names = new List<String>();
                for (QuoteLineGroup g : rampedGroups) names.add(g.Name);
                r.success = false;
                r.errorMessage = 'This quote is already ramped (' + rampedGroups.size() + ' segment(s): ' + String.join(names, ', ')
                    + '). Confirm with the user, then call again with replaceExistingRamp=true to rebuild it. Segment 1 lines '
                    + '(quantities, discounts) are kept as the base; products that exist only in later segments are removed. '
                    + 'To add products to the existing segments instead, use Add Product To Ramp Segments.';
                return r;
            }
            String segmentsJson = String.isNotBlank(req.segmentsJson)
                ? req.segmentsJson
                : buildSegmentsJson(req, quotes[0].StartDate);
            String additional = String.isBlank(req.additionalSegmentLinesJson) ? '{}' : req.additionalSegmentLinesJson;

            Integer segCount = countSegments(segmentsJson);
            List<String> parts = new List<String>();
            List<String> keptOneTime;
            if (isRebuild) {
                QuoteRampController.RebuildResult rb = QuoteRampController.rebuildGroupRamp((Id) req.quoteId, segmentsJson, additional);
                keptOneTime = rb.oneTimeComponentsKeptInSegmentOne;
                parts.add('Ramp rebuilt: removed ' + rb.removedSegments + ' later segment(s) and created ' + segCount
                    + ' segment(s) from the segment 1 lines.');
                if (!rb.segmentOnlyProductsDropped.isEmpty()) {
                    parts.add('Removed products that were only in later segments: ' + String.join(rb.segmentOnlyProductsDropped, ', ')
                        + '. Re-add them with Add Product To Ramp Segments if still needed.');
                }
            } else {
                QuoteRampController.applyGroupRamp((Id) req.quoteId, segmentsJson, additional);
                keptOneTime = QuoteRampController.lastRemovedOneTimeComponents;
                parts.add('Ramp applied: ' + segCount + ' segment(s) created on the quote.');
            }
            if (keptOneTime != null && !keptOneTime.isEmpty()) {
                parts.add('Kept one-time bundle component(s) in segment 1 only: ' + String.join(keptOneTime, ', ') + '.');
            }
            parts.add('Reprice the quote next.');
            r.success = true;
            r.segmentsJson = segmentsJson;
            r.message = String.join(parts, ' ');
        } catch (Exception e) {
            r.success = false;
            r.errorMessage = 'Could not apply the ramp: ' + e.getMessage();
        }
        return r;
    }

    /**
     * Consecutive Yearly segments named "Year N"; uplift applies from segment 2 on.
     * Start date: request value, else the quote's StartDate, else today.
     */
    @TestVisible
    private static String buildSegmentsJson(Request req, Date quoteStartDate) {
        Integer count = (req.numberOfSegments != null && req.numberOfSegments > 0) ? req.numberOfSegments : 3;
        Integer lengthMonths = (req.segmentLengthMonths != null && req.segmentLengthMonths > 0) ? req.segmentLengthMonths : 12;
        Decimal uplift = (req.annualUpliftPercent != null && req.annualUpliftPercent != 0) ? req.annualUpliftPercent : null;

        Date start = parseDate(req.startDate);
        if (start == null) {
            start = quoteStartDate != null ? quoteStartDate : Date.today();
        }

        List<Map<String, Object>> segments = new List<Map<String, Object>>();
        for (Integer i = 0; i < count; i++) {
            Date segStart = start.addMonths(i * lengthMonths);
            Date segEnd = segStart.addMonths(lengthMonths).addDays(-1);
            segments.add(new Map<String, Object>{
                'segmentType' => lengthMonths == 12 ? 'Yearly' : 'Custom',
                'startDate' => String.valueOf(segStart),
                'endDate' => String.valueOf(segEnd),
                'uplift' => i == 0 ? null : uplift,
                'discount' => null,
                'name' => (lengthMonths == 12 ? 'Year ' : 'Segment ') + (i + 1)
            });
        }
        return JSON.serialize(segments);
    }

    private static Date parseDate(String iso) {
        if (String.isBlank(iso)) {
            return null;
        }
        try {
            return Date.valueOf(iso.trim());
        } catch (Exception e) {
            return null;
        }
    }

    private static Integer countSegments(String segmentsJson) {
        try {
            List<Object> raw = (List<Object>) JSON.deserializeUntyped(segmentsJson);
            return raw != null ? raw.size() : 0;
        } catch (Exception e) {
            return 0;
        }
    }

    public class Request {
        @InvocableVariable(
            label='Quote Id'
            description='Salesforce Quote record Id (15 or 18 characters). On a Quote record page, use the current record Id.'
            required=true
        )
        public String quoteId;

        @InvocableVariable(
            label='Segments JSON'
            description='Optional when the simple inputs are used. JSON array of ramp segments, one per period, in order. Each element: {"segmentType":"Custom" or "Yearly","startDate":"YYYY-MM-DD","endDate":"YYYY-MM-DD","uplift":<number or null>,"discount":<number or null>,"name":"Segment name"}. uplift maps to UnitPriceUplift and discount to Discount on non-one-time lines. Example: [{"segmentType":"Yearly","startDate":"2025-01-01","endDate":"2025-12-31","uplift":null,"discount":null,"name":"Year 1"},{"segmentType":"Yearly","startDate":"2026-01-01","endDate":"2026-12-31","uplift":10,"discount":null,"name":"Year 2"}]. Takes precedence over the simple inputs.'
        )
        public String segmentsJson;

        @InvocableVariable(
            label='Number of Segments'
            description='Used when Segments JSON is blank. Number of consecutive ramp segments. Defaults to 3.'
        )
        public Integer numberOfSegments;

        @InvocableVariable(
            label='Segment Length (Months)'
            description='Used when Segments JSON is blank. Length of each segment in months. Defaults to 12 (Yearly segments named "Year N"); other lengths create Custom segments named "Segment N".'
        )
        public Integer segmentLengthMonths;

        @InvocableVariable(
            label='Annual Uplift Percent'
            description='Used when Segments JSON is blank. Price uplift percent applied to every segment after the first, e.g. 10 for 10%. Defaults to no uplift.'
        )
        public Decimal annualUpliftPercent;

        @InvocableVariable(
            label='Start Date'
            description='Used when Segments JSON is blank. Start date of segment 1 as YYYY-MM-DD. Defaults to the quote Start Date, or today if the quote has none.'
        )
        public String startDate;

        @InvocableVariable(
            label='Replace Existing Ramp'
            description='Only for a quote that is already ramped. Set to true ONLY after the user confirms they want to rebuild the ramp: later segments are deleted, segment 1 lines (quantities, discounts) are kept as the base, products that exist only in later segments are removed, and the new segments are built. Defaults to false (the action refuses and explains instead).'
        )
        public Boolean replaceExistingRamp;

        @InvocableVariable(
            label='Additional Segment Lines JSON'
            description='Optional. JSON object mapping a 1-based segment number (2 and up) to an array of QuoteLineItem Ids to duplicate into that segment, e.g. {"2":["0QLxx..."],"3":["0QLyy...","0QLzz..."]}. Omit or pass an empty object {} to duplicate nothing beyond segment 1.'
        )
        public String additionalSegmentLinesJson;
    }

    public class Result {
        @InvocableVariable(
            label='Success'
            description='True if the ramp was applied without errors.'
        )
        public Boolean success;

        @InvocableVariable(
            label='Message'
            description='Confirmation message describing what was applied. Populated when success is true.'
        )
        public String message;

        @InvocableVariable(
            label='Applied Segments JSON'
            description='The segment definition that was applied (explicit or generated from the simple inputs). Populated when success is true.'
        )
        public String segmentsJson;

        @InvocableVariable(
            label='Error Message'
            description='Populated when success is false. Surface this to the user.'
        )
        public String errorMessage;
    }
}