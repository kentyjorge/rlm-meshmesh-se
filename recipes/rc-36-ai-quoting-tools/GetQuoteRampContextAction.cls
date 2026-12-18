/**
 * Invocable action for the Revenue Quote Management agent.
 * Returns the current QuoteLineItems and ramp segment groups for a quote so the
 * agent can show the existing ramp structure before applying changes.
 *
 * Thin wrapper over QuoteRampController.getQuoteRampContext (ramps-project).
 * Agent Script / Builder target: apex://GetQuoteRampContextAction
 */
public with sharing class GetQuoteRampContextAction {
    @InvocableMethod(
        label='Get Quote Ramp Context'
        description='Returns the current quote line items and ramp segment groups for a quote, so the agent can show the existing ramp structure before applying changes. Provide the Quote record Id.'
    )
    public static List<Result> getContext(List<Request> requests) {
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

            QuoteRampController.ContextPayload ctx = QuoteRampController.getQuoteRampContext((Id) req.quoteId);
            r.lineCount = ctx.lines != null ? ctx.lines.size() : 0;
            r.groupCount = ctx.groups != null ? ctx.groups.size() : 0;
            r.contextJson = JSON.serialize(ctx);
            r.summary = buildSummary(ctx);
            r.success = true;
        } catch (Exception e) {
            r.success = false;
            r.errorMessage = 'Could not read quote ramp context: ' + e.getMessage();
        }
        return r;
    }

    private static String buildSummary(QuoteRampController.ContextPayload ctx) {
        Integer lineCount = ctx.lines != null ? ctx.lines.size() : 0;
        Integer groupCount = ctx.groups != null ? ctx.groups.size() : 0;

        // Count lines per group for a quick, readable overview.
        Map<String, Integer> linesByGroup = new Map<String, Integer>();
        Integer ungrouped = 0;
        if (ctx.lines != null) {
            for (QuoteRampController.LineRow line : ctx.lines) {
                if (String.isBlank(line.quoteLineGroupId)) {
                    ungrouped++;
                } else {
                    Integer c = linesByGroup.containsKey(line.quoteLineGroupId) ? linesByGroup.get(line.quoteLineGroupId) : 0;
                    linesByGroup.put(line.quoteLineGroupId, c + 1);
                }
            }
        }

        List<String> parts = new List<String>();
        parts.add(lineCount + ' line item(s) across ' + groupCount + ' group(s).');
        if (ctx.groups != null) {
            for (QuoteRampController.GroupRow g : ctx.groups) {
                Integer c = linesByGroup.containsKey(g.id) ? linesByGroup.get(g.id) : 0;
                parts.add(
                    '- ' + g.name + (g.isRamped == true ? ' [ramped]' : '') +
                    (String.isNotBlank(g.segmentType) ? ' (' + g.segmentType + ')' : '') +
                    ': ' + c + ' line(s)'
                );
            }
        }
        if (ungrouped > 0) {
            parts.add('- Ungrouped: ' + ungrouped + ' line(s)');
        }
        return String.join(parts, '\n');
    }

    public class Request {
        @InvocableVariable(
            label='Quote Id'
            description='Salesforce Quote record Id (15 or 18 characters). On a Quote record page, use the current record Id.'
            required=true
        )
        public String quoteId;
    }

    public class Result {
        @InvocableVariable(
            label='Success'
            description='True if the ramp context was read without errors.'
        )
        public Boolean success;

        @InvocableVariable(
            label='Error Message'
            description='Populated when success is false.'
        )
        public String errorMessage;

        @InvocableVariable(
            label='Line Count'
            description='Number of quote line items on the quote.'
        )
        public Integer lineCount;

        @InvocableVariable(
            label='Group Count'
            description='Number of quote line groups (ramp segments) on the quote.'
        )
        public Integer groupCount;

        @InvocableVariable(
            label='Summary'
            description='Human-readable overview of groups and line counts for the agent to present to the user.'
        )
        public String summary;

        @InvocableVariable(
            label='Context JSON'
            description='Full JSON of the quote ramp context (lines and groups), for detailed reasoning.'
        )
        public String contextJson;
    }
}